package com.chelin1974.sinew.workouts;

import static com.chelin1974.sinew.FakeMessages.message;
import static com.chelin1974.sinew.FakeMessages.text;
import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.anthropic.models.messages.Message;
import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.FakeMessages;
import com.chelin1974.sinew.RecordingLog;
import com.chelin1974.sinew.api.model.Intensity;
import com.chelin1974.sinew.api.model.WorkoutAdvice;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.claude.UnusableReplyException;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.web.RequestChecks;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.stream.Stream;
import org.junit.jupiter.api.Nested;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

class WorkoutsTest {

    private static final Validator VALIDATOR = Validation.buildDefaultValidatorFactory().getValidator();
    private static final JsonNode REQUEST_JSON = Contract.json("workout-advice-request.example.json");

    static WorkoutAdviceRequest request() {
        return Json.MAPPER.treeToValue(REQUEST_JSON, WorkoutAdviceRequest.class);
    }

    static WorkoutAdviceRequest withRequest(Consumer<ObjectNode> change) {
        var json = (ObjectNode) REQUEST_JSON.deepCopy();
        change.accept(json);
        return Json.MAPPER.treeToValue(json, WorkoutAdviceRequest.class);
    }

    static Map<String, Object> stretch(String name) {
        return Map.of("name", name, "target", "Hamstrings", "seconds", 40,
                "note", "Rest one heel on a low step and hinge forward from the hips.");
    }

    static Map<String, Object> output(Object... overrides) {
        var output = new LinkedHashMap<String, Object>();
        output.put("headline", "A strong lower-body day.");
        output.put("next_session", Map.of("intensity", "as_planned", "note", "You have a rest day before Monday."));
        output.put("recovery", List.of("Aim for a full night's sleep tonight."));
        output.put("stretches", List.of(stretch("Standing hamstring stretch")));
        output.put("nutrition", List.of("Have a meal with 30 to 40 g of protein in the next couple of hours."));
        for (int i = 0; i < overrides.length; i += 2) {
            output.put((String) overrides[i], overrides[i + 1]);
        }
        return output;
    }

    static Message json(Object value) {
        return message(List.of(text(Json.MAPPER.writeValueAsString(value))), "end_turn");
    }

    static WorkoutAdvice advise(FakeMessages fake) {
        return advise(fake, request());
    }

    static WorkoutAdvice advise(FakeMessages fake, WorkoutAdviceRequest request) {
        return new WorkoutAdvisor(fake, new RecordingLog()).advise(request);
    }

    static String details(FakeMessages fake, int index) {
        return fake.body(index).path("messages").get(0).path("content").get(0).path("text").asString();
    }

    /** A request the screen flags: a fast drop in weight. */
    static WorkoutAdviceRequest risky() {
        return withRequest(j -> {
            j.put("body_weight_kg", 70);
            j.put("earlier_weight_kg", 76);
        });
    }

    @Test
    void theRequestExampleIsValid() {
        assertThat(accepted(REQUEST_JSON)).isTrue();
        assertThat(request().getStrength().getExercises()).hasSize(4);
        assertThat(request().getHeartRate().getMinutesInZones()).containsExactly(14, 24, 17, 6, 1);
    }

    @Nested
    class RequestValidation {

