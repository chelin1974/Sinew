package com.chelin1974.sinew.coach;

import static org.assertj.core.api.Assertions.assertThat;

import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.web.RequestChecks;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import java.util.List;
import java.util.Map;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

/** What the server accepts as a coach request: the generated model's constraints plus RequestChecks. */
class CoachRequestTest {

    private static final Validator VALIDATOR = Validation.buildDefaultValidatorFactory().getValidator();
    private static final JsonNode EXAMPLE = Contract.json("coach-request.example.json");
    private static final Map<String, Object> MINIMAL_CONTEXT =
            Map.of("today", "2026-12-07", "goals", List.of(), "conditions", List.of(), "gyms", List.of());

    static CoachRequest parse(Object json) {
        return Json.MAPPER.convertValue(json, CoachRequest.class);
    }

    static boolean accepted(Object json) {
        CoachRequest request;
        try {
            request = parse(json);
        } catch (JacksonException | IllegalArgumentException e) {
            return false;
        }
        return VALIDATOR.validate(request).isEmpty() && RequestChecks.coach(request).isEmpty();
    }

    private static ObjectNode example(String field, Object value) {
        var copy = (ObjectNode) EXAMPLE.deepCopy();
        copy.set(field, Json.MAPPER.valueToTree(value));
        return copy;
    }

    private static ObjectNode exampleContext(String field, Object value) {
        var copy = (ObjectNode) EXAMPLE.deepCopy();
        ((ObjectNode) copy.path("context")).set(field, Json.MAPPER.valueToTree(value));
        return copy;
    }

    @Test
    void acceptsTheContractExample() {
        assertThat(accepted(EXAMPLE)).isTrue();
        assertThat(parse(EXAMPLE).getContext().getGyms().getFirst().getUnavailable()).containsExactly("cable-stack");
    }

    @Test
    void acceptsMissingOptionalFieldsAsSwiftLeavesOutNilValues() {
        var minimal = Map.of("messages", List.of(Map.of("role", "user", "text", "Hi", "proposals", List.of())), "context", MINIMAL_CONTEXT);
        assertThat(accepted(minimal)).isTrue();
    }

    @Test
    void defaultsMissingProposalsAndNotesToEmptyLists() {
        var request = parse(Map.of("messages", List.of(Map.of("role", "user", "text", "Hi")), "context", MINIMAL_CONTEXT));
        assertThat(request.getMessages().getFirst().getProposals()).isEmpty();
        assertThat(request.getContext().getNotes()).isEmpty();
    }

    static Stream<Arguments> invalid() {
        return Stream.of(
                Arguments.of("the last message is from the coach",
                        example("messages", List.of(Map.of("role", "coach", "text", "Hi", "proposals", List.of())))),
                Arguments.of("the message is blank",
                        example("messages", List.of(Map.of("role", "user", "text", "   ", "proposals", List.of())))),
                Arguments.of("the message is too long",
                        example("messages", List.of(Map.of("role", "user", "text", "x".repeat(2001), "proposals", List.of())))),
                Arguments.of("there are no messages", example("messages", List.of())),
                Arguments.of("today isn't a date", exampleContext("today", "tomorrow")),
                Arguments.of("today is an impossible date", exampleContext("today", "2026-02-30")),
                Arguments.of("a goal is unknown", exampleContext("goals", List.of("flying"))),
                Arguments.of("there are too many notes", exampleContext("notes", IntStream.range(0, 31)
                        .mapToObj(i -> Map.of("id", "00000000-0000-4000-8000-%012d".formatted(i), "text", "x"))
                        .toList())),
                Arguments.of("a note id isn't a UUID", exampleContext("notes", List.of(Map.of("id", "note-1", "text", "x")))));
    }

    @ParameterizedTest(name = "rejects a request where {0}")
    @MethodSource("invalid")
    void rejects(String description, JsonNode json) {
        assertThat(accepted(json)).isFalse();
    }
}
