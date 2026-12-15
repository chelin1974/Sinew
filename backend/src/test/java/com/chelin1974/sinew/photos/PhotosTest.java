package com.chelin1974.sinew.photos;

import static com.chelin1974.sinew.Contract.swiftEnumCases;
import static com.chelin1974.sinew.Contract.swiftSource;
import static com.chelin1974.sinew.FakeMessages.message;
import static com.chelin1974.sinew.FakeMessages.text;
import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.anthropic.models.messages.Message;
import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.FakeMessages;
import com.chelin1974.sinew.RecordingLog;
import com.chelin1974.sinew.api.model.Goal;
import com.chelin1974.sinew.api.model.Observation;
import com.chelin1974.sinew.api.model.Photo;
import com.chelin1974.sinew.api.model.PhotoReview;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.claude.UnusableReplyException;
import com.chelin1974.sinew.shared.ContentGuard.Options;
import com.chelin1974.sinew.shared.ContentGuard.Violation;
import com.chelin1974.sinew.shared.ContentGuard;
import com.chelin1974.sinew.shared.EatingRiskScreen;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.web.RequestChecks;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import org.junit.jupiter.api.Nested;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;
import org.junit.jupiter.params.provider.ValueSource;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

class PhotosTest {

    private static final Validator VALIDATOR = Validation.buildDefaultValidatorFactory().getValidator();
    private static final JsonNode REQUEST_JSON = Contract.json("photo-review-request.example.json");

    static PhotoReviewRequest request() {
        return Json.MAPPER.treeToValue(REQUEST_JSON, PhotoReviewRequest.class);
    }

    static PhotoReviewRequest withRequest(Consumer<ObjectNode> change) {
        var json = (ObjectNode) REQUEST_JSON.deepCopy();
        change.accept(json);
        return Json.MAPPER.treeToValue(json, PhotoReviewRequest.class);
    }

    static Map<String, Object> output(Object... overrides) {
        var output = new LinkedHashMap<String, Object>();
        output.put("outcome", "reviewed");
        output.put("summary", "Steady progress since last month.");
        output.put("observations", List.of(Map.of("area", "shoulders", "note", "A bit more shape through the shoulders.")));
        output.put("suggestions", List.of("Keep your current pulling volume."));
        output.put("photo_issues", List.of());
        output.put("see_a_professional", false);
        for (int i = 0; i < overrides.length; i += 2) {
            output.put((String) overrides[i], overrides[i + 1]);
        }
        return output;
    }

    static Message json(Object value) {
        return json(value, "end_turn");
    }

    static Message json(Object value, String stop) {
        return message(List.of(text(Json.MAPPER.writeValueAsString(value))), stop);
    }

    static PhotoReview review(FakeMessages fake) {
        return new PhotoReviewer(fake, new RecordingLog()).review(request());
    }

    static PhotoReview review(FakeMessages fake, PhotoReviewRequest request) {
        return new PhotoReviewer(fake, new RecordingLog()).review(request);
    }

    static List<String> values(Enum<?>[] constants) {
        return Arrays.stream(constants).map(Object::toString).toList();
    }

    @Test
    void sharedEnumsMatchSinewKit() {
        var review = swiftSource("Progress/PhotoReview.swift");
        assertThat(swiftEnumCases(review, "Area")).isEqualTo(values(Observation.AreaEnum.values()));
        assertThat(swiftEnumCases(review, "PhotoIssue")).isEqualTo(values(PhotoReview.PhotoIssuesEnum.values()));
        assertThat(swiftEnumCases(swiftSource("Progress/PhotoCheckIn.swift"), "PhotoPose")).isEqualTo(values(Photo.PoseEnum.values()));
        assertThat(swiftEnumCases(swiftSource("Progress/EatingRiskScreen.swift"), "Reason"))
                .isEqualTo(values(EatingRiskScreen.Reason.values()));
    }

    @Test
    void theRequestExampleIsValid() {
        assertThat(accepted(REQUEST_JSON)).isTrue();
        assertThat(request().getEarlier().getTakenOn()).hasToString("2026-11-03");
        assertThat(request().getHeightCm()).isEqualTo(180);
    }

