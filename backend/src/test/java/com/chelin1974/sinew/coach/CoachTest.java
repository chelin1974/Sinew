package com.chelin1974.sinew.coach;

import static com.chelin1974.sinew.FakeMessages.message;
import static com.chelin1974.sinew.FakeMessages.text;
import static com.chelin1974.sinew.FakeMessages.toolUse;
import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.anthropic.core.ObjectMappers;
import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.FakeMessages;
import com.chelin1974.sinew.RecordingLog;
import com.chelin1974.sinew.api.model.CoachRedFlags;
import com.chelin1974.sinew.api.model.CoachReply;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.api.model.CoachTurn;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.shared.RedFlagGate;
import com.chelin1974.sinew.shared.SharedData;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.IntStream;
import org.junit.jupiter.api.Nested;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;

class CoachTest {

    static final RedFlagGate GATE = RedFlagGate.load(SharedData.bundled());
    static final List<String> EQUIPMENT = SharedData.bundled().equipmentIds();
    static final String BURPEES = "2A3B4C5D-6E7F-4801-92A3-B4C5D6E7F809";

    static final Map<String, Object> SHOULDER = ordered(
            "kind", "injury",
            "region", "shoulder",
            "side", "left",
            "description", "Hurts when pressing overhead",
            "severity", 4,
            "aggravating_movements", List.of("verticalPush"),
            "onset", null,
            "status", "acute",
            "clearance", "unknown");

    static CoachRequest example() {
        return Json.MAPPER.treeToValue(Contract.json("coach-request.example.json"), CoachRequest.class);
    }

    static CoachRequest withLatest(String text) {
        var request = example();
        var messages = new ArrayList<>(request.getMessages());
        messages.set(messages.size() - 1, new CoachTurn(CoachTurn.RoleEnum.USER, text));
        return request.messages(messages);
    }

    static CoachRequest withMessages(CoachTurn... turns) {
        return example().messages(new ArrayList<>(List.of(turns)));
    }

    static CoachTurn turn(CoachTurn.RoleEnum role, String text) {
        return new CoachTurn(role, text);
    }

    static Coach coach(FakeMessages fake, RecordingLog log) {
        return new Coach(fake, GATE, EQUIPMENT, log);
    }

    static Coach coach(FakeMessages fake) {
        return coach(fake, new RecordingLog());
    }

    static JsonNode json(Object value) {
        return Json.MAPPER.valueToTree(value);
    }

