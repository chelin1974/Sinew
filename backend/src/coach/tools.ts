// The coach's typed actions as Claude tools (docs/SPEC.md section 6.3). Every tool is
// `strict`, so inputs always match these schemas. Strict schemas can't express ranges or
// lengths, so `validate.ts` checks those afterwards.
//
// Tool definitions come before the system prompt in the cached prefix, so keep them
// identical between requests: no per-user values, and a fixed order.

import type Anthropic from "@anthropic-ai/sdk";
import {
  BODY_REGIONS,
  BODY_SIDES,
  CLEARANCES,
  CONDITION_KINDS,
  CONDITION_STATUSES,
  GOALS,
  MOVEMENT_PATTERNS,
} from "../shared.js";
import type { ActionType } from "./schema.js";

type Schema = Record<string, unknown>;

const enumOf = (values: readonly string[], description?: string): Schema => ({
  type: "string",
  enum: [...values],
  ...(description ? { description } : {}),
});

const nullable = (schema: Schema, description?: string): Schema => ({
  anyOf: [schema, { type: "null" }],
  ...(description ? { description } : {}),
});

const date = (description: string): Schema => ({ type: "string", format: "date", description });

const object = (properties: Record<string, Schema>): Anthropic.Tool.InputSchema => ({
  type: "object",
  properties,
  required: Object.keys(properties),
  additionalProperties: false,
});

const confirmationNote =
  "The user sees this as a proposal and confirms or declines it; nothing is saved until they confirm. " +
  "Say in your reply what you're proposing and why.";

export function coachTools(equipmentIDs: readonly string[]): Anthropic.Tool[] {
  const tools: Record<ActionType, Omit<Anthropic.Tool, "name">> = {
    add_condition: {
      description:
        "Propose recording a new injury, illness or other health condition the user has described. " +
        "Use it only for something that isn't already in the user's conditions; use update_condition for those. " +
        "Before proposing, make sure you know roughly where it is and how bad it is (pain 0-10); if not, ask first. " +
        confirmationNote,
      input_schema: object({
        kind: enumOf(CONDITION_KINDS, "What sort of condition it is."),
        region: nullable(enumOf(BODY_REGIONS), "The body region affected, or null for something whole-body such as an illness."),
        side: enumOf(BODY_SIDES, "Which side. Use notApplicable for the neck, back or a whole-body condition."),
        description: {
          type: "string",
          description: "The user's own description, lightly tidied, in one sentence of at most 200 characters.",
        },
        severity: { type: "integer", description: "Pain from 0 to 10, as the user reported it." },
        aggravating_movements: {
          type: "array",
          items: enumOf(MOVEMENT_PATTERNS),
          description: "Movement patterns the user says make it worse. Empty if they haven't said.",
        },
        onset: nullable(date("When it started, if the user said. Never in the future.")),
        status: enumOf(CONDITION_STATUSES, "acute for new or flaring problems, recovering if it's improving."),
        clearance: enumOf(CLEARANCES, "Whether a professional has cleared them to train. unknown unless they said."),
      }),
    },
    update_condition: {
      description:
        "Propose changing one of the user's existing conditions, for example a new pain level, " +
        "marking it as recovering or resolved, or recording a professional's clearance. " +
        "Set fields that don't change to null, and change at least one. " +
        confirmationNote,
      input_schema: object({
        condition_id: { type: "string", description: "The id of a condition from the user's state." },
        severity: nullable({ type: "integer" }, "New pain level from 0 to 10, or null."),
        status: nullable(enumOf(CONDITION_STATUSES), "New status, or null."),
        clearance: nullable(enumOf(CLEARANCES), "New clearance, or null."),
        aggravating_movements: nullable(
          { type: "array", items: enumOf(MOVEMENT_PATTERNS) },
          "The full new list of movement patterns that make it worse, or null to keep the current list.",
        ),
      }),
    },
    set_equipment_status: {
      description:
        "Propose changing whether a piece of equipment can be used at one of the user's gyms: " +
        "broken or busy (temporarily_unavailable), not there at all (absent), or back in use (available). " +
        "Pick the closest catalogue item; if nothing in the catalogue matches, don't call this tool and say so. " +
        confirmationNote,
      input_schema: object({
        gym_id: {
          type: "string",
          description: "The id of a gym from the user's state. Use the current gym unless the user named another.",
        },
        equipment_id: enumOf(equipmentIDs, "The equipment catalogue item."),
        status: enumOf(["available", "temporarily_unavailable", "absent"]),
        until: nullable(
          date("For temporarily_unavailable: the last day it's out of use, if the user said. Otherwise null."),
        ),
      }),
    },
    adjust_session: {
      description:
        "Propose a one-off change to today's session only: less time, lighter, a rest day, " +
        "or keeping a body region out of it. It never carries over to another day; for lasting changes use the other tools. " +
        confirmationNote,
      input_schema: object({
        day: date("Today's date from the user's state. Always today."),
        max_minutes: nullable({ type: "integer" }, "Time available today in minutes, between 10 and 240, or null."),
        intensity: enumOf(["as_planned", "lighter", "rest"]),
        avoid_regions: {
          type: "array",
          items: enumOf(BODY_REGIONS),
          description: "Body regions to keep out of today's session. Empty if none.",
        },
        reason: { type: "string", description: "Why, in a few words, for the Today screen." },
      }),
    },
    update_goal: {
      description:
        "Propose new training goals, most important first, and optionally an event the user is training for. " +
        "Include every goal they want to keep, not only the new one. " +
        confirmationNote,
      input_schema: object({
        goals: { type: "array", items: enumOf(GOALS), description: "One to three goals, most important first." },
        target_event: nullable({ type: "string" }, "The event, for example \"a hike in the Alps\", or null."),
        target_date: nullable(date("The event's date, if the user said. Never in the past.")),
      }),
    },
  };

  return (Object.keys(tools) as ActionType[]).map((name) => ({ name, strict: true, ...tools[name] }));
}