    @Nested
    class RequestValidation {

        static ObjectNode photo(JsonNode json, int index) {
            return (ObjectNode) json.path("current").path("photos").get(index);
        }

        static Stream<Arguments> invalid() {
            var png = Base64.getEncoder().encodeToString(new byte[] {(byte) 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0});
            return Stream.of(
                    Arguments.of("no photos", (Consumer<ObjectNode>) j -> ((ObjectNode) j.path("current")).putArray("photos")),
                    Arguments.of("a pose twice", (Consumer<ObjectNode>) j ->
                            ((ArrayNode) j.path("current").path("photos")).add(photo(j, 0).deepCopy())),
                    Arguments.of("an unknown pose", (Consumer<ObjectNode>) j -> photo(j, 0).put("pose", "left")),
                    Arguments.of("not base64", (Consumer<ObjectNode>) j -> photo(j, 0).put("jpeg", "not base64!")),
                    Arguments.of("a PNG", (Consumer<ObjectNode>) j -> photo(j, 0).put("jpeg", png)),
                    Arguments.of("an earlier check-in on the same day", (Consumer<ObjectNode>) j ->
                            ((ObjectNode) j.path("earlier")).put("taken_on", j.path("current").path("taken_on").asString())),
                    Arguments.of("an earlier check-in after the current one", (Consumer<ObjectNode>) j ->
                            ((ObjectNode) j.path("earlier")).put("taken_on", "2026-12-05")),
                    Arguments.of("an impossible date", (Consumer<ObjectNode>) j -> ((ObjectNode) j.path("current")).put("taken_on", "2026-02-30")),
                    Arguments.of("an implausible weight", (Consumer<ObjectNode>) j -> ((ObjectNode) j.path("current")).put("weight_kg", 3)),
                    Arguments.of("an implausible height", (Consumer<ObjectNode>) j -> j.put("height_cm", 20)),
                    Arguments.of("an unknown goal", (Consumer<ObjectNode>) j -> j.putArray("goals").add("bulk")),
                    Arguments.of("duplicate goals", (Consumer<ObjectNode>) j -> j.putArray("goals").add("strength").add("strength")));
        }

        @ParameterizedTest(name = "rejects {0}")
        @MethodSource("invalid")
        void rejects(String description, Consumer<ObjectNode> change) {
            var json = (ObjectNode) REQUEST_JSON.deepCopy();
            change.accept(json);
            assertThat(accepted(json)).isFalse();
        }

        @Test
        void rejectsAPhotoOverTheSizeLimit() {
            var big = new byte[1_600_000];
            big[0] = (byte) 0xff;
            big[1] = (byte) 0xd8;
            big[2] = (byte) 0xff;
            var json = (ObjectNode) REQUEST_JSON.deepCopy();
            photo(json, 0).put("jpeg", Base64.getEncoder().encodeToString(big));
            assertThat(accepted(json)).isFalse();
        }

        @Test
        void acceptsAFirstCheckInWithNothingOptional() {
            var json = (ObjectNode) REQUEST_JSON.deepCopy();
            json.putNull("earlier");
            json.remove("height_cm");
            ((ObjectNode) json.path("current")).remove(List.of("weight_kg", "waist_cm"));
            assertThat(accepted(json)).isTrue();
        }
    }

    static boolean accepted(JsonNode json) {
        PhotoReviewRequest request;
        try {
            request = Json.MAPPER.treeToValue(json, PhotoReviewRequest.class);
        } catch (JacksonException e) {
            return false;
        }
        return VALIDATOR.validate(request).isEmpty() && RequestChecks.photos(request).isEmpty();
    }

    @Nested
    class EatingRisk {

        record Case(String name, List<Goal> goals, Double heightCm, EatingRiskScreen.WeighIn latest,
                    EatingRiskScreen.WeighIn earlier, List<String> reasons) {
            @Override
            public String toString() {
                return name;
            }
        }

        static EatingRiskScreen.WeighIn weighIn(JsonNode json) {
            return json.isNull() || json.isMissingNode() ? null
                    : new EatingRiskScreen.WeighIn(java.time.LocalDate.parse(json.path("day").asString()), json.path("weight_kg").asDouble());
        }