    /** JSON the SDK would send for `value`. */
    static JsonNode sdkJson(Object value) {
        try {
            return Json.MAPPER.readTree(ObjectMappers.jsonMapper().writeValueAsString(value));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    static Map<String, Object> ordered(Object... keysAndValues) {
        var map = new LinkedHashMap<String, Object>();
        for (int i = 0; i < keysAndValues.length; i += 2) {
            map.put((String) keysAndValues[i], keysAndValues[i + 1]);
        }
        return map;
    }

    static Map<String, Object> with(Map<String, Object> base, Object... overrides) {
        var copy = new LinkedHashMap<>(base);
        copy.putAll(ordered(overrides));
        return copy;
    }

    @Nested
    class Turn {

        @Test
        void returnsTheReplyAndValidatedProposals() {
            var fake = new FakeMessages(message(List.of(
                    text("Sorry about the shoulder. I'll add it to your profile."),
                    toolUse("toolu_a", "add_condition", SHOULDER)), "tool_use"));
            var response = coach(fake).respond(example());

            var action = ordered("type", "add_condition");
            action.putAll(SHOULDER);
            assertThat(json(response)).isEqualTo(json(ordered(
                    "status", "ok",
                    "reply", "Sorry about the shoulder. I'll add it to your profile.",
                    "proposals", List.of(ordered("id", "toolu_a", "action", action)),
                    "memory", List.of())));
        }

        @Test
        void stopsAtTheRedFlagGateWithoutCallingClaude() {
            var fake = new FakeMessages();
            var response = coach(fake).respond(withLatest("I've had chest pain since this morning"));
            assertThat(response).isInstanceOf(CoachRedFlags.class);
            assertThat(((CoachRedFlags) response).getFlags()).extracting("id").containsExactly("chest-pain");
            assertThat(fake.requests).isEmpty();
        }

        @Test
        void onlyGatesTheNewestMessage() {
            var fake = new FakeMessages(message(List.of(text("Glad you're feeling better."))));
            var response = coach(fake).respond(withMessages(
                    turn(CoachTurn.RoleEnum.USER, "I had a fever last week"),
                    turn(CoachTurn.RoleEnum.COACH, "Rest up."),
                    turn(CoachTurn.RoleEnum.USER, "I'm better now")));
            assertThat(response).isInstanceOf(CoachReply.class);
        }

        @Test
        void dropsInvalidProposalsAndLogsWhyWithoutTheUsersWords() {
            var log = new RecordingLog();
            var fake = new FakeMessages(message(List.of(
                    text("Done."),
                    toolUse("t1", "update_condition", ordered(
                            "condition_id", "11111111-2222-4333-8444-555555555555",
                            "severity", 2, "status", null, "clearance", null, "aggravating_movements", null)),
                    toolUse("t2", "add_condition", with(SHOULDER, "severity", 42)),
                    toolUse("t3", "launch_rocket", Map.of()))));
            var response = coach(fake, log).respond(example());

            assertThat(json(response)).isEqualTo(json(ordered(
                    "status", "ok", "reply", "Done.", "proposals", List.of(), "memory", List.of())));
            assertThat(log.warnings()).containsExactly(
                    Map.of("event", "coach.proposal_rejected", "tool", "update_condition", "reason", "unknown_condition"),
                    Map.of("event", "coach.proposal_rejected", "tool", "add_condition", "reason", "invalid_input:severity"),
                    Map.of("event", "coach.proposal_rejected", "tool", "launch_rocket", "reason", "unknown_tool"));
        }

        @Test
        void capsTheNumberOfProposals() {
            var content = new ArrayList<Map<String, Object>>();
            content.add(text("Ok"));
            IntStream.range(0, 7).forEach(i -> content.add(toolUse("t" + i, "add_condition", SHOULDER)));
            var response = (CoachReply) coach(new FakeMessages(message(content))).respond(example());
            assertThat(response.getProposals()).hasSize(5);
        }

        @Test
        void writesAReplyWhenClaudeOnlyCallsTools() {
            var fake = new FakeMessages(message(List.of(toolUse("t", "add_condition", SHOULDER)), "tool_use"));
            assertThat(((CoachReply) coach(fake).respond(example())).getReply()).isEqualTo(Coach.PROPOSALS_ONLY_REPLY);
        }

        @Test
        void handlesAnEmptyAnswer() {
            var response = coach(new FakeMessages(message(List.of()))).respond(example());
            assertThat(json(response)).isEqualTo(json(ordered(
                    "status", "ok", "reply", Coach.EMPTY_REPLY, "proposals", List.of(), "memory", List.of())));
        }

        @Test
        void handlesARefusalWithoutPassingOnPartialOutput() {
            var fake = new FakeMessages(message(List.of(text("partial"), toolUse("t", "add_condition", SHOULDER)), "refusal"));
            assertThat(json(coach(fake).respond(example()))).isEqualTo(json(ordered(
                    "status", "ok", "reply", Coach.REFUSAL_REPLY, "proposals", List.of(), "memory", List.of())));
        }

        @Test
        void passesApiErrorsOnToTheCaller() {
            var error = new IllegalStateException("boom");
            assertThatThrownBy(() -> coach(new FakeMessages(error)).respond(example())).isSameAs(error);
        }

        @Test
        void sendsACacheableStableRequest() {
            var fake = new FakeMessages(message(List.of(text("Hi"))), message(List.of(text("Hi"))));
            var coach = coach(fake);
            coach.respond(example());
            coach.respond(withLatest("Something else entirely"));

            var first = fake.body(0);
            var second = fake.body(1);
            assertThat(first.path("model").asString()).isEqualTo("claude-opus-5-5");
            assertThat(first.path("output_config")).isEqualTo(json(Map.of("effort", "medium")));
            assertThat(first.path("tool_choice")).isEqualTo(json(Map.of("type", "auto")));
            assertThat(first.path("system")).isEqualTo(json(List.of(ordered(
                    "text", CoachPrompt.SYSTEM_PROMPT, "type", "text", "cache_control", Map.of("type", "ephemeral")))));
            // Tools and system prompt are the cached prefix, so they must not change between requests.
            assertThat(second.path("tools").toString()).isEqualTo(first.path("tools").toString());
            assertThat(second.path("system")).isEqualTo(first.path("system"));
            // No budget_tokens or disabled thinking, which Opus 5.5 rejects.
            assertThat(first.has("thinking")).isFalse();
        }

        @Test
        void keepsTheSystemPromptFreeOfPerUserValues() {
            assertThat(CoachPrompt.SYSTEM_PROMPT).doesNotContainPattern("\\d{4}-\\d{2}-\\d{2}").doesNotContain("${");
        }
    }

    @Nested
    class BuildingMessages {

        private List<JsonNode> build(CoachRequest request) {
            return sdkJson(CoachPrompt.buildMessages(request.getMessages(), request.getContext())).valueStream().toList();
        }

        private static List<String> texts(JsonNode message) {
            var content = message.path("content");
            return content.isString() ? List.of(content.asString())
                    : content.valueStream().map(block -> block.path("text").asString()).toList();
        }

        @Test
        void putsDecisionsInTheNextUserMessageAndTheStateInTheLast() {
            var messages = build(example());
            assertThat(messages).extracting(m -> m.path("role").asString()).containsExactly("user", "assistant", "user");
            assertThat(texts(messages.get(0))).containsExactly("The cable machine is broken today");
            assertThat(messages.get(1).path("content").asString())
                    .isEqualTo("Thanks for letting me know. I'll swap your cable rows for dumbbell rows today.");

            var last = texts(messages.get(2));
            assertThat(last).hasSize(3);
            assertThat(last.get(0)).startsWith("<user_state>\n{").contains("\"today\": \"2026-12-07\"");
            assertThat(last.get(1)).isEqualTo("<decisions>\nWhat the user did with the changes you proposed:\n"
                    + "- Cable stack at Main gym is out of use until 2026-12-07: confirmed\n</decisions>");
            assertThat(last.get(2)).isEqualTo("Also my left shoulder hurts when I press overhead, about a 4 out of 10");
        }

        @Test
        void dropsCoachTurnsBeforeTheFirstUserMessage() {
            var messages = build(withMessages(turn(CoachTurn.RoleEnum.COACH, "Welcome!"), turn(CoachTurn.RoleEnum.USER, "Hi")));
            assertThat(messages).extracting(m -> m.path("role").asString()).containsExactly("user");
        }

        @Test
        void skipsEmptyCoachTurns() {
            var messages = build(withMessages(
                    turn(CoachTurn.RoleEnum.USER, "Hi"),
                    turn(CoachTurn.RoleEnum.COACH, "  "),
                    turn(CoachTurn.RoleEnum.USER, "Hello?")));
            assertThat(messages).extracting(m -> m.path("role").asString()).containsExactly("user", "user");
        }
    }

    @Nested
    class Notes {

        @Test
        void returnsSavedAndForgottenNotesAlongsideProposals() {
            var fake = new FakeMessages(message(List.of(
                    text("Noted, I'll keep your sessions short and burpees are back in."),
                    toolUse("toolu_a", "save_note", Map.of("text", " Has about 40 minutes on weekdays ")),
                    toolUse("toolu_b", "forget_note", Map.of("note_id", BURPEES.toLowerCase())),
                    toolUse("toolu_c", "add_condition", SHOULDER)), "tool_use"));
            var response = (CoachReply) coach(fake).respond(example());

            assertThat(response.getProposals()).extracting("id").containsExactly("toolu_c");
            assertThat(json(response).path("memory")).isEqualTo(json(List.of(
                    ordered("type", "save_note", "text", "Has about 40 minutes on weekdays"),
                    ordered("type", "forget_note", "note_id", BURPEES))));
        }

        @Test
        void dropsRepeatedUnknownAndInvalidNotesAndLogsWhyWithoutTheNote() {
            var log = new RecordingLog();
            var fake = new FakeMessages(message(List.of(
                    text("Ok."),
                    toolUse("a", "save_note", Map.of("text", "dislikes BURPEES")),
                    toolUse("b", "forget_note", Map.of("note_id", "11111111-2222-4333-8444-555555555555")),
                    toolUse("c", "save_note", Map.of("text", "x".repeat(201))),
                    toolUse("d", "save_note", Map.of("text", "Likes rowing")),
                    toolUse("e", "save_note", Map.of("text", "likes rowing"))), "tool_use"));
            var response = (CoachReply) coach(fake, log).respond(example());

            assertThat(json(response).path("memory")).isEqualTo(json(List.of(ordered("type", "save_note", "text", "Likes rowing"))));
            assertThat(log.warnings()).extracting(w -> w.get("reason"))
                    .containsExactly("duplicate_note", "unknown_note", "invalid_input:text");
            assertThat(log.events.toString()).doesNotContain("BURPEES");
        }

        @Test
        void capsTheChangesInOneReply() {
            var content = new ArrayList<Map<String, Object>>();
            content.add(text("Ok."));
            IntStream.range(0, 7).forEach(i -> content.add(toolUse("t" + i, "save_note", Map.of("text", "Fact " + i))));
            var response = (CoachReply) coach(new FakeMessages(message(content, "tool_use"))).respond(example());
            assertThat(response.getMemory()).hasSize(5);
        }

        @Test
        void writesAReplyWhenClaudeOnlySavesANote() {
            var fake = new FakeMessages(message(List.of(toolUse("a", "save_note", Map.of("text", "Likes rowing"))), "tool_use"));
            assertThat(((CoachReply) coach(fake).respond(example())).getReply()).isEqualTo(Coach.MEMORY_ONLY_REPLY);
        }

        @Test
        void offersTheNoteAndReplyToolsAfterTheActionTools() {
            var fake = new FakeMessages(message(List.of(text("Hi"))));
            coach(fake).respond(example());
            var names = fake.body(0).path("tools").valueStream().map(t -> t.path("name").asString()).toList();
            assertThat(names.subList(names.size() - 3, names.size())).containsExactly("save_note", "forget_note", "reply_to_user");
        }

        @Test
        void sendsTheNotesInTheUsersState() {
            var messages = sdkJson(CoachPrompt.buildMessages(example().getMessages(), example().getContext()));
            var state = messages.get(messages.size() - 1).path("content").get(0).path("text").asString();
            assertThat(state).contains("Dislikes burpees");
            assertThat(CoachPrompt.SYSTEM_PROMPT).contains("Never note:");
        }
    }

    @Nested
    class RepliesSentWithTools {

        @Test
        void usesTheReplyToolTextSinceTextBesideToolCallsIsHiddenOnOpus55() {
            var fake = new FakeMessages(message(List.of(
                    toolUse("r", "reply_to_user", Map.of("text", "I'll remember you train at 4pm.")),
                    toolUse("a", "save_note", Map.of("text", "Trains around 4pm")),
                    toolUse("b", "add_condition", SHOULDER)), "tool_use"));
            var response = (CoachReply) coach(fake).respond(example());
            assertThat(response.getReply()).isEqualTo("I'll remember you train at 4pm.");
            assertThat(response.getProposals()).extracting("id").containsExactly("b");
            assertThat(json(response).path("memory")).isEqualTo(json(List.of(ordered("type", "save_note", "text", "Trains around 4pm"))));
        }

        @Test
        void fallsBackWhenTheReplyToolsTextIsEmpty() {
            var fake = new FakeMessages(message(List.of(
                    toolUse("r", "reply_to_user", Map.of("text", "  ")),
                    toolUse("b", "add_condition", SHOULDER)), "tool_use"));
            assertThat(((CoachReply) coach(fake).respond(example())).getReply()).isEqualTo(Coach.PROPOSALS_ONLY_REPLY);
        }
    }
}
