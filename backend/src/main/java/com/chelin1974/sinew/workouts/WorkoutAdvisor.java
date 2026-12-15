package com.chelin1974.sinew.workouts;

import com.anthropic.core.JsonValue;
import com.anthropic.models.messages.CacheControlEphemeral;
import com.anthropic.models.messages.JsonOutputFormat;
import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.OutputConfig;
import com.anthropic.models.messages.StopReason;
import com.anthropic.models.messages.TextBlockParam;
import com.chelin1974.sinew.api.model.Goal;
import com.chelin1974.sinew.api.model.Intensity;
import com.chelin1974.sinew.api.model.NextSessionAdvice;
import com.chelin1974.sinew.api.model.Stretch;
import com.chelin1974.sinew.api.model.WorkoutAdvice;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.claude.EventLog;
import com.chelin1974.sinew.claude.MessageCreator;
import com.chelin1974.sinew.photos.ContentGuard;
import com.chelin1974.sinew.photos.ContentGuard.Violation;
import com.chelin1974.sinew.photos.EatingRiskScreen;
import com.chelin1974.sinew.shared.Json;
import com.fasterxml.jackson.annotation.JsonProperty;
import io.micrometer.observation.Observation;
import io.micrometer.observation.ObservationRegistry;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.regex.Pattern;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;

/**
 * Advice after a workout: eating-risk screen, then Claude, then the content guard. Nothing about
 * the workout is stored on the server.
 */
public final class WorkoutAdvisor {

    public static final String MODEL = "claude-opus-5-5";

    public static final String FALLBACK_HEADLINE = "Nice work today.";
    public static final String FALLBACK_NOTE = "Keep to your plan, and go lighter if you still feel tired.";

    /** Calorie numbers, which the advice never gives, whatever the user's goals. */
    private static final Pattern CALORIE_NUMBER = Pattern.compile(
            "\\d[\\d,.]*\\s*(-|–|to)?\\s*\\d*\\s*(k?cals?|kilocalories|calories)\\b", Pattern.CASE_INSENSITIVE);

    /** The model's structured output, before the server's checks. */
    record AdviceOutput(
            String headline,
            @JsonProperty("next_session") NextSessionAdvice nextSession,
            List<String> recovery,
            List<Stretch> stretches,
            List<String> nutrition) {

        boolean complete() {
            return Stream.of(headline, nextSession, recovery, stretches, nutrition).allMatch(Objects::nonNull)
                    && nextSession.getIntensity() != null && nextSession.getNote() != null
                    && stretches.stream().allMatch(s -> s.getName() != null && s.getTarget() != null
                            && s.getSeconds() != null && s.getNote() != null);
        }

        /** Every text shown to the user. In supportive mode nutrition is dropped, so it isn't checked. */
        Stream<String> texts(boolean supportive) {
            return Stream.of(
                    Stream.of(headline, nextSession.getNote()),
                    recovery.stream(),
                    stretches.stream().flatMap(s -> Stream.of(s.getName(), s.getTarget(), s.getNote())),
                    supportive ? Stream.<String>empty() : nutrition.stream()).flatMap(s -> s);
        }
    }

    private final MessageCreator messages;
    private final EventLog log;
    private final ObservationRegistry observations;

    public WorkoutAdvisor(MessageCreator messages, EventLog log) {
        this(messages, log, ObservationRegistry.NOOP);
    }

    public WorkoutAdvisor(MessageCreator messages, EventLog log, ObservationRegistry observations) {
        this.messages = messages;
        this.log = log;
        this.observations = observations;
    }

