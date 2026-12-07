// Schemas for the photo review API (contract/README.md): the app's request, the model's
// structured output, and the response. SinewKit's PhotoReview.swift is the other side.

import { z } from "zod";
import { calendarDay } from "../coach/schema.js";
import { GOALS } from "../shared.js";
import { HEIGHT_RANGE, WEIGHT_RANGE } from "./risk.js";

export const POSES = ["front", "side", "back"] as const;
export const AREAS = ["shoulders", "chest", "arms", "back", "core", "hips", "legs", "posture", "overall"] as const;
export const PHOTO_ISSUES = [
  "lighting",
  "blurry",
  "distance",
  "poseMismatch",
  "clothingDifferent",
  "bodyNotVisible",
] as const;

/** The largest JPEG accepted, decoded. Matches PhotoReviewRequest.maxPhotoBytes. */
export const MAX_PHOTO_BYTES = 1_500_000;
/** Three photos in each of two check-ins, base64-encoded, plus room for the rest. */
export const MAX_PHOTO_REVIEW_BODY_BYTES = 6 * Math.ceil((MAX_PHOTO_BYTES * 4) / 3) + 64 * 1024;

export const MAX_SUMMARY_LENGTH = 400;
export const MAX_NOTE_LENGTH = 300;
export const MAX_OBSERVATIONS = 6;
export const MAX_SUGGESTIONS = 3;

const BASE64 = /^[A-Za-z0-9+/]+={0,2}$/;

/** A base64 JPEG, decoded to a Buffer. */
const jpeg = z
  .string()
  .max(Math.ceil((MAX_PHOTO_BYTES * 4) / 3) + 4, "Photo too large")
  .regex(BASE64, "Expected base64")
  .transform((value, context) => {
    const bytes = Buffer.from(value, "base64");
    if (bytes.length > MAX_PHOTO_BYTES) {
      context.addIssue({ code: "custom", message: "Photo too large" });
      return z.NEVER;
    }
    // Every JPEG starts with FF D8 FF.
    if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) {
      context.addIssue({ code: "custom", message: "Expected a JPEG" });
      return z.NEVER;
    }
    return bytes;
  });

const photo = z.object({ pose: z.enum(POSES), jpeg });

const checkIn = z.object({
  taken_on: calendarDay,
  photos: z
    .array(photo)
    .min(1)
    .max(POSES.length)
    .refine((photos) => new Set(photos.map((p) => p.pose)).size === photos.length, "Each pose at most once"),
  weight_kg: z.number().min(WEIGHT_RANGE.min).max(WEIGHT_RANGE.max).nullish(),
  waist_cm: z.number().min(40).max(250).nullish(),
});

export const photoReviewRequest = z
  .object({
    current: checkIn,
    earlier: checkIn.nullish(),
    goals: z
      .array(z.enum(GOALS))
      .max(GOALS.length)
      .refine((goals) => new Set(goals).size === goals.length, "Duplicate goals"),
    height_cm: z.number().min(HEIGHT_RANGE.min).max(HEIGHT_RANGE.max).nullish(),
  })
  .refine((request) => !request.earlier || request.earlier.taken_on < request.current.taken_on, {
    message: "The earlier check-in must be before the current one",
    path: ["earlier", "taken_on"],
  });

export type PhotoReviewRequest = z.infer<typeof photoReviewRequest>;
export type CheckIn = PhotoReviewRequest["current"];

// MARK: The model's output

/** JSON schema for structured output. Lengths and counts are enforced afterwards. */
export const reviewOutputJSONSchema = {
  type: "object",
  additionalProperties: false,
  required: ["outcome", "summary", "observations", "suggestions", "photo_issues", "see_a_professional"],
  properties: {
    outcome: { type: "string", enum: ["reviewed", "unclear"] },
    summary: { type: "string" },
    observations: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["area", "note"],
        properties: {
          area: { type: "string", enum: [...AREAS] },
          note: { type: "string" },
        },
      },
    },
    suggestions: { type: "array", items: { type: "string" } },
    photo_issues: { type: "array", items: { type: "string", enum: [...PHOTO_ISSUES] } },
    see_a_professional: { type: "boolean" },
  },
} as const;

export const reviewOutput = z.object({
  outcome: z.enum(["reviewed", "unclear"]),
  summary: z.string(),
  observations: z.array(z.object({ area: z.enum(AREAS), note: z.string() })),
  suggestions: z.array(z.string()),
  photo_issues: z.array(z.enum(PHOTO_ISSUES)),
  see_a_professional: z.boolean(),
});

export type ReviewOutput = z.infer<typeof reviewOutput>;

/** The response body: the model's output after checks, plus the eating-risk flag. */
export interface PhotoReview extends ReviewOutput {
  supportive: boolean;
}