        static Stream<Arguments> invalid() {
            return Stream.of(
                    Arguments.of("no strength or cardio", (Consumer<ObjectNode>) j -> j.remove(List.of("strength", "cardio"))),
                    Arguments.of("duplicate goals", (Consumer<ObjectNode>) j -> j.putArray("goals").add("strength").add("strength")),
                    Arguments.of("an unknown experience", (Consumer<ObjectNode>) j -> j.put("experience", "expert")),
                    Arguments.of("an unknown machine", (Consumer<ObjectNode>) j -> ((ObjectNode) j.path("cardio")).put("machine", "elliptical")),
                    Arguments.of("four heart-rate zones", (Consumer<ObjectNode>) j ->
                            ((ObjectNode) j.path("heart_rate")).putArray("minutes_in_zones").add(1).add(2).add(3).add(4)),
                    Arguments.of("a peak below the average", (Consumer<ObjectNode>) j -> ((ObjectNode) j.path("heart_rate")).put("peak_bpm", 100)),
                    Arguments.of("a next session on the same day", (Consumer<ObjectNode>) j -> j.put("next_session", "2026-12-12")),
                    Arguments.of("a weight without its day", (Consumer<ObjectNode>) j -> j.remove("weighed_on")),
                    Arguments.of("a weigh-in after the workout", (Consumer<ObjectNode>) j -> j.put("weighed_on", "2026-12-13")),
                    Arguments.of("an earlier weigh-in after the latest", (Consumer<ObjectNode>) j -> j.put("earlier_weighed_on", "2026-12-11")),
                    Arguments.of("an earlier weigh-in without a latest", (Consumer<ObjectNode>) j -> j.remove(List.of("body_weight_kg", "weighed_on"))),
                    Arguments.of("no workouts this week", (Consumer<ObjectNode>) j -> j.put("sessions_last_7_days", 0)),
                    Arguments.of("a blank exercise name", (Consumer<ObjectNode>) j ->
                            ((ObjectNode) j.path("strength").path("exercises").get(0)).put("name", "")));
        }

        @ParameterizedTest(name = "rejects {0}")
        @MethodSource("invalid")
        void rejects(String description, Consumer<ObjectNode> change) {
            var json = (ObjectNode) REQUEST_JSON.deepCopy();
            change.accept(json);
            assertThat(accepted(json)).isFalse();
        }

        @Test
        void acceptsCardioOnItsOwnWithNothingOptional() {
            var json = (ObjectNode) REQUEST_JSON.deepCopy();
            json.remove(List.of("strength", "heart_rate", "active_energy_kcal", "next_session", "body_weight_kg",
                    "weighed_on", "earlier_weight_kg", "earlier_weighed_on", "height_cm"));
            ((ObjectNode) json.path("cardio")).putNull("felt").remove("finisher");
            assertThat(accepted(json)).isTrue();
        }
    }

    static boolean accepted(JsonNode json) {
        WorkoutAdviceRequest request;
        try {
            request = Json.MAPPER.treeToValue(json, WorkoutAdviceRequest.class);
        } catch (JacksonException e) {
            return false;
        }
        return VALIDATOR.validate(request).isEmpty() && RequestChecks.workoutAdvice(request).isEmpty();
    }

    @Nested
    class Advisor {

        @Test
        void sendsTheWorkoutWithACachedSystemPromptAndStructuredOutput() {
            var fake = new FakeMessages(json(output()));
            var result = advise(fake);
            var expected = new LinkedHashMap<>(output());
            expected.put("supportive", false);
            assertThat((JsonNode) Json.MAPPER.valueToTree(result)).isEqualTo(Json.MAPPER.valueToTree(expected));

            var params = fake.body(0);
            assertThat(params.path("model").asString()).isEqualTo("claude-opus-5-5");
            assertThat(params.path("output_config").path("format").path("type").asString()).isEqualTo("json_schema");
            assertThat(params.path("system").get(0).path("text").asString()).isEqualTo(AdvicePrompt.SYSTEM_PROMPT);
            assertThat(params.path("system").get(0).path("cache_control").path("type").asString()).isEqualTo("ephemeral");
            assertThat(details(fake, 0)).contains(
                    "\"supportive_mode\": false", "\"body_weight_kg\": 82", "\"next_session\": \"in 2 days\"",
                    "Romanian deadlift", "\"minutes_in_zones\"");
        }

        @Test
        void neverSendsHeightOrWeighInDays() {
            var fake = new FakeMessages(json(output()));
            advise(fake);
            assertThat(details(fake, 0)).doesNotContain("height", "weighed_on", "earlier_weight", "180");
        }

