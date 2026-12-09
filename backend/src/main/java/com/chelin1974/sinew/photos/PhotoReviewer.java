package com.chelin1974.sinew.photos;

import com.anthropic.core.JsonValue;
import com.anthropic.models.messages.CacheControlEphemeral;
import com.anthropic.models.messages.JsonOutputFormat;
import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.OutputConfig;
import com.anthropic.models.messages.StopReason;
import com.anthropic.models.messages.TextBlockParam;
import com.chelin1974.sinew.api.model.Goal;
import com.chelin1974.sinew.api.model.Observation;
import com.chelin1974.sinew.api.model.PhotoReview;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.claude.EventLog;
import com.chelin1974.sinew.claude.MessageCreator;
import com.chelin1974.sinew.photos.ContentGuard.Violation;
import com.chelin1974.sinew.shared.Json;
import com.fasterxml.jackson.annotation.JsonProperty;
import io.micrometer.observation.ObservationRegistry;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;

/**
 * One photo review: eating-risk screen, then Claude with vision, then the content guard.
 * Photos are held in memory for the length of the request and never written or logged.
 */
public final class PhotoReviewer {

    public static final String MODEL = "claude-opus-5-5";

    public static final String REFUSAL_SUMMARY =
            "I couldn't review this set. You can still compare your photos side by side in the app.";
    public static final String FALLBACK_SUMMARY = "Here's what stood out in this check-in.";
    public static final String UNCLEAR_SUMMARY = "These photos were hard to compare, so I haven't made notes this time.";
    public static final String FILTERED_SUMMARY =
            "I couldn't put together notes on this set. You can still compare your photos side by side in the app.";

    /** The model's structured output, before the server's checks. */
    record ReviewOutput(
            PhotoReview.OutcomeEnum outcome,
            String summary,
            List<Observation> observations,
            List<String> suggestions,
            @JsonProperty("photo_issues") List<PhotoReview.PhotoIssuesEnum> photoIssues,
            @JsonProperty("see_a_professional") Boolean seeAProfessional) {

        boolean complete() {
            return Stream.of(outcome, summary, observations, suggestions, photoIssues, seeAProfessional)
                    .allMatch(Objects::nonNull)
                    && observations.stream().allMatch(o -> o.getArea() != null && o.getNote() != null);
        }

        Stream<String> texts() {
            return Stream.concat(
                    Stream.concat(Stream.of(summary), observations.stream().map(Observation::getNote)),
                    suggestions.stream());
        }
    }

    private final MessageCreator messages;
    private final EventLog log;
    private final ObservationRegistry observations;

    public PhotoReviewer(MessageCreator messages, EventLog log) {
        this(messages, log, ObservationRegistry.NOOP);
    }

    public PhotoReviewer(MessageCreator messages, EventLog log, ObservationRegistry observations) {
        this.messages = messages;
        this.log = log;
        this.observations = observations;
    }

    /** The request sent to Claude. Exposed for tests. */
    public MessageCreateParams buildParams(
            PhotoReviewRequest request, List<EatingRiskScreen.Reason> risk, List<Violation> avoid) {
        var schema = JsonOutputFormat.Schema.builder();
        PhotoPrompt.OUTPUT_SCHEMA.forEach((key, value) -> schema.putAdditionalProperty(key, JsonValue.from(value)));
        return MessageCreateParams.builder()
                .model(MODEL)
                .maxTokens(12000)
                .outputConfig(OutputConfig.builder()
                        .effort(OutputConfig.Effort.MEDIUM)
                        .format(JsonOutputFormat.builder().schema(schema.build()).build())
                        .build())
                .systemOfTextBlockParams(List.of(TextBlockParam.builder()
                        .text(PhotoPrompt.SYSTEM_PROMPT)
                        .cacheControl(CacheControlEphemeral.builder().build())
                        .build()))
                .messages(PhotoPrompt.buildMessages(request, risk, avoid))
                .build();
    }

    /**
     * Reviews a check-in, as the "PhotoReviewer.review" span and the {@code sinew.photos.review}
     * timer, tagged with the review's outcome and whether it was in supportive mode.
     */
    public PhotoReview review(PhotoReviewRequest request) {
        var observation = io.micrometer.observation.Observation.createNotStarted("sinew.photos.review", observations)
                .contextualName("PhotoReviewer.review");
        return observation.observe(() -> {
            var review = reviewUnobserved(request);
            observation.lowCardinalityKeyValue("sinew.outcome", String.valueOf(review.getOutcome()));
            observation.lowCardinalityKeyValue("sinew.photos.supportive", String.valueOf(Boolean.TRUE.equals(review.getSupportive())));
            return review;
        });
    }

