// One photo review: eating-risk screen, then Claude with vision, then the content guard.
// Photos are held in memory for the length of the request and never written or logged.

import type Anthropic from "@anthropic-ai/sdk";
import { silentLogger, type Logger, type MessageCreator } from "../coach/coach.js";
import { violations, type GuardOptions, type Violation } from "./guard.js";
import { buildMessages, SYSTEM_PROMPT } from "./prompt.js";
import { assessEatingRisk, type RiskReason } from "./risk.js";
import {
  MAX_NOTE_LENGTH,
  MAX_OBSERVATIONS,
  MAX_SUGGESTIONS,
  MAX_SUMMARY_LENGTH,
  reviewOutput,
  reviewOutputJSONSchema,
  type PhotoReview,
  type PhotoReviewRequest,
  type ReviewOutput,
} from "./schema.js";

export const REVIEW_MODEL = "claude-opus-5-5";

export const REFUSAL_SUMMARY =
  "I couldn't review this set. You can still compare your photos side by side in the app.";
export const FALLBACK_SUMMARY = "Here's what stood out in this check-in.";
export const UNCLEAR_SUMMARY = "These photos were hard to compare, so I haven't made notes this time.";
export const FILTERED_SUMMARY =
  "I couldn't put together notes on this set. You can still compare your photos side by side in the app.";

/** The model's answer couldn't be used. The server reports it as unavailable. */
export class ReviewFailedError extends Error {
  constructor(readonly reason: string) {
    super(`Photo review failed: ${reason}`);
    this.name = "ReviewFailedError";
  }
}

export interface PhotoReviewerOptions {
  messages: MessageCreator;
  logger?: Logger;
  model?: string;
}

export class PhotoReviewer {
  private readonly messages: MessageCreator;
  private readonly logger: Logger;
  private readonly model: string;

  constructor(options: PhotoReviewerOptions) {
    this.messages = options.messages;
    this.logger = options.logger ?? silentLogger;
    this.model = options.model ?? REVIEW_MODEL;
  }

  /** The request sent to Claude. Exposed for tests. */
  buildParams(
    request: PhotoReviewRequest,
    risk: readonly RiskReason[],
    avoid: readonly Violation[] = [],
  ): Anthropic.MessageCreateParamsNonStreaming {
    return {
      model: this.model,
      max_tokens: 12000,
      output_config: { effort: "medium", format: { type: "json_schema", schema: reviewOutputJSONSchema } },
      system: [{ type: "text", text: SYSTEM_PROMPT, cache_control: { type: "ephemeral" } }],
      messages: buildMessages(request, risk, avoid),
    };
  }

  async review(request: PhotoReviewRequest): Promise<PhotoReview> {
    const risk = assessEatingRisk(
      request.goals,
      request.height_cm,
      request.current.weight_kg != null ? { day: request.current.taken_on, weight_kg: request.current.weight_kg } : null,
      request.earlier?.weight_kg != null ? { day: request.earlier.taken_on, weight_kg: request.earlier.weight_kg } : null,
    );
    const supportive = risk.length > 0;
    const guard: GuardOptions = { fatLossGoal: request.goals.includes("fatLoss"), supportive };
    if (supportive) this.logger.info("photos.supportive", { reasons: risk });

    const first = await this.ask(request, risk, []);
    if (first === "refused") return refusal(supportive);

    let found = outputViolations(first, guard);
    let output = first;
    if (found.length > 0) {
      // One retry, telling the model what to leave out. Whatever still breaks a rule is dropped below.
      this.logger.warn("photos.guard_retry", { violations: found });
      const second = await this.ask(request, risk, found);
      if (second === "refused") return refusal(supportive);
      output = second;
      found = outputViolations(second, guard);
      if (found.length > 0) this.logger.warn("photos.guard_filtered", { violations: found });
    }
    return { ...clean(output, guard), supportive };
  }

  private async ask(
    request: PhotoReviewRequest,
    risk: readonly RiskReason[],
    avoid: readonly Violation[],
  ): Promise<ReviewOutput | "refused"> {
    const response = await this.messages.create(this.buildParams(request, risk, avoid));
    this.logger.info("photos.response", {
      stop_reason: response.stop_reason,
      photos: request.current.photos.length + (request.earlier?.photos.length ?? 0),
      input_tokens: response.usage.input_tokens,
      cache_read_input_tokens: response.usage.cache_read_input_tokens,
      output_tokens: response.usage.output_tokens,
    });

    if (response.stop_reason === "refusal") return "refused";
    if (response.stop_reason !== "end_turn") throw new ReviewFailedError(`stop_reason ${response.stop_reason}`);

    const text = response.content
      .filter((block): block is Anthropic.TextBlock => block.type === "text")
      .map((block) => block.text)
      .join("");
    let json: unknown;
    try {
      json = JSON.parse(text);
    } catch {
      throw new ReviewFailedError("output isn't JSON");
    }
    const parsed = reviewOutput.safeParse(json);
    if (!parsed.success) throw new ReviewFailedError("output doesn't match the schema");
    return parsed.data;
  }
}

function outputViolations(output: ReviewOutput, guard: GuardOptions): Violation[] {
  const texts = [output.summary, ...output.observations.map((o) => o.note), ...output.suggestions];
  return [...new Set(texts.flatMap((text) => violations(text, guard)))];
}

/** Drops anything that breaks a rule or a limit. */
function clean(output: ReviewOutput, guard: GuardOptions): ReviewOutput {
  const ok = (text: string, limit: number) => {
    const trimmed = text.trim();
    return trimmed.length > 0 && trimmed.length <= limit && violations(trimmed, guard).length === 0;
  };
  const unclear = output.outcome === "unclear";
  const observations = unclear
    ? []
    : output.observations
        .filter((o) => ok(o.note, MAX_NOTE_LENGTH))
        .slice(0, MAX_OBSERVATIONS)
        .map((o) => ({ area: o.area, note: o.note.trim() }));
  const suggestions = unclear
    ? []
    : output.suggestions
        .filter((s) => ok(s, MAX_NOTE_LENGTH))
        .slice(0, MAX_SUGGESTIONS)
        .map((s) => s.trim());

  let summary = output.summary.trim();
  if (!ok(summary, MAX_SUMMARY_LENGTH)) {
    summary = unclear ? UNCLEAR_SUMMARY : observations.length > 0 ? FALLBACK_SUMMARY : FILTERED_SUMMARY;
  }

  return {
    outcome: output.outcome,
    summary,
    observations,
    suggestions,
    photo_issues: [...new Set(output.photo_issues)],
    see_a_professional: output.see_a_professional,
  };
}

function refusal(supportive: boolean): PhotoReview {
  return {
    outcome: "unclear",
    summary: REFUSAL_SUMMARY,
    observations: [],
    suggestions: [],
    photo_issues: [],
    see_a_professional: false,
    supportive,
  };
}
