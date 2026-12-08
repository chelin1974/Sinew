package com.chelin1974.sinew.coach;

import static org.assertj.core.api.Assertions.assertThat;

import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.api.model.AdjustSessionAction;
import com.chelin1974.sinew.api.model.CoachAction;
import com.chelin1974.sinew.api.model.CoachContext;
import com.chelin1974.sinew.api.model.SetEquipmentStatusAction;
import com.chelin1974.sinew.api.model.UpdateConditionAction;
import com.chelin1974.sinew.api.model.UpdateGoalAction;
import com.chelin1974.sinew.coach.ToolCallValidator.Result;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.shared.SharedData;
import java.util.Map;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

class ToolCallValidatorTest {

    private static final String KNEE = "6F9A1C2E-3B4D-4E5F-8A7B-9C0D1E2F3A4B";
    private static final String GYM = "0B1C2D3E-4F50-4617-8293-A4B5C6D7E8F9";
    private static final String UNKNOWN = "11111111-2222-4333-8444-555555555555";

    private static final ToolCallValidator VALIDATOR = new ToolCallValidator(SharedData.bundled().equipmentIds());
    private static final CoachContext CONTEXT = CoachTest.example().getContext();
    private static final JsonNode RESPONSE = Contract.json("coach-response.example.json");

    /** The example action's tool input: the action without its type. */
    private static ObjectNode inputOf(String type) {
        var action = RESPONSE.path("proposals").valueStream()
                .map(p -> p.path("action"))
                .filter(a -> a.path("type").asString().equals(type))
                .findFirst().orElseThrow();
        var input = (ObjectNode) action.deepCopy();
        input.remove("type");
        return input;
    }

    private static Result<CoachAction> validate(String type, Object... overrides) {
        var input = inputOf(type);
        for (int i = 0; i < overrides.length; i += 2) {
            input.set((String) overrides[i], Json.MAPPER.valueToTree(overrides[i + 1]));
        }
        return VALIDATOR.validateAction(type, input, CONTEXT);
    }

    private static String reason(Result<?> result) {
        return result instanceof Result.Rejected<?>(var reason) ? reason : "accepted";
    }

    private static <T> T value(Result<CoachAction> result, Class<T> type) {
        assertThat(result).isInstanceOf(Result.Accepted.class);
        return type.cast(((Result.Accepted<CoachAction>) result).value());
    }

    static Stream<JsonNode> exampleActions() {
        return RESPONSE.path("proposals").valueStream().map(p -> p.path("action"));
    }

    @ParameterizedTest
    @MethodSource("exampleActions")
    void acceptsEveryActionInTheContractExampleUnchanged(JsonNode action) {
        var type = action.path("type").asString();
        var result = validate(type);
        assertThat(result).isInstanceOf(Result.Accepted.class);
        assertThat((JsonNode) Json.MAPPER.valueToTree(((Result.Accepted<CoachAction>) result).value())).isEqualTo(action);
    }

    @Test
    void rejectsUnknownTools() {
        assertThat(reason(VALIDATOR.validateAction("delete_everything", Json.MAPPER.createObjectNode(), CONTEXT)))
                .isEqualTo("unknown_tool");
    }

    @Test
    void checksRangesTheStrictSchemaCant() {
        assertThat(reason(validate("add_condition", "severity", 11))).isEqualTo("invalid_input:severity");
        assertThat(reason(validate("add_condition", "description", "  "))).isEqualTo("invalid_input:description");
        assertThat(reason(validate("adjust_session", "max_minutes", 5))).isEqualTo("invalid_input:max_minutes");
        assertThat(reason(validate("update_goal", "goals", new String[0]))).isEqualTo("invalid_input:goals");
        assertThat(reason(validate("add_condition", "kind", "sprain"))).isEqualTo("invalid_input:kind");
    }

    @Test
    void rejectsAnOnsetInTheFuture() {
        assertThat(reason(validate("add_condition", "onset", "2026-12-08"))).isEqualTo("onset_in_future");
        assertThat(validate("add_condition", "onset", "2026-12-07")).isInstanceOf(Result.Accepted.class);
    }

    @Test
    void onlyUpdatesConditionsTheUserHas() {
        assertThat(reason(validate("update_condition", "condition_id", UNKNOWN))).isEqualTo("unknown_condition");
        assertThat(reason(validate("update_condition", "severity", null))).isEqualTo("nothing_to_update");
    }

    @Test
    void matchesIdsCaseInsensitivelyAndReturnsTheAppsSpelling() {
        var update = value(validate("update_condition", "condition_id", KNEE.toLowerCase()), UpdateConditionAction.class);
        assertThat(update.getConditionId()).isEqualTo(KNEE);
        var change = value(validate("set_equipment_status", "gym_id", GYM.toLowerCase()), SetEquipmentStatusAction.class);
        assertThat(change.getGymId()).isEqualTo(GYM);
    }

    @Test
    void checksEquipmentChanges() {
        assertThat(reason(validate("set_equipment_status", "gym_id", UNKNOWN))).isEqualTo("unknown_gym");
        assertThat(reason(validate("set_equipment_status", "equipment_id", "hoverboard"))).isEqualTo("invalid_input:equipment_id");
        assertThat(reason(validate("set_equipment_status", "until", "2026-12-06"))).isEqualTo("until_in_past");
        assertThat(reason(validate("set_equipment_status", "status", "absent"))).isEqualTo("until_without_unavailable");
    }

    @Test
    void onlyAdjustsTodaysSession() {
        assertThat(reason(validate("adjust_session", "day", "2026-12-08"))).isEqualTo("not_today");
        var adjustment = value(validate("adjust_session", "avoid_regions", new String[] {"knee", "knee"}), AdjustSessionAction.class);
        assertThat(adjustment.getAvoidRegions()).extracting(Object::toString).containsExactly("knee");
    }

    @Test
    void checksGoals() {
        assertThat(reason(validate("update_goal", "goals", new String[] {"strength", "strength"}))).isEqualTo("duplicate_goals");
        assertThat(reason(validate("update_goal", "target_date", "2026-01-01"))).isEqualTo("target_in_past");
        assertThat(value(validate("update_goal", "target_event", ""), UpdateGoalAction.class).getTargetEvent()).isNull();
    }

    @Test
    void rejectsInputThatIsntAnObject() {
        assertThat(reason(VALIDATOR.validateAction("add_condition", Json.MAPPER.valueToTree("hi"), CONTEXT)))
                .isEqualTo("invalid_input:(root)");
        assertThat(reason(VALIDATOR.validateMemory("save_note", Json.MAPPER.valueToTree(Map.of("text", 3)), CONTEXT)))
                .isEqualTo("accepted");
    }
}
