// Runtime schemas for the coach API (contract/README.md). Requests come from the app;
// actions come from the model's tool calls and are checked again here before they reach
// the app, even though the tools use strict schemas.

import { z } from "zod";
import {
  BODY_REGIONS,
  BODY_SIDES,
  CLEARANCES,
  CONDITION_KINDS,
  CONDITION_STATUSES,
  GOALS,
  MOVEMENT_PATTERNS,
} from "../shared.js";

export const MAX_TURNS = 20;
export const MAX_MESSAGE_LENGTH = 2000;
export const MAX_PROPOSALS = 5;
/** Notes the coach keeps about the user. Matches `CoachNote` in SinewKit. */
export const MAX_NOTES = 30;
export const MAX_NOTE_LENGTH = 200;
/** Changes to its notes the coach can make in one reply. */
export const MAX_MEMORY_CHANGES = 5;
export const SESSION_MINUTES = { min: 10, max: 240 } as const;

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** A UUID as the phone sends it. Compared case-insensitively. */
export const uuidString = z.string().regex(UUID_PATTERN, "Expected a UUID");

/** Whether `value` is a real date written as YYYY-MM-DD. */
export function isCalendarDay(value: string): boolean {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return false;
  const [year, month, day] = [Number(match[1]), Number(match[2]), Number(match[3])];
  const date = new Date(Date.UTC(year, month - 1, day));
  return date.getUTCFullYear() === year && date.getUTCMonth() === month - 1 && date.getUTCDate() === day;
}

export const calendarDay = z.string().refine(isCalendarDay, "Expected a date as YYYY-MM-DD");

const goal = z.enum(GOALS);
const region = z.enum(BODY_REGIONS);
const side = z.enum(BODY_SIDES);
const pattern = z.enum(MOVEMENT_PATTERNS);
const conditionKind = z.enum(CONDITION_KINDS);
const conditionStatus = z.enum(CONDITION_STATUSES);
const clearance = z.enum(CLEARANCES);
const intensity = z.enum(["as_planned", "lighter", "rest"]);
const equipmentStatus = z.enum(["available", "temporarily_unavailable", "absent"]);
const equipmentID = z.string().min(1).max(64);

// MARK: Actions (tool inputs)

export function actionSchemas(equipmentIDs: readonly string[]) {
  const equipment = z.enum(equipmentIDs as [string, ...string[]]);
  return {
    add_condition: z.object({
      kind: conditionKind,
      region: region.nullable(),
      side,
      description: z.string().trim().min(1).max(300),
      severity: z.number().int().min(0).max(10),
      aggravating_movements: z.array(pattern).max(MOVEMENT_PATTERNS.length),
      onset: calendarDay.nullable(),
      status: conditionStatus,
      clearance,
    }),
    update_condition: z.object({
      condition_id: uuidString,
      severity: z.number().int().min(0).max(10).nullable(),
      status: conditionStatus.nullable(),
      clearance: clearance.nullable(),
      aggravating_movements: z.array(pattern).max(MOVEMENT_PATTERNS.length).nullable(),
    }),
    set_equipment_status: z.object({
      gym_id: uuidString,
      equipment_id: equipment,
      status: equipmentStatus,
      until: calendarDay.nullable(),
    }),
    adjust_session: z.object({
      day: calendarDay,
      max_minutes: z.number().int().min(SESSION_MINUTES.min).max(SESSION_MINUTES.max).nullable(),
      intensity,
      avoid_regions: z.array(region).max(BODY_REGIONS.length),
      reason: z.string().trim().min(1).max(200),
    }),
    update_goal: z.object({
      goals: z.array(goal).min(1).max(GOALS.length),
      target_event: z.string().trim().max(200).nullable(),
      target_date: calendarDay.nullable(),
    }),
  };
}

export type ActionSchemas = ReturnType<typeof actionSchemas>;
export type ActionType = keyof ActionSchemas;
export const ACTION_TYPES = [
  "add_condition",
  "update_condition",
  "set_equipment_status",
  "adjust_session",
  "update_goal",
] as const satisfies readonly ActionType[];

