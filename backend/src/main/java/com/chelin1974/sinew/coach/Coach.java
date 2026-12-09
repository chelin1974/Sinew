package com.chelin1974.sinew.coach;

import com.anthropic.models.messages.CacheControlEphemeral;
import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.OutputConfig;
import com.anthropic.models.messages.StopReason;
import com.anthropic.models.messages.TextBlockParam;
import com.anthropic.models.messages.Tool;
import com.anthropic.models.messages.ToolChoiceAuto;
import com.anthropic.models.messages.ToolUseBlock;
import com.chelin1974.sinew.api.model.CoachAction;
import com.chelin1974.sinew.api.model.CoachProposal;
import com.chelin1974.sinew.api.model.CoachRedFlags;
import com.chelin1974.sinew.api.model.CoachReply;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.api.model.CoachResponse;
import com.chelin1974.sinew.api.model.MemoryChange;
import com.chelin1974.sinew.api.model.RedFlag;
import com.chelin1974.sinew.api.model.SaveNoteChange;
import com.chelin1974.sinew.claude.EventLog;
import com.chelin1974.sinew.claude.MessageCreator;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.shared.RedFlagGate;
import io.micrometer.observation.Observation;
import io.micrometer.observation.ObservationRegistry;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import tools.jackson.databind.JsonNode;

/** One turn of the coach chat: red-flag gate, then Claude, then validation of its tool calls. */
public final class Coach {

    public static final String MODEL = "claude-opus-5-5";
    public static final int MAX_PROPOSALS = 5;
    public static final int MAX_MEMORY_CHANGES = 5;
    public static final int MAX_REPLY_LENGTH = 4000;

    public static final String REFUSAL_REPLY =
            "I can't help with that one here. If it's about your health, a doctor or physiotherapist is the best person to ask.";
    public static final String PROPOSALS_ONLY_REPLY = "Here's what I'd change. Have a look and confirm if it's right.";
    public static final String EMPTY_REPLY = "Sorry, I didn't quite get that. Could you put it another way?";
    public static final String MEMORY_ONLY_REPLY = "Got it.";

    private final MessageCreator messages;
    private final RedFlagGate gate;
    private final EventLog log;
    private final List<Tool> tools;
    private final ToolCallValidator validator;
    private final ObservationRegistry observations;

    public Coach(MessageCreator messages, RedFlagGate gate, List<String> equipmentIds, EventLog log) {
        this(messages, gate, equipmentIds, log, ObservationRegistry.NOOP);
    }

    public Coach(
            MessageCreator messages,
            RedFlagGate gate,
            List<String> equipmentIds,
            EventLog log,
            ObservationRegistry observations) {
        this.messages = messages;
        this.gate = gate;
        this.log = log;
        this.tools = CoachTools.all(equipmentIds);
        this.validator = new ToolCallValidator(equipmentIds);
        this.observations = observations;
    }

    /** The request sent to Claude for `request`. Exposed for tests. */
    public MessageCreateParams buildParams(CoachRequest request) {
        var builder = MessageCreateParams.builder()
                .model(MODEL)
                .maxTokens(8000)
                // Opus 5.5 always thinks adaptively; effort sets how much. Chat replies are short.
                .outputConfig(OutputConfig.builder().effort(OutputConfig.Effort.MEDIUM).build())
                .systemOfTextBlockParams(List.of(TextBlockParam.builder()
                        .text(CoachPrompt.SYSTEM_PROMPT)
                        .cacheControl(CacheControlEphemeral.builder().build())
                        .build()))
                .toolChoice(ToolChoiceAuto.builder().build())
                .messages(CoachPrompt.buildMessages(request.getMessages(), request.getContext()));
        tools.forEach(builder::addTool);
        return builder.build();
    }

    /**
     * Answers one turn, as the "Coach.respond" span and the {@code sinew.coach.respond} timer,
     * tagged with how it ended: {@code reply}, {@code red_flag} or {@code refusal}.
     */
    public CoachResponse respond(CoachRequest request) {
        var observation = Observation.createNotStarted("sinew.coach.respond", observations)
                .contextualName("Coach.respond");
        return observation.observe(() -> respond(request, observation));
    }