    private PhotoReview reviewUnobserved(PhotoReviewRequest request) {
        var current = request.getCurrent();
        var earlier = request.getEarlier();
        var risk = EatingRiskScreen.assess(
                request.getGoals(),
                request.getHeightCm(),
                current.getWeightKg() == null ? null
                        : new EatingRiskScreen.WeighIn(current.getTakenOn(), current.getWeightKg()),
                earlier == null || earlier.getWeightKg() == null ? null
                        : new EatingRiskScreen.WeighIn(earlier.getTakenOn(), earlier.getWeightKg()));
        var supportive = !risk.isEmpty();
        var guard = new ContentGuard.Options(request.getGoals().contains(Goal.FAT_LOSS), supportive);
        if (supportive) {
            log.info("photos.supportive", Map.of("reasons", names(risk)));
        }

        var first = ask(request, risk, List.of());
        if (first.isEmpty()) {
            return refusal(supportive);
        }
        var output = first.get();
        var found = violations(output, guard);
        if (!found.isEmpty()) {
            // One retry, telling the model what to leave out. Whatever still breaks a rule is dropped below.
            log.warn("photos.guard_retry", Map.of("violations", names(found)));
            var second = ask(request, risk, found);
            if (second.isEmpty()) {
                return refusal(supportive);
            }
            output = second.get();
            found = violations(output, guard);
            if (!found.isEmpty()) {
                log.warn("photos.guard_filtered", Map.of("violations", names(found)));
            }
        }
        return clean(output, guard).supportive(supportive);
    }

    /** The model's output, or empty if it refused. */
    private Optional<ReviewOutput> ask(PhotoReviewRequest request, List<EatingRiskScreen.Reason> risk, List<Violation> avoid) {
        var response = messages.create(buildParams(request, risk, avoid));
        var photos = request.getCurrent().getPhotos().size()
                + (request.getEarlier() == null ? 0 : request.getEarlier().getPhotos().size());
        var fields = new LinkedHashMap<String, Object>();
        fields.put("stop_reason", response.stopReason().map(StopReason::toString).orElse(null));
        fields.put("photos", photos);
        fields.put("input_tokens", response.usage().inputTokens());
        fields.put("cache_read_input_tokens", response.usage().cacheReadInputTokens().orElse(null));
        fields.put("output_tokens", response.usage().outputTokens());
        log.info("photos.response", fields);

        var stop = response.stopReason().orElse(null);
        if (StopReason.REFUSAL.equals(stop)) {
            return Optional.empty();
        }
        if (!StopReason.END_TURN.equals(stop)) {
            throw new ReviewFailedException("stop_reason " + stop);
        }

        var text = response.content().stream()
                .filter(block -> block.isText())
                .map(block -> block.asText().text())
                .collect(Collectors.joining());
        JsonNode json;
        try {
            json = Json.MAPPER.readTree(text);
        } catch (JacksonException e) {
            throw new ReviewFailedException("output isn't JSON");
        }
        ReviewOutput output;
        try {
            output = json.isObject() ? Json.MAPPER.treeToValue(json, ReviewOutput.class) : null;
        } catch (JacksonException e) {
            output = null;
        }
        if (output == null || !output.complete()) {
            throw new ReviewFailedException("output doesn't match the schema");
        }
        return Optional.of(output);
    }

    private static List<Violation> violations(ReviewOutput output, ContentGuard.Options guard) {
        return output.texts()
                .flatMap(text -> ContentGuard.violations(text, guard).stream())
                .distinct()
                .toList();
    }

    /** Drops anything that breaks a rule or a limit. */
    private static PhotoReview clean(ReviewOutput output, ContentGuard.Options guard) {
        var unclear = output.outcome() == PhotoReview.OutcomeEnum.UNCLEAR;
        var observations = unclear ? List.<Observation>of() : output.observations().stream()
                .filter(o -> ok(o.getNote(), PhotoPrompt.MAX_NOTE_LENGTH, guard))
                .limit(PhotoPrompt.MAX_OBSERVATIONS)
                .map(o -> new Observation(o.getArea(), o.getNote().strip()))
                .toList();
        var suggestions = unclear ? List.<String>of() : output.suggestions().stream()
                .filter(s -> ok(s, PhotoPrompt.MAX_NOTE_LENGTH, guard))
                .limit(PhotoPrompt.MAX_SUGGESTIONS)
                .map(String::strip)
                .toList();

        var summary = output.summary().strip();
        if (!ok(summary, PhotoPrompt.MAX_SUMMARY_LENGTH, guard)) {
            summary = unclear ? UNCLEAR_SUMMARY : !observations.isEmpty() ? FALLBACK_SUMMARY : FILTERED_SUMMARY;
        }

        return new PhotoReview(
                output.outcome(),
                summary,
                new ArrayList<>(observations),
                new ArrayList<>(suggestions),
                new ArrayList<>(new LinkedHashSet<>(output.photoIssues())),
                output.seeAProfessional(),
                false);
    }

    private static boolean ok(String text, int limit, ContentGuard.Options guard) {
        var trimmed = text.strip();
        return !trimmed.isEmpty() && trimmed.length() <= limit && ContentGuard.violations(trimmed, guard).isEmpty();
    }

    private static PhotoReview refusal(boolean supportive) {
        return new PhotoReview(PhotoReview.OutcomeEnum.UNCLEAR, REFUSAL_SUMMARY,
                new ArrayList<>(), new ArrayList<>(), new ArrayList<>(), false, supportive);
    }

    private static List<String> names(List<?> values) {
        return values.stream().map(Object::toString).toList();
    }
}