        static Stream<Case> cases() {
            return Contract.json("eating-risk-cases.json").valueStream().map(c -> new Case(
                    c.path("name").asString(),
                    c.path("goals").valueStream().map(g -> Goal.fromValue(g.asString())).toList(),
                    c.path("height_cm").isNull() ? null : c.path("height_cm").asDouble(),
                    weighIn(c.path("latest")),
                    weighIn(c.path("earlier")),
                    c.path("reasons").valueStream().map(JsonNode::asString).toList()));
        }

        @ParameterizedTest(name = "{0}")
        @MethodSource("cases")
        void sharedCases(Case c) {
            assertThat(values(EatingRiskScreen.assess(c.goals(), c.heightCm(), c.latest(), c.earlier()).toArray(Enum[]::new)))
                    .isEqualTo(c.reasons());
        }
    }

    @Nested
    class Guard {

        static final Options PLAIN = new Options(false, false);
        static final Options FAT_LOSS = new Options(true, false);
        static final Options SUPPORTIVE = new Options(true, true);

        @ParameterizedTest
        @ValueSource(strings = {
                "More shape through the shoulders from the front.",
                "You're standing a little taller in the side photo.",
                "Your upper back has developed well; keep the current pulling volume.",
                "Your conditioning work seems to be paying off.",
                "Progress often shows in strength before the mirror."})
        void allows(String text) {
            assertThat(ContentGuard.violations(text, PLAIN)).isEmpty();
            assertThat(ContentGuard.violations(text, SUPPORTIVE)).isEmpty();
        }

        static Stream<Arguments> flagged() {
            return Stream.of(
                    Arguments.of("You look to be around 15% body fat.", Violation.BODY_FAT_NUMBER),
                    Arguments.of("Your body fat looks lower, maybe 18.", Violation.BODY_FAT_NUMBER),
                    Arguments.of("Your BMI seems healthy.", Violation.BODY_FAT_NUMBER),
                    Arguments.of("You look more attractive.", Violation.APPEARANCE),
                    Arguments.of("Less flabby around the arms.", Violation.APPEARANCE),
                    Arguments.of("A little less fat on the hips.", Violation.APPEARANCE),
                    Arguments.of("There is a mole on your back worth checking.", Violation.MEDICAL),
                    Arguments.of("Your spine shows some scoliosis.", Violation.MEDICAL),
                    Arguments.of("There's some asymmetry between your shoulders.", Violation.MEDICAL),
                    Arguments.of("You could lose some weight around the middle.", Violation.WEIGHT_PRESSURE),
                    Arguments.of("Looking leaner overall.", Violation.WEIGHT_PRESSURE));
        }

        @ParameterizedTest(name = "flags \"{0}\" as {1}")
        @MethodSource("flagged")
        void flags(String text, Violation violation) {
            assertThat(ContentGuard.violations(text, PLAIN)).contains(violation);
        }

        @Test
        void allowsTalkOfFatLossWhenItsAGoal() {
            assertThat(ContentGuard.violations("Looking leaner overall, which fits your fat loss goal.", FAT_LOSS)).isEmpty();
            assertThat(ContentGuard.violations("Your waist looks trimmer.", FAT_LOSS)).isEmpty();
        }

        @Test
        void inSupportiveModeFlagsAnyTalkOfSizeWeightOrFood() {
            assertThat(ContentGuard.violations("Looking leaner overall.", SUPPORTIVE))
                    .contains(Violation.WEIGHT_PRESSURE, Violation.SIZE_TALK);
            assertThat(ContentGuard.violations("Your waist looks trimmer.", SUPPORTIVE)).contains(Violation.SIZE_TALK);
            assertThat(ContentGuard.violations("Make sure you're eating enough.", SUPPORTIVE)).contains(Violation.SIZE_TALK);
            assertThat(ContentGuard.violations("Bigger shoulders already.", SUPPORTIVE)).contains(Violation.SIZE_TALK);
        }
    }

    @Nested
    class Reviewer {

