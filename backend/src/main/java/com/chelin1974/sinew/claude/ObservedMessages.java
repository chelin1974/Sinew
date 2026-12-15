package com.chelin1974.sinew.claude;

import com.anthropic.models.messages.Message;
import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.StopReason;
import io.micrometer.core.instrument.DistributionSummary;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.observation.Observation;
import io.micrometer.observation.ObservationRegistry;

/**
 * A {@link MessageCreator} that traces and measures each call to Claude, following the
 * OpenTelemetry GenAI semantic conventions: a span named "chat {model}", the
 * {@code gen_ai.client.operation} duration and the {@code gen_ai.client.token.usage}
 * histogram ("input" and "output", plus "cache_read" and "cache_creation" for prompt caching, which
 * is billed at other rates). Every attribute has a small, fixed set of values; prompts and replies are never
 * recorded.
 */
public final class ObservedMessages implements MessageCreator {

    private final MessageCreator messages;
    private final String feature;
    private final ObservationRegistry observations;
    private final MeterRegistry meters;

    /**
     * @param feature what the call is for, "coach", "photos" or "workouts", so each can be told apart.
     */
    public ObservedMessages(MessageCreator messages, String feature, ObservationRegistry observations, MeterRegistry meters) {
        this.messages = messages;
        this.feature = feature;
        this.observations = observations;
        this.meters = meters;
    }

    @Override
    public Message create(MessageCreateParams params) {
        var model = params.model().asString();
        var observation = Observation.createNotStarted("gen_ai.client.operation", observations)
                .contextualName("chat " + model)
                .lowCardinalityKeyValue("gen_ai.operation.name", "chat")
                .lowCardinalityKeyValue("gen_ai.provider.name", "anthropic")
                .lowCardinalityKeyValue("gen_ai.request.model", model)
                .lowCardinalityKeyValue("sinew.feature", feature);
        return observation.observe(() -> {
            var message = messages.create(params);
            observation.lowCardinalityKeyValue("gen_ai.response.finish_reasons",
                    message.stopReason().map(StopReason::toString).orElse("none"));
            var usage = message.usage();
            recordTokens(model, "input", usage.inputTokens());
            recordTokens(model, "output", usage.outputTokens());
            // Cached prompt tokens are billed differently from input, so they're counted apart.
            usage.cacheReadInputTokens().filter(tokens -> tokens > 0).ifPresent(tokens -> recordTokens(model, "cache_read", tokens));
            usage.cacheCreationInputTokens().filter(tokens -> tokens > 0).ifPresent(tokens -> recordTokens(model, "cache_creation", tokens));
            return message;
        });
    }

    private void recordTokens(String model, String type, long tokens) {
        DistributionSummary.builder("gen_ai.client.token.usage")
                .description("Tokens used per call to Claude")
                .baseUnit("{token}")
                .tag("gen_ai.operation.name", "chat")
                .tag("gen_ai.provider.name", "anthropic")
                .tag("gen_ai.request.model", model)
                .tag("gen_ai.token.type", type)
                .tag("sinew.feature", feature)
                .register(meters)
                .record(tokens);
    }
}