    /** The request sent to Claude. Exposed for tests. */
    public MessageCreateParams buildParams(WorkoutAdviceRequest request, boolean supportive, List<Violation> avoid) {
        var schema = JsonOutputFormat.Schema.builder();
        AdvicePrompt.OUTPUT_SCHEMA.forEach((key, value) -> schema.putAdditionalProperty(key, JsonValue.from(value)));
        return MessageCreateParams.builder()
                .model(MODEL)
                .maxTokens(8000)
                .outputConfig(OutputConfig.builder()
                        .effort(OutputConfig.Effort.LOW)
                        .format(JsonOutputFormat.builder().schema(schema.build()).build())
                        .build())
                .systemOfTextBlockParams(List.of(TextBlockParam.builder()
                        .text(AdvicePrompt.SYSTEM_PROMPT)
                        .cacheControl(CacheControlEphemeral.builder().build())
                        .build()))
                .messages(AdvicePrompt.buildMessages(request, supportive, avoid))
                .build();
    }

    /**
     * Advice for a finished workout, as the "WorkoutAdvisor.advise" span and the
     * {@code sinew.workouts.advice} timer, tagged with how it ended ("advice", "retried" when the
     * content guard asked again, or "refusal") and whether it was in supportive mode.
     */
    public WorkoutAdvice advise(WorkoutAdviceRequest request) {
        var observation = Observation.createNotStarted("sinew.workouts.advice", observations)
                .contextualName("WorkoutAdvisor.advise");
        return observation.observe(() -> {
            var advice = adviseUnobserved(request, observation);
            observation.lowCardinalityKeyValue("sinew.workouts.supportive", String.valueOf(Boolean.TRUE.equals(advice.getSupportive())));
            return advice;
        });
    }

    private WorkoutAdvice adviseUnobserved(WorkoutAdviceRequest request, Observation observation) {
        var risk = EatingRiskScreen.assess(
                request.getGoals(),
                request.getHeightCm(),
                request.getBodyWeightKg() == null || request.getWeighedOn() == null ? null
                        : new EatingRiskScreen.WeighIn(request.getWeighedOn(), request.getBodyWeightKg()),
                request.getEarlierWeightKg() == null || request.getEarlierWeighedOn() == null ? null
                        : new EatingRiskScreen.WeighIn(request.getEarlierWeighedOn(), request.getEarlierWeightKg()));
        var supportive = !risk.isEmpty();
        var guard = new ContentGuard.Options(request.getGoals().contains(Goal.FAT_LOSS), supportive);
        if (supportive) {
            log.info("workouts.supportive", Map.of("reasons", risk.stream().map(Object::toString).toList()));
        }

        var first = ask(request, supportive, List.of());
        if (first.isEmpty()) {
            observation.lowCardinalityKeyValue("sinew.outcome", "refusal");
            return fallback(supportive);
        }
        var output = first.get();
        var found = violations(output, guard);
        var retried = !found.isEmpty();
        if (retried) {
            // One retry, telling the model what to leave out. Whatever still breaks a rule is dropped below.
            log.warn("workouts.guard_retry", Map.of("violations", found.stream().map(Object::toString).toList()));
            var second = ask(request, supportive, found);
            if (second.isEmpty()) {
                observation.lowCardinalityKeyValue("sinew.outcome", "refusal");
                return fallback(supportive);
            }
            output = second.get();
            found = violations(output, guard);
            if (!found.isEmpty()) {
                log.warn("workouts.guard_filtered", Map.of("violations", found.stream().map(Object::toString).toList()));
            }
        }
        observation.lowCardinalityKeyValue("sinew.outcome", retried ? "retried" : "advice");
        return clean(output, guard);
    }