        @Test
        void inSupportiveModeLeavesOutBodyWeightAndNutrition() {
            var fake = new FakeMessages(json(output()));
            var result = advise(fake, risky());
            assertThat(result.getSupportive()).isTrue();
            assertThat(result.getNutrition()).isEmpty();
            assertThat(details(fake, 0)).contains("\"supportive_mode\": true").doesNotContain("body_weight_kg");
        }

        @Test
        void asksAgainWithoutWhatBrokeARuleAndDropsWhatStillDoes() {
            var bad = output("recovery", List.of("Aim for a full night's sleep.", "You could lose some weight around the middle."));
            var stillBad = output("recovery", List.of("Aim for a full night's sleep.", "Burning fat is easier now."));
            var fake = new FakeMessages(json(bad), json(stillBad));
            var log = new RecordingLog();
            var result = new WorkoutAdvisor(fake, log).advise(request());
            assertThat(result.getRecovery()).containsExactly("Aim for a full night's sleep.");
            assertThat(details(fake, 1)).contains("talk of losing weight or getting leaner");
            assertThat(log.warnings()).extracting(e -> e.get("event")).containsExactly("workouts.guard_retry", "workouts.guard_filtered");
        }

        @Test
        void dropsCalorieNumbers() {
            var fake = new FakeMessages(json(output("nutrition", List.of(
                    "Eat about 600 kcal in the next hour.", "Have 30 g of protein soon.", "Aim for 2,500 calories today."))));
            assertThat(advise(fake).getNutrition()).containsExactly("Have 30 g of protein soon.");
        }

        @Test
        void keepsLimitsAndHoldTimes() {
            var long_ = "x".repeat(AdvicePrompt.MAX_TIP_LENGTH + 1);
            var fake = new FakeMessages(json(output(
                    "headline", "y".repeat(AdvicePrompt.MAX_HEADLINE_LENGTH + 1),
                    "recovery", List.of("One.", "Two.", long_, "Three.", "Four."),
                    "stretches", List.of(
                            Map.of("name", "Quick calf stretch", "target", "Calves", "seconds", 5, "note", "Lean into a wall."),
                            Map.of("name", "Long hip stretch", "target", "Hips", "seconds", 600, "note", "Sit back slowly."),
                            stretch("Three"), stretch("Four"), stretch("Five")))));
            var result = advise(fake);
            assertThat(result.getHeadline()).isEqualTo(WorkoutAdvisor.FALLBACK_HEADLINE);
            assertThat(result.getRecovery()).containsExactly("One.", "Two.", "Three.");
            assertThat(result.getStretches()).hasSize(AdvicePrompt.MAX_STRETCHES);
            assertThat(result.getStretches()).extracting(s -> s.getSeconds()).startsWith(15, 120);
        }

        @Test
        void aRefusalGivesPlainAdvice() {
            var fake = new FakeMessages(message(List.of(text("")), "refusal"));
            var result = advise(fake);
            assertThat(result.getHeadline()).isEqualTo(WorkoutAdvisor.FALLBACK_HEADLINE);
            assertThat(result.getNextSession().getIntensity()).isEqualTo(Intensity.AS_PLANNED);
            assertThat(result.getStretches()).isEmpty();
        }

        @Test
        void failsOnOutputItCantUse() {
            assertThatThrownBy(() -> advise(new FakeMessages(message(List.of(text("not json"))))))
                    .isInstanceOf(UnusableReplyException.class);
            assertThatThrownBy(() -> advise(new FakeMessages(json(Map.of("headline", "Hi")))))
                    .isInstanceOf(UnusableReplyException.class);
            assertThatThrownBy(() -> advise(new FakeMessages(message(List.of(text("{")), "max_tokens"))))
                    .isInstanceOf(UnusableReplyException.class);
        }
    }
}
