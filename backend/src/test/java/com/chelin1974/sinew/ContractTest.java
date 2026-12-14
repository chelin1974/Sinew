package com.chelin1974.sinew;

import static org.assertj.core.api.Assertions.assertThat;

import com.anthropic.core.ObjectMappers;
import com.chelin1974.sinew.api.model.CoachRedFlags;
import com.chelin1974.sinew.api.model.CoachReply;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.api.model.CoachResponse;
import com.chelin1974.sinew.api.model.PhotoReview;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.api.model.WorkoutAdvice;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.coach.CoachTools;
import com.chelin1974.sinew.photos.PhotoPrompt;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.shared.SharedData;
import com.chelin1974.sinew.workouts.AdvicePrompt;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import org.junit.jupiter.params.provider.ValueSource;
import tools.jackson.databind.JsonNode;

/**
 * The example files in contract/ are valid against the models generated from openapi.yaml, and
 * the parts of the server written by hand (the coach's tools, the reviewer's output schema)
 * agree with the spec.
 */
class ContractTest {

    private static final Validator VALIDATOR = Validation.buildDefaultValidatorFactory().getValidator();

    @Test
    void requestExamplesAreValid() {
        var coach = Json.MAPPER.treeToValue(Contract.json("coach-request.example.json"), CoachRequest.class);
        assertThat(VALIDATOR.validate(coach)).isEmpty();
        assertThat(coach.getMessages()).hasSize(3);
        assertThat(coach.getContext().getNotes()).extracting("text").contains("Dislikes burpees");

        var photos = Json.MAPPER.treeToValue(Contract.json("photo-review-request.example.json"), PhotoReviewRequest.class);
        assertThat(VALIDATOR.validate(photos)).isEmpty();
        assertThat(photos.getCurrent().getPhotos().getFirst().getJpeg()).startsWith((byte) 0xff, (byte) 0xd8);

        var advice = Json.MAPPER.treeToValue(Contract.json("workout-advice-request.example.json"), WorkoutAdviceRequest.class);
        assertThat(VALIDATOR.validate(advice)).isEmpty();
        assertThat(advice.getCardio().getFinisher()).isTrue();
    }

    @Test
    void adviceResponseExampleRoundTrips() {
        var json = Contract.json("workout-advice-response.example.json");
        var advice = Json.MAPPER.treeToValue(json, WorkoutAdvice.class);
        assertThat(VALIDATOR.validate(advice)).isEmpty();
        assertThat((JsonNode) Json.MAPPER.valueToTree(advice)).isEqualTo(json);
    }

    @ParameterizedTest
    @ValueSource(strings = {"coach-response.example.json", "coach-red-flag-response.example.json"})
    void coachResponseExamplesRoundTrip(String name) {
        var json = Contract.json(name);
        var response = Json.MAPPER.treeToValue(json, CoachResponse.class);
        assertThat(VALIDATOR.validate(response)).isEmpty();
        assertThat(response).isInstanceOfAny(CoachReply.class, CoachRedFlags.class);
        assertThat((JsonNode) Json.MAPPER.valueToTree(response)).isEqualTo(json);
    }

    @Test
    void connectionCheckExampleRoundTrips() {
        var json = Contract.json("connection-check-response.example.json");
        var check = Json.MAPPER.treeToValue(json, com.chelin1974.sinew.api.model.ConnectionCheck.class);
        assertThat(VALIDATOR.validate(check)).isEmpty();
        assertThat((JsonNode) Json.MAPPER.valueToTree(check)).isEqualTo(json);
        assertThat(check.getModel()).isEqualTo(com.chelin1974.sinew.coach.Coach.MODEL);
    }

    @ParameterizedTest
    @ValueSource(strings = {"photo-review-response.example.json", "photo-review-unclear-response.example.json"})
    void photoResponseExamplesRoundTrip(String name) {
        var json = Contract.json(name);
        var review = Json.MAPPER.treeToValue(json, PhotoReview.class);
        assertThat(VALIDATOR.validate(review)).isEmpty();
        assertThat((JsonNode) Json.MAPPER.valueToTree(review)).isEqualTo(json);
    }

    @Test
    void everyActionTypeIsInTheResponseExample() {
        var types = Contract.json("coach-response.example.json").path("proposals").valueStream()
                .map(p -> p.path("action").path("type").asString()).toList();
        assertThat(types).isEqualTo(CoachTools.ACTION_TOOLS);
    }