    /** The model's output, or empty if it refused. */
    private Optional<AdviceOutput> ask(WorkoutAdviceRequest request, boolean supportive, List<Violation> avoid) {
        var response = messages.create(buildParams(request, supportive, avoid));
        var fields = new LinkedHashMap<String, Object>();
        fields.put("stop_reason", response.stopReason().map(StopReason::toString).orElse(null));
        fields.put("input_tokens", response.usage().inputTokens());
        fields.put("cache_read_input_tokens", response.usage().cacheReadInputTokens().orElse(null));
        fields.put("output_tokens", response.usage().outputTokens());
        log.info("workouts.response", fields);

        var stop = response.stopReason().orElse(null);
        if (StopReason.REFUSAL.equals(stop)) {
            return Optional.empty();
        }
        if (!StopReason.END_TURN.equals(stop)) {
            throw new AdviceFailedException("stop_reason " + stop);
        }

        var text = response.content().stream()
                .filter(block -> block.isText())
                .map(block -> block.asText().text())
                .collect(Collectors.joining());
        JsonNode json;
        try {
            json = Json.MAPPER.readTree(text);
        } catch (JacksonException e) {
            throw new AdviceFailedException("output isn't JSON");
        }
        AdviceOutput output;
        try {
            output = json.isObject() ? Json.MAPPER.treeToValue(json, AdviceOutput.class) : null;
        } catch (JacksonException e) {
            output = null;
        }
        if (output == null || !output.complete()) {
            throw new AdviceFailedException("output doesn't match the schema");
        }
        return Optional.of(output);
    }

    static List<Violation> violations(AdviceOutput output, ContentGuard.Options guard) {
        return output.texts(guard.supportive())
                .flatMap(text -> ContentGuard.violations(text, guard).stream())
                .distinct()
                .toList();
    }

    /** Drops anything that breaks a rule or a limit. In supportive mode there's no nutrition advice at all. */
    private static WorkoutAdvice clean(AdviceOutput output, ContentGuard.Options guard) {
        var headline = output.headline().strip();
        if (!ok(headline, AdvicePrompt.MAX_HEADLINE_LENGTH, guard)) {
            headline = FALLBACK_HEADLINE;
        }
        var intensity = output.nextSession().getIntensity();
        var note = output.nextSession().getNote().strip();
        if (!ok(note, AdvicePrompt.MAX_TIP_LENGTH, guard)) {
            note = intensity == Intensity.AS_PLANNED ? FALLBACK_NOTE : "";
        }
        var stretches = output.stretches().stream()
                .filter(s -> ok(s.getName(), AdvicePrompt.MAX_STRETCH_NAME_LENGTH, guard)
                        && ok(s.getTarget(), AdvicePrompt.MAX_STRETCH_NAME_LENGTH, guard)
                        && ok(s.getNote(), AdvicePrompt.MAX_STRETCH_NOTE_LENGTH, guard))
                .limit(AdvicePrompt.MAX_STRETCHES)
                .map(s -> new Stretch(s.getName().strip(), s.getTarget().strip(),
                        Math.clamp(s.getSeconds(), AdvicePrompt.MIN_STRETCH_SECONDS, AdvicePrompt.MAX_STRETCH_SECONDS),
                        s.getNote().strip()))
                .toList();
        return new WorkoutAdvice(
                headline,
                new NextSessionAdvice(intensity, note),
                tips(output.recovery(), guard),
                new ArrayList<>(stretches),
                guard.supportive() ? new ArrayList<>() : tips(output.nutrition(), guard),
                guard.supportive());
    }

    private static List<String> tips(List<String> tips, ContentGuard.Options guard) {
        return new ArrayList<>(tips.stream()
                .filter(t -> ok(t, AdvicePrompt.MAX_TIP_LENGTH, guard))
                .limit(AdvicePrompt.MAX_TIPS)
                .map(String::strip)
                .toList());
    }

    private static boolean ok(String text, int limit, ContentGuard.Options guard) {
        var trimmed = text.strip();
        return !trimmed.isEmpty() && trimmed.length() <= limit
                && !CALORIE_NUMBER.matcher(trimmed).find()
                && ContentGuard.violations(trimmed, guard).isEmpty();
    }

    /** When the model refuses: the numbers still show in the app, with a plain note under them. */
    static WorkoutAdvice fallback(boolean supportive) {
        return new WorkoutAdvice(FALLBACK_HEADLINE, new NextSessionAdvice(Intensity.AS_PLANNED, FALLBACK_NOTE),
                new ArrayList<>(), new ArrayList<>(), new ArrayList<>(), supportive);
    }
}