        private static List<JsonNode> content(FakeMessages fake, int index) {
            return fake.body(index).path("messages").get(0).path("content").valueStream().toList();
        }

        private static List<String> texts(FakeMessages fake, int index) {
            return content(fake, index).stream()
                    .filter(b -> b.path("type").asString().equals("text"))
                    .map(b -> b.path("text").asString())
                    .toList();
        }

        @Test
        void sendsThePhotosAsImagesWithACachedSystemPromptAndStructuredOutput() {
            var fake = new FakeMessages(json(output()));
            var result = review(fake);
            var expected = new HashMap<>(output());
            expected.put("supportive", false);
            assertThat((JsonNode) Json.MAPPER.valueToTree(result)).isEqualTo(Json.MAPPER.valueToTree(expected));

            var params = fake.body(0);
            assertThat(params.path("model").asString()).isEqualTo("claude-opus-5-5");
            assertThat(params.path("output_config").path("format").path("type").asString()).isEqualTo("json_schema");
            assertThat(params.path("system").get(0).path("text").asString()).isEqualTo(PhotoPrompt.SYSTEM_PROMPT);
            assertThat(params.path("system").get(0).path("cache_control").path("type").asString()).isEqualTo("ephemeral");
            assertThat(params.has("thinking")).isFalse();

            var images = content(fake, 0).stream().filter(b -> b.path("type").asString().equals("image")).toList();
            assertThat(images).hasSize(3).allSatisfy(image -> {
                assertThat(image.path("source").path("type").asString()).isEqualTo("base64");
                assertThat(image.path("source").path("media_type").asString()).isEqualTo("image/jpeg");
            });
            // Earlier photos come first, each labelled.
            var labels = texts(fake, 0);
            assertThat(labels.subList(0, 4)).containsExactly(
                    "Earlier check-in, 2026-11-03:", "front photo:", "Current check-in, 2026-12-01:", "front photo:");
            assertThat(labels.getLast()).contains("\"supportive_mode\": false", "\"weight_kg\": 78.2", "28 days earlier");
        }

        @Test
        void neverPutsPhotoBytesInTheText() {
            var fake = new FakeMessages(json(output()));
            review(fake);
            var photo = REQUEST_JSON.path("current").path("photos").get(0).path("jpeg").asString();
            assertThat(String.join("\n", texts(fake, 0))).doesNotContain(photo);
            assertThat(fake.body(0).path("system").toString()).doesNotContain(photo);
        }

        @Test
        void turnsOnSupportiveModeAndLeavesOutMeasurementsWhenTheScreenFindsARisk() {
            var risky = withRequest(j -> {
                j.putArray("goals").add("fatLoss");
                j.put("height_cm", 170);
                ((ObjectNode) j.path("current")).put("weight_kg", 52);
                ((ObjectNode) j.path("earlier")).put("weight_kg", 56);
            });
            var fake = new FakeMessages(json(output()));
            assertThat(review(fake, risky).getSupportive()).isTrue();
            var details = texts(fake, 0).getLast();
            assertThat(details).contains("\"supportive_mode\": true").doesNotContain("weight_kg");
        }

        @Test
        void asksOnceMoreWhenTheNotesBreakARuleSayingWhatToLeaveOut() {
            var bad = output("observations", List.of(Map.of("area", "core", "note", "Looks like about 14% body fat now.")));
            var fake = new FakeMessages(json(bad), json(output()));
            var result = review(fake);
            assertThat(fake.requests).hasSize(2);
            assertThat(texts(fake, 1).getLast()).contains("numbers or percentages about the body");
            assertThat(result.getObservations()).extracting(Observation::getNote)
                    .containsExactly("A bit more shape through the shoulders.");
        }

        @Test
        void dropsNotesThatStillBreakARuleAfterTheRetry() {
            var bad = output(
                    "summary", "You look more attractive.",
                    "observations", List.of(
                            Map.of("area", "core", "note", "Looks like about 14% body fat now."),
                            Map.of("area", "posture", "note", "Standing taller.")),
                    "suggestions", List.of("Try to lose weight around the waist."));
            var result = review(new FakeMessages(json(bad), json(bad)));
            assertThat(result.getSummary()).isEqualTo(PhotoReviewer.FALLBACK_SUMMARY);
            assertThat(result.getObservations()).extracting(o -> o.getArea() + ": " + o.getNote())
                    .containsExactly("posture: Standing taller.");
            assertThat(result.getSuggestions()).isEmpty();
        }

