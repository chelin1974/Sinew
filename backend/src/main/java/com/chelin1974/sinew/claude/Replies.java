package com.chelin1974.sinew.claude;

import com.anthropic.models.messages.ContentBlock;
import com.anthropic.models.messages.Message;
import com.anthropic.models.messages.StopReason;
import com.chelin1974.sinew.shared.Json;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Optional;
import java.util.function.Predicate;
import java.util.stream.Collectors;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;

/** Reading Claude's replies the same way in every feature. */
public final class Replies {

    private Replies() {
    }

    /**
     * The stop reason and token counts, for the "{feature}.response" log line. Mutable, so a
     * feature can add its own fields.
     */
    public static Map<String, Object> usageFields(Message response) {
        var fields = new LinkedHashMap<String, Object>();
        fields.put("stop_reason", response.stopReason().map(StopReason::toString).orElse(null));
        fields.put("input_tokens", response.usage().inputTokens());
        fields.put("cache_read_input_tokens", response.usage().cacheReadInputTokens().orElse(null));
        fields.put("output_tokens", response.usage().outputTokens());
        return fields;
    }

    /**
     * A structured-output reply read as {@code type}, or empty if the model refused.
     *
     * @param complete whether every field the schema requires is there
     * @throws UnusableReplyException if the model stopped for any other reason than finishing,
     *     or its text isn't a JSON object of the right shape
     */
    public static <T> Optional<T> structured(Message response, Class<T> type, Predicate<? super T> complete) {
        var stop = response.stopReason().orElse(null);
        if (StopReason.REFUSAL.equals(stop)) {
            return Optional.empty();
        }
        if (!StopReason.END_TURN.equals(stop)) {
            throw new UnusableReplyException("stop_reason " + stop);
        }

        var text = response.content().stream()
                .filter(ContentBlock::isText)
                .map(block -> block.asText().text())
                .collect(Collectors.joining());
        JsonNode json;
        try {
            json = Json.MAPPER.readTree(text);
        } catch (JacksonException e) {
            throw new UnusableReplyException("output isn't JSON");
        }
        var output = json.isObject() ? convert(json, type) : null;
        if (output == null || !complete.test(output)) {
            throw new UnusableReplyException("output doesn't match the schema");
        }
        return Optional.of(output);
    }

    private static <T> T convert(JsonNode json, Class<T> type) {
        try {
            return Json.MAPPER.treeToValue(json, type);
        } catch (JacksonException e) {
            return null;
        }
    }
}
