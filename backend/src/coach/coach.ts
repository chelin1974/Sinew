// One turn of the coach chat: red-flag gate, then Claude, then validation.

import type Anthropic from "@anthropic-ai/sdk";
import type { RedFlagGate } from "../redFlags.js";
import { buildMessages, SYSTEM_PROMPT } from "./prompt.js";
import {
  actionSchemas,
  MAX_MEMORY_CHANGES,
  MAX_PROPOSALS,
  REPLY_TOOL,
  replySchema,
  type ActionSchemas,
  type CoachProposal,
  type CoachRequest,
  type CoachResponse,
  type MemoryChange,
} from "./schema.js";
import { coachTools, memoryTools, replyTool } from "./tools.js";
import { isMemoryTool, validateMemoryCall, validateToolCall } from "./validate.js";

export const COACH_MODEL = "claude-opus-5-5";

/** The part of the Anthropic client the coach uses, so tests can pass a fake. */
export interface MessageCreator {
  create(params: Anthropic.MessageCreateParamsNonStreaming): Promise<Anthropic.Message>;
}

/** Structured log events. Never include message text or anything else the user wrote. */
export interface Logger {
  info(event: string, fields?: Record<string, unknown>): void;
  warn(event: string, fields?: Record<string, unknown>): void;
}

export const silentLogger: Logger = { info() {}, warn() {} };

export const REFUSAL_REPLY =
  "I can't help with that one here. If it's about your health, a doctor or physiotherapist is the best person to ask.";
export const PROPOSALS_ONLY_REPLY = "Here's what I'd change. Have a look and confirm if it's right.";
export const EMPTY_REPLY = "Sorry, I didn't quite get that. Could you put it another way?";
export const MEMORY_ONLY_REPLY = "Got it.";

export interface CoachOptions {
  messages: MessageCreator;
  gate: RedFlagGate;
  equipmentIDs: readonly string[];
  logger?: Logger;
  model?: string;
}

export class Coach {
  private readonly messages: MessageCreator;
  private readonly gate: RedFlagGate;
  private readonly logger: Logger;
  private readonly model: string;
  private readonly tools: Anthropic.Tool[];
  private readonly schemas: ActionSchemas;

  constructor(options: CoachOptions) {
    this.messages = options.messages;
    this.gate = options.gate;
    this.logger = options.logger ?? silentLogger;
    this.model = options.model ?? COACH_MODEL;
    this.tools = [...coachTools(options.equipmentIDs), ...memoryTools(), replyTool()];
    this.schemas = actionSchemas(options.equipmentIDs);
  }

  /** The request sent to Claude for `request`. Exposed for tests. */
  buildParams(request: CoachRequest): Anthropic.MessageCreateParamsNonStreaming {
    return {
      model: this.model,
      max_tokens: 8000,
      // Opus 5.5 always thinks adaptively; effort sets how much. Chat replies are short.
      output_config: { effort: "medium" },
      system: [{ type: "text", text: SYSTEM_PROMPT, cache_control: { type: "ephemeral" } }],
      tools: this.tools,
      tool_choice: { type: "auto" },
      messages: buildMessages(request.messages, request.context),
    };
  }

  async respond(request: CoachRequest): Promise<CoachResponse> {
    // Earlier messages were checked when they were sent; only the newest is new.
    const latest = request.messages.at(-1)?.text ?? "";
    const flags = this.gate.check(latest);
    if (flags.length > 0) {
      this.logger.info("coach.red_flag", { flags: flags.map((flag) => flag.id) });
      return { status: "red_flag", flags };
    }

    const response = await this.messages.create(this.buildParams(request));
    this.logger.info("coach.response", {
      stop_reason: response.stop_reason,
      input_tokens: response.usage.input_tokens,
      cache_read_input_tokens: response.usage.cache_read_input_tokens,
      output_tokens: response.usage.output_tokens,
    });

    if (response.stop_reason === "refusal") {
      return { status: "ok", reply: REFUSAL_REPLY, proposals: [], memory: [] };
    }

    const parts: string[] = [];
    const proposals: CoachProposal[] = [];
    const memory: MemoryChange[] = [];
    for (const block of response.content) {
      if (block.type === "text") {
        if (block.text.trim()) parts.push(block.text.trim());
        continue;
      }
      if (block.type !== "tool_use") continue;

      if (block.name === REPLY_TOOL) {
        const parsed = replySchema.safeParse(block.input);
        if (parsed.success && parsed.data.text) parts.push(parsed.data.text);
        else this.logger.warn("coach.reply_rejected", { reason: "invalid_input:text" });
        continue;
      }

      if (isMemoryTool(block.name)) {
        const result = validateMemoryCall(block.name, block.input, request.context);
        if (!result.ok) {
          this.logger.warn("coach.memory_rejected", { tool: block.name, reason: result.reason });
        } else if (memory.length === MAX_MEMORY_CHANGES) {
          this.logger.warn("coach.memory_rejected", { tool: block.name, reason: "too_many" });
        } else if (!memory.some((change) => sameChange(change, result.change))) {
          memory.push(result.change);
        }
        continue;
      }

      const result = validateToolCall(this.schemas, block.name, block.input, request.context);
      if (!result.ok) {
        this.logger.warn("coach.proposal_rejected", { tool: block.name, reason: result.reason });
        continue;
      }
      if (proposals.length === MAX_PROPOSALS) {
        this.logger.warn("coach.proposal_rejected", { tool: block.name, reason: "too_many" });
        continue;
      }
      proposals.push({ id: block.id, action: result.action });
    }

    const text = parts.join("\n\n");
    const reply =
      text || (proposals.length > 0 ? PROPOSALS_ONLY_REPLY : memory.length > 0 ? MEMORY_ONLY_REPLY : EMPTY_REPLY);
    return { status: "ok", reply, proposals, memory };
  }
}

function sameChange(a: MemoryChange, b: MemoryChange): boolean {
  if (a.type === "save_note" && b.type === "save_note") return a.text.toLowerCase() === b.text.toLowerCase();
  if (a.type === "forget_note" && b.type === "forget_note") return a.note_id === b.note_id;
  return false;
}