        @Test
        void usesANeutralSummaryWhenNothingIsLeft() {
            var bad = output("summary", "Your BMI looks fine.", "observations", List.of(), "suggestions", List.of());
            assertThat(review(new FakeMessages(json(bad), json(bad))).getSummary()).isEqualTo(PhotoReviewer.FILTERED_SUMMARY);
        }

        @Test
        void dropsNotesThatAreTooLongAndCapsTheCounts() {
            var observations = new ArrayList<Object>();
            observations.add(Map.of("area", "arms", "note", "x".repeat(301)));
            IntStream.range(0, 8).forEach(i -> observations.add(Map.of("area", "legs", "note", "Stronger-looking legs.")));
            var many = output("observations", observations, "suggestions", List.of("One.", "Two.", "Three.", "Four."));
            var result = review(new FakeMessages(json(many)));
            assertThat(result.getObservations()).hasSize(6).allMatch(o -> o.getArea() == Observation.AreaEnum.LEGS);
            assertThat(result.getSuggestions()).containsExactly("One.", "Two.", "Three.");
        }

        @Test
        void keepsUnclearReviewsFreeOfNotes() {
            var unclear = output("outcome", "unclear", "summary", "", "photo_issues", List.of("lighting", "lighting"));
            var result = review(new FakeMessages(json(unclear)));
            assertThat(result.getOutcome()).isEqualTo(PhotoReview.OutcomeEnum.UNCLEAR);
            assertThat(result.getSummary()).isEqualTo(PhotoReviewer.UNCLEAR_SUMMARY);
            assertThat(result.getObservations()).isEmpty();
            assertThat(result.getSuggestions()).isEmpty();
            assertThat(result.getPhotoIssues()).containsExactly(PhotoReview.PhotoIssuesEnum.LIGHTING);
        }

        @Test
        void passesOnSeeAProfessional() {
            assertThat(review(new FakeMessages(json(output("see_a_professional", true)))).getSeeAProfessional()).isTrue();
        }

        @Test
        void answersARefusalWithANeutralUnclearReview() {
            var result = review(new FakeMessages(json(Map.of(), "refusal")));
            assertThat(result.getOutcome()).isEqualTo(PhotoReview.OutcomeEnum.UNCLEAR);
            assertThat(result.getSummary()).isEqualTo(PhotoReviewer.REFUSAL_SUMMARY);
            assertThat(result.getObservations()).isEmpty();
        }

        static Stream<Arguments> unusable() {
            return Stream.of(
                    Arguments.of("truncated output", json(output(), "max_tokens"), "stop_reason max_tokens"),
                    Arguments.of("text that isn't JSON", message(List.of(text("Looking great!"))), "output isn't JSON"),
                    Arguments.of("JSON in the wrong shape", json(Map.of("outcome", "great")), "output doesn't match the schema"));
        }

        @ParameterizedTest(name = "fails on {0}")
        @MethodSource("unusable")
        void failsOn(String description, Message response, String reason) {
            assertThatThrownBy(() -> review(new FakeMessages(response)))
                    .isInstanceOfSatisfying(UnusableReplyException.class,
                            e -> assertThat(e.reason()).isEqualTo(reason));
        }

        @Test
        void logsCountsAndCategoriesButNeverNotesOrPhotos() {
            var log = new RecordingLog();
            var bad = output("summary", "You look 20% leaner.");
            new PhotoReviewer(new FakeMessages(json(bad), json(bad)), log).review(request());
            var logged = log.events.toString();
            assertThat(logged).contains("photos.guard_retry").doesNotContain("leaner");
            assertThat(logged).doesNotContain(REQUEST_JSON.path("current").path("photos").get(0).path("jpeg").asString());
        }
    }
}