    private CoachResponse respond(CoachRequest request, Observation observation) {
        // Earlier messages were checked when they were sent; only the newest is new.
        var latest = request.getMessages().getLast().getText();
        var flags = gate.check(latest);
        if (!flags.isEmpty()) {
            log.info("coach.red_flag", Map.of("flags", flags.stream().map(RedFlag::getId).toList()));
            observation.lowCardinalityKeyValue("sinew.outcome", "red_flag");
            return new CoachRedFlags(CoachRedFlags.StatusEnum.RED_FLAG, flags);
        }

        var response = messages.create(buildParams(request));
        var usage = new LinkedHashMap<String, Object>();
        usage.put("stop_reason", response.stopReason().map(StopReason::toString).orElse(null));
        usage.put("input_tokens", response.usage().inputTokens());
        usage.put("cache_read_input_tokens", response.usage().cacheReadInputTokens().orElse(null));
        usage.put("output_tokens", response.usage().outputTokens());
        log.info("coach.response", usage);

        if (response.stopReason().filter(StopReason.REFUSAL::equals).isPresent()) {
            observation.lowCardinalityKeyValue("sinew.outcome", "refusal");
            return reply(REFUSAL_REPLY, List.of(), List.of());
        }

        var parts = new ArrayList<String>();
        var proposals = new ArrayList<CoachProposal>();
        var memory = new ArrayList<MemoryChange>();
        for (var block : response.content()) {
            if (block.isText()) {
                var text = block.asText().text().strip();
                if (!text.isEmpty()) {
                    parts.add(text);
                }
            } else if (block.isToolUse()) {
                handleToolCall(block.asToolUse(), request, parts, proposals, memory);
            }
        }

        var text = String.join("\n\n", parts);
        var reply = !text.isEmpty() ? text
                : !proposals.isEmpty() ? PROPOSALS_ONLY_REPLY
                : !memory.isEmpty() ? MEMORY_ONLY_REPLY
                : EMPTY_REPLY;
        observation.lowCardinalityKeyValue("sinew.outcome", "reply");
        observation.highCardinalityKeyValue("sinew.coach.proposals", String.valueOf(proposals.size()));
        observation.highCardinalityKeyValue("sinew.coach.memory_changes", String.valueOf(memory.size()));
        return reply(reply, proposals, memory);
    }

    private void handleToolCall(
            ToolUseBlock call,
            CoachRequest request,
            List<String> parts,
            List<CoachProposal> proposals,
            List<MemoryChange> memory) {
        var name = call.name();
        JsonNode input = Json.MAPPER.valueToTree(call._input().convert(Object.class));

        if (name.equals(CoachTools.REPLY_TOOL)) {
            var text = input.path("text").isString() ? input.path("text").asString().strip() : "";
            if (text.isEmpty() || text.length() > MAX_REPLY_LENGTH) {
                log.warn("coach.reply_rejected", Map.of("reason", "invalid_input:text"));
            } else {
                parts.add(text);
            }
            return;
        }

        if (CoachTools.MEMORY_TOOLS.contains(name)) {
            switch (validator.validateMemory(name, input, request.getContext())) {
                case ToolCallValidator.Result.Rejected<MemoryChange>(var reason) ->
                        log.warn("coach.memory_rejected", Map.of("tool", name, "reason", reason));
                case ToolCallValidator.Result.Accepted<MemoryChange>(var change) -> {
                    if (memory.size() == MAX_MEMORY_CHANGES) {
                        log.warn("coach.memory_rejected", Map.of("tool", name, "reason", "too_many"));
                    } else if (memory.stream().noneMatch(existing -> sameChange(existing, change))) {
                        memory.add(change);
                    }
                }
            }
            return;
        }

        switch (validator.validateAction(name, input, request.getContext())) {
            case ToolCallValidator.Result.Rejected<CoachAction>(var reason) ->
                    log.warn("coach.proposal_rejected", Map.of("tool", name, "reason", reason));
            case ToolCallValidator.Result.Accepted<CoachAction>(var action) -> {
                if (proposals.size() == MAX_PROPOSALS) {
                    log.warn("coach.proposal_rejected", Map.of("tool", name, "reason", "too_many"));
                } else {
                    proposals.add(new CoachProposal(call.id(), action));
                }
            }
        }
    }

    private static boolean sameChange(MemoryChange a, MemoryChange b) {
        if (a instanceof SaveNoteChange first && b instanceof SaveNoteChange second) {
            return first.getText().equalsIgnoreCase(second.getText());
        }
        return a.equals(b);
    }

    private static CoachReply reply(String text, List<CoachProposal> proposals, List<MemoryChange> memory) {
        return new CoachReply(CoachReply.StatusEnum.OK, text, proposals, memory);
    }
}
