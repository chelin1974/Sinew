// The photo reviewer's system prompt and the conversion of a request into Messages API input.
// The system prompt is stable and cached; everything about this user goes in the user message.

import type Anthropic from "@anthropic-ai/sdk";
import type { Violation } from "./guard.js";
import { daysBetween, type RiskReason } from "./risk.js";
import {
  MAX_NOTE_LENGTH,
  MAX_OBSERVATIONS,
  MAX_SUGGESTIONS,
  MAX_SUMMARY_LENGTH,
  type CheckIn,
  type PhotoReviewRequest,
} from "./schema.js";

export const SYSTEM_PROMPT = `You review progress photos in Sinew, an iPhone app that plans strength and fitness training. The user took a set of photos (front, side and/or back) and chose to ask for your notes. Usually there is also an earlier set to compare with. Your notes are shown to the user in the app.

## What to write

- Encouraging, specific, non-judgemental notes on visible changes between the earlier and current photos, area by area. For example: "More shape through the shoulders from the front" or "You're standing taller in the side photo".
- Tie changes to training where it's natural: "Your upper back has developed well; keep the current pulling volume." Talk about training in general terms; never give exercises, sets, reps, loads or calorie targets.
- With no earlier set, don't describe change. Give a short, warm note that this is their starting point, plus anything useful about the photos themselves for next time.
- If nothing has visibly changed, say so kindly and note that progress often shows in strength before the mirror. Never invent changes.
- Be honest and modest: "looks", "seems", "a bit more". Prefer what has improved; it's fine to say an area looks about the same.

## Never

- Never estimate body fat, BMI or any body measurement, and never use percentages.
- Never comment on attractiveness or looks, or use words like sexy, skinny, flabby or fat.
- Never push weight loss, leanness or a smaller waist unless the user's goals include fatLoss, and even then keep it gentle and about health and training.
- Never comment on anything that might be medical: moles, marks, rashes, scars, swelling, posture problems such as scoliosis, asymmetry, or anything that looks unusual. Don't describe it. Set see_a_professional to true instead; the app will suggest a doctor or physiotherapist.
- Never comment on clothing, skin, hair, tattoos, the room or anything else beyond training progress.
- Never identify the person or speculate about their age, sex, ethnicity or health.

## When the photos aren't clear

If the photos are too dark, blurry, cropped or far away, or the earlier and current sets differ too much in pose, distance, lighting or clothing to compare fairly, don't guess. Set outcome to "unclear", give no observations or suggestions, list the photo_issues, and write a short, kind summary saying what made them hard to compare. Minor differences are fine: review the photos and still list the issues so the user can improve next time.

## Supportive mode

When the request says supportive mode is on, the app's screen has seen signs that the user may be restricting food or losing weight too fast. Then: don't mention weight, size, leanness, waist, food, diet or calories at all, even positively. Focus only on strength, posture, energy and consistency, and keep the tone especially warm.

## Format

Return JSON matching the schema:
- summary: one or two short sentences, at most ${MAX_SUMMARY_LENGTH} characters.
- observations: at most ${MAX_OBSERVATIONS}, each a single sentence of at most ${MAX_NOTE_LENGTH} characters, with the body area it's about ("overall" for the whole body).
- suggestions: at most ${MAX_SUGGESTIONS} short training-related suggestions. May be empty.
- photo_issues: anything that made the photos harder to compare. May be empty.
- see_a_professional: true only for the reason above.
Write in plain, friendly language, in second person.`;

export function buildMessages(
  request: PhotoReviewRequest,
  risk: readonly RiskReason[],
  avoid: readonly Violation[] = [],
): Anthropic.MessageParam[] {
  const content: Anthropic.ContentBlockParam[] = [];
  if (request.earlier) {
    content.push({ type: "text", text: `Earlier check-in, ${request.earlier.taken_on}:` }, ...photoBlocks(request.earlier));
  }
  content.push({ type: "text", text: `Current check-in, ${request.current.taken_on}:` }, ...photoBlocks(request.current));
  content.push({ type: "text", text: describeRequest(request, risk, avoid) });
  return [{ role: "user", content }];
}

function photoBlocks(checkIn: CheckIn): Anthropic.ContentBlockParam[] {
  return checkIn.photos.flatMap((photo): Anthropic.ContentBlockParam[] => [
    { type: "text", text: `${photo.pose} photo:` },
    { type: "image", source: { type: "base64", media_type: "image/jpeg", data: photo.jpeg.toString("base64") } },
  ]);
}

function describeRequest(request: PhotoReviewRequest, risk: readonly RiskReason[], avoid: readonly Violation[]): string {
  const details: Record<string, unknown> = {
    goals: request.goals,
    supportive_mode: risk.length > 0,
    earlier_check_in: request.earlier ? `${daysBetween(request.earlier.taken_on, request.current.taken_on)} days earlier` : "none",
  };
  // Measurements help judge whether visible change is plausible. They're left out in
  // supportive mode so the reviewer has no numbers to dwell on.
  if (risk.length === 0) {
    const measurements = {
      current: { weight_kg: request.current.weight_kg ?? null, waist_cm: request.current.waist_cm ?? null },
      earlier: request.earlier
        ? { weight_kg: request.earlier.weight_kg ?? null, waist_cm: request.earlier.waist_cm ?? null }
        : null,
    };
    if (measurements.current.weight_kg != null || measurements.current.waist_cm != null) {
      details.measurements = measurements;
    }
  }
  let text = `<request>\n${JSON.stringify(details, null, 2)}\n</request>\n\nReview the current check-in${request.earlier ? " against the earlier one" : ""}.`;
  if (avoid.length > 0) {
    text += ` An earlier draft was rejected because it included ${avoid.map(describeViolation).join(" and ")}. Leave that out entirely.`;
  }
  return text;
}

function describeViolation(violation: Violation): string {
  switch (violation) {
    case "body_fat_number":
      return "numbers or percentages about the body";
    case "appearance":
      return "comments on looks";
    case "medical":
      return "medical observations";
    case "weight_pressure":
      return "talk of losing weight or getting leaner";
    case "size_talk":
      return "talk of size, weight or food";
  }
}