    static Stream<String> toolSchemas() {
        return Stream.concat(CoachTools.ACTION_TOOLS.stream(), CoachTools.MEMORY_TOOLS.stream());
    }

    /** Each tool takes exactly the fields of its schema in the spec, with the same enum values. */
    @ParameterizedTest
    @MethodSource("toolSchemas")
    void toolSchemasMatchTheSpec(String name) throws Exception {
        var mapping = Stream.of("CoachAction", "MemoryChange")
                .map(union -> Contract.schema(union).path("discriminator").path("mapping").path(name))
                .filter(JsonNode::isString)
                .findFirst().orElseThrow().asString();
        var spec = Contract.schema(mapping.substring(mapping.lastIndexOf('/') + 1)).path("properties");

        var tool = CoachTools.all(SharedData.bundled().equipmentIds()).stream()
                .filter(t -> t.name().equals(name)).findFirst().orElseThrow();
        var toolJson = Json.MAPPER.readTree(ObjectMappers.jsonMapper().writeValueAsString(tool));
        var properties = toolJson.path("input_schema").path("properties");

        var specFields = new ArrayList<String>(spec.propertyNames());
        specFields.remove("type");
        assertThat(properties.propertyNames()).containsExactlyElementsOf(specFields);
        for (var field : specFields) {
            // The spec leaves equipment open: the catalogue is SinewKit's equipment.json, which the tool lists.
            var expected = field.equals("equipment_id")
                    ? SharedData.bundled().equipmentIds()
                    : enumValues(resolve(spec.path(field)));
            assertThat(enumValues(properties.path(field))).as(field).isEqualTo(expected);
        }
    }

    @Test
    void reviewOutputSchemaMatchesTheSpec() {
        var spec = Contract.schema("PhotoReview").path("properties");
        var output = Json.MAPPER.valueToTree(PhotoPrompt.OUTPUT_SCHEMA).path("properties");
        var specFields = new ArrayList<String>(spec.propertyNames());
        specFields.remove("supportive");
        assertThat(output.propertyNames()).containsExactlyElementsOf(specFields);
        for (var field : specFields) {
            assertThat(enumValues(output.path(field))).as(field).isEqualTo(enumValues(resolve(spec.path(field))));
        }
    }

    @Test
    void adviceOutputSchemaMatchesTheSpec() {
        var spec = Contract.schema("WorkoutAdvice").path("properties");
        var output = Json.MAPPER.valueToTree(AdvicePrompt.OUTPUT_SCHEMA).path("properties");
        var specFields = new ArrayList<String>(spec.propertyNames());
        specFields.remove("supportive");
        assertThat(output.propertyNames()).containsExactlyElementsOf(specFields);
        assertThat(output.path("next_session").path("properties").propertyNames())
                .containsExactlyElementsOf(Contract.schema("NextSessionAdvice").path("properties").propertyNames());
        assertThat(enumValues(output.path("next_session").path("properties").path("intensity")))
                .isEqualTo(enumValues(Contract.schema("Intensity")));
        assertThat(output.path("stretches").path("items").path("properties").propertyNames())
                .containsExactlyElementsOf(Contract.schema("Stretch").path("properties").propertyNames());
    }

    /** Follows `$ref`s into the spec's components. */
    private static JsonNode resolve(JsonNode schema) {
        if (schema.has("$ref")) {
            var ref = schema.path("$ref").asString();
            return resolve(Contract.schema(ref.substring(ref.lastIndexOf('/') + 1)));
        }
        if (schema.has("items")) {
            var copy = schema.deepCopy();
            ((tools.jackson.databind.node.ObjectNode) copy).set("items", resolve(schema.path("items")));
            return copy;
        }
        return schema;
    }

    /** Every enum value anywhere in a schema, without null, in order. */
    private static List<String> enumValues(JsonNode schema) {
        var values = new ArrayList<String>();
        if (schema.has("enum")) {
            schema.path("enum").forEach(v -> {
                if (!v.isNull() && !v.asString().equals("null")) {
                    values.add(v.asString());
                }
            });
        }
        for (var key : List.of("items", "anyOf")) {
            if (schema.path(key).isArray()) {
                schema.path(key).forEach(s -> values.addAll(enumValues(s)));
            } else if (schema.path(key).isObject()) {
                values.addAll(enumValues(schema.path(key)));
            }
        }
        return values;
    }
}