export type CoachAction = {
  [K in ActionType]: { type: K } & z.output<ActionSchemas[K]>;
}[ActionType];

export interface CoachProposal {
  id: string;
  action: CoachAction;
}

// MARK: Reply (tool input)

/** The tool the coach sends its message with when it also calls other tools. */
export const REPLY_TOOL = "reply_to_user";
export const replySchema = z.object({ text: z.string().trim().max(4000) });

// MARK: Memory (tool inputs)

// Changes to the coach's notes aren't proposals: the app applies them straight away.
export const memorySchemas = {
  save_note: z.object({ text: z.string().trim().min(1).max(MAX_NOTE_LENGTH) }),
  forget_note: z.object({ note_id: uuidString }),
};

export type MemoryToolName = keyof typeof memorySchemas;
export const MEMORY_TOOLS = ["save_note", "forget_note"] as const satisfies readonly MemoryToolName[];

export type MemoryChange = {
  [K in MemoryToolName]: { type: K } & z.output<(typeof memorySchemas)[K]>;
}[MemoryToolName];

// MARK: Request

const proposalOutcome = z.object({
  summary: z.string().max(300),
  decision: z.enum(["confirmed", "declined", "pending", "failed"]),
});

const turn = z.object({
  role: z.enum(["user", "coach"]),
  text: z.string().max(8000),
  proposals: z.array(proposalOutcome).max(MAX_PROPOSALS * 2).default([]),
});

// Optional fields may be missing (the app leaves out nil values) or null.
const contextCondition = z.object({
  id: uuidString,
  kind: conditionKind,
  region: region.nullish(),
  side,
  description: z.string().max(500),
  severity: z.number().int().min(0).max(10),
  status: conditionStatus,
  clearance,
  aggravating_movements: z.array(pattern).max(MOVEMENT_PATTERNS.length),
});

const contextGym = z.object({
  id: uuidString,
  name: z.string().max(100),
  is_current: z.boolean(),
  equipment: z.array(equipmentID).max(200),
  unavailable: z.array(equipmentID).max(200),
});

// The app caps notes at MAX_NOTE_LENGTH; allow a little slack for older or edited notes.
const contextNote = z.object({
  id: uuidString,
  text: z.string().max(MAX_NOTE_LENGTH * 2),
});

const sessionAdjustment = z.object({
  day: calendarDay,
  max_minutes: z.number().int().nullish(),
  intensity,
  avoid_regions: z.array(region).max(BODY_REGIONS.length),
  reason: z.string().max(300),
});

export const coachContext = z.object({
  today: calendarDay,
  goals: z.array(goal).max(GOALS.length),
  target_event: z.string().max(200).nullish(),
  target_date: calendarDay.nullish(),
  conditions: z.array(contextCondition).max(30),
  gyms: z.array(contextGym).max(20),
  session_adjustment: sessionAdjustment.nullish(),
  // Older apps don't send notes.
  notes: z.array(contextNote).max(MAX_NOTES).default([]),
});

export const coachRequest = z
  .object({
    messages: z.array(turn).min(1).max(MAX_TURNS),
    context: coachContext,
  })
  .superRefine((request, ctx) => {
    const last = request.messages.at(-1);
    if (last?.role !== "user") {
      ctx.addIssue({ code: "custom", path: ["messages"], message: "The last message must be from the user" });
    } else if (last.text.trim().length === 0) {
      ctx.addIssue({ code: "custom", path: ["messages"], message: "The message is empty" });
    } else if (last.text.length > MAX_MESSAGE_LENGTH) {
      ctx.addIssue({
        code: "custom",
        path: ["messages"],
        message: `Messages can be up to ${MAX_MESSAGE_LENGTH} characters`,
      });
    }
  });

export type CoachRequest = z.output<typeof coachRequest>;
export type CoachContext = z.output<typeof coachContext>;
export type CoachTurn = CoachRequest["messages"][number];

// MARK: Response

export type CoachResponse =
  | { status: "ok"; reply: string; proposals: CoachProposal[]; memory: MemoryChange[] }
  | { status: "red_flag"; flags: { id: string; title: string; urgency: "emergency" | "urgent"; advice: string }[] };
