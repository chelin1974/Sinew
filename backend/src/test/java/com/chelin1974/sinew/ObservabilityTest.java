package com.chelin1974.sinew;

import static com.chelin1974.sinew.FakeMessages.message;
import static com.chelin1974.sinew.FakeMessages.text;
import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.chelin1974.sinew.api.model.CoachTurn;
import com.chelin1974.sinew.claude.ObservedMessages;
import com.chelin1974.sinew.coach.Coach;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.shared.RedFlagGate;
import com.chelin1974.sinew.shared.SharedData;
import com.chelin1974.sinew.api.model.CoachRequest;
import io.micrometer.common.KeyValue;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.core.instrument.observation.DefaultMeterObservationHandler;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import io.micrometer.observation.Observation;
import io.micrometer.observation.ObservationHandler;
import io.micrometer.observation.ObservationRegistry;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

/** The spans and metrics the coach and its calls to Claude produce, and what they leave out. */
class ObservabilityTest {

    private static final RedFlagGate GATE = RedFlagGate.load(SharedData.bundled());
    private static final List<String> EQUIPMENT = SharedData.bundled().equipmentIds();
    private static final String USER_TEXT = "My knees ache a little after squats";

    private final MeterRegistry meters = new SimpleMeterRegistry();
    private final ObservationRegistry observations = ObservationRegistry.create();
    private final List<Observation.Context> stopped = new ArrayList<>();

    ObservabilityTest() {
        observations.observationConfig()
                .observationHandler(new DefaultMeterObservationHandler(meters))
                .observationHandler(new ObservationHandler<>() {
                    @Override
                    public void onStop(Observation.Context context) {
                        stopped.add(context);
                    }

                    @Override
                    public boolean supportsContext(Observation.Context context) {
                        return true;
                    }
                });
    }

    private Coach coach(FakeMessages fake) {
        var messages = new ObservedMessages(fake, "coach", observations, meters);
        return new Coach(messages, GATE, EQUIPMENT, new RecordingLog(), observations);
    }

    private static CoachRequest request(String latest) {
        var request = Json.MAPPER.treeToValue(Contract.json("coach-request.example.json"), CoachRequest.class);
        var messages = new ArrayList<>(request.getMessages());
        messages.set(messages.size() - 1, new CoachTurn(CoachTurn.RoleEnum.USER, latest));
        return request.messages(messages);
    }

    private Observation.Context context(String name) {
        return stopped.stream().filter(c -> c.getName().equals(name)).findFirst().orElseThrow();
    }

    @Test
    void aReplyIsTracedWithTheClaudeCallInside() {
        coach(new FakeMessages(message(List.of(text("Ease off the depth for a week."))))).respond(request(USER_TEXT));

        var respond = context("sinew.coach.respond");
        assertThat(respond.getContextualName()).isEqualTo("Coach.respond");
        assertThat(respond.getLowCardinalityKeyValue("sinew.outcome").getValue()).isEqualTo("reply");

        var chat = context("gen_ai.client.operation");
        assertThat(chat.getContextualName()).isEqualTo("chat " + Coach.MODEL);
        assertThat(chat.getParentObservation().getContextView()).isSameAs(respond);
        assertThat(chat.getLowCardinalityKeyValue("gen_ai.provider.name").getValue()).isEqualTo("anthropic");
        assertThat(chat.getLowCardinalityKeyValue("gen_ai.request.model").getValue()).isEqualTo(Coach.MODEL);
        assertThat(chat.getLowCardinalityKeyValue("gen_ai.response.finish_reasons").getValue()).isEqualTo("end_turn");
        assertThat(chat.getLowCardinalityKeyValue("sinew.feature").getValue()).isEqualTo("coach");

        assertThat(meters.get("sinew.coach.respond").tag("sinew.outcome", "reply").timer().count()).isEqualTo(1);
        assertThat(meters.get("gen_ai.client.operation").tag("sinew.feature", "coach").timer().count()).isEqualTo(1);
        assertThat(meters.get("gen_ai.client.token.usage").tag("gen_ai.token.type", "input").summary().count()).isEqualTo(1);
        assertThat(meters.get("gen_ai.client.token.usage").tag("gen_ai.token.type", "output").summary().count()).isEqualTo(1);
    }

    @Test
    void aRedFlagIsCountedWithoutCallingClaude() {
        var fake = new FakeMessages();
        coach(fake).respond(request("I've had chest pain since this morning"));

        assertThat(fake.requests).isEmpty();
        assertThat(context("sinew.coach.respond").getLowCardinalityKeyValue("sinew.outcome").getValue()).isEqualTo("red_flag");
        assertThat(meters.find("gen_ai.client.operation").timer()).isNull();
    }

    @Test
    void aFailedCallIsRecordedAsAnError() {
        var coach = coach(new FakeMessages(new IllegalStateException("overloaded")));
        assertThatThrownBy(() -> coach.respond(request(USER_TEXT))).isInstanceOf(IllegalStateException.class);

        assertThat(context("gen_ai.client.operation").getError()).isInstanceOf(IllegalStateException.class);
        assertThat(meters.get("gen_ai.client.operation").tag("error", "IllegalStateException").timer().count()).isEqualTo(1);
    }

    @Test
    void whatTheUserWroteIsNeverRecorded() {
        coach(new FakeMessages(message(List.of(text("Ease off the depth for a week."))))).respond(request(USER_TEXT));

        var values = stopped.stream()
                .flatMap(c -> c.getAllKeyValues().stream())
                .map(KeyValue::getValue)
                .toList();
        assertThat(values).noneMatch(value -> value.contains("knees") || value.contains("Ease off"));
        assertThat(meters.getMeters()).flatExtracting(meter -> meter.getId().getTags())
                .noneMatch(tag -> tag.getValue().contains("knees") || tag.getValue().contains("Ease off"));
    }
}
