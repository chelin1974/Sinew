package com.chelin1974.sinew;

import com.anthropic.core.ObjectMappers;
import com.anthropic.models.messages.Message;
import com.anthropic.models.messages.MessageCreateParams;
import com.chelin1974.sinew.claude.MessageCreator;
import com.chelin1974.sinew.shared.Json;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import tools.jackson.databind.JsonNode;

/** A fake Messages API that returns responses in order and records each request. */
public final class FakeMessages implements MessageCreator {

    public final List<MessageCreateParams> requests = new ArrayList<>();
    private final Deque<Object> queue;

    /** Each response is a {@link Message} or a {@link RuntimeException} to throw. */
    public FakeMessages(Object... responses) {
        this.queue = new ArrayDeque<>(List.of(responses));
    }

    @Override
    public Message create(MessageCreateParams params) {
        requests.add(params);
        var next = queue.poll();
        if (next == null) {
            throw new IllegalStateException("No fake response left");
        }
        if (next instanceof RuntimeException error) {
            throw error;
        }
        return (Message) next;
    }

    /** The request as the JSON the SDK would send, for assertions. */
    public JsonNode body(int index) {
        try {
            return Json.MAPPER.readTree(ObjectMappers.jsonMapper().writeValueAsString(requests.get(index)._body()));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    public static Map<String, Object> text(String text) {
        return Map.of("type", "text", "text", text);
    }

    public static Map<String, Object> toolUse(String id, String name, Object input) {
        return Map.of("type", "tool_use", "id", id, "name", name, "input", input);
    }

    public static Message message(List<Map<String, Object>> content) {
        return message(content, "end_turn");
    }

    /** A Messages API response with `content` blocks. */
    public static Message message(List<Map<String, Object>> content, String stopReason) {
        return message(content, stopReason, Map.of(
                "input_tokens", 100, "output_tokens", 20,
                "cache_creation_input_tokens", 0, "cache_read_input_tokens", 0));
    }

    /** A Messages API response with `content` blocks and the given `usage`. */
    public static Message message(List<Map<String, Object>> content, String stopReason, Map<String, Object> usage) {
        var blocks = content.stream().map(block -> {
            var copy = new LinkedHashMap<String, Object>(block);
            if ("text".equals(block.get("type"))) {
                copy.put("citations", null);
            } else {
                copy.put("caller", Map.of("type", "direct"));
            }
            return copy;
        }).toList();
        var json = new LinkedHashMap<String, Object>();
        json.put("id", "msg_test");
        json.put("type", "message");
        json.put("role", "assistant");
        json.put("model", "claude-opus-5-5");
        json.put("content", blocks);
        json.put("stop_reason", stopReason);
        json.put("stop_sequence", null);
        json.put("usage", usage);
        try {
            var mapper = ObjectMappers.jsonMapper();
            return mapper.readValue(mapper.writeValueAsString(json), Message.class);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }
}
