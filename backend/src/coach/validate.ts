// Checks a tool call from the model against the schemas and the user's state, and turns
// it into an action for the app. Anything invalid is dropped rather than sent on.

import {
  ACTION_TYPES,
  type ActionSchemas,
  type ActionType,
  type CoachAction,
  type CoachContext,
} from "./schema.js";

export type ValidationResult = { ok: true; action: CoachAction } | { ok: false; reason: string };

const isActionType = (name: string): name is ActionType => (ACTION_TYPES as readonly string[]).includes(name);

export function validateToolCall(
  schemas: ActionSchemas,
  name: string,
  input: unknown,
  context: CoachContext,
): ValidationResult {
  if (!isActionType(name)) return { ok: false, reason: "unknown_tool" };

  const parsed = schemas[name].safeParse(input);
  if (!parsed.success) {
    const fields = parsed.error.issues.map((issue) => issue.path.join(".") || "(root)");
    return { ok: false, reason: `invalid_input:${[...new Set(fields)].join(",")}` };
  }

  const action = { type: name, ...parsed.data } as CoachAction;
  const today = context.today;

  switch (action.type) {
    case "add_condition":
      if (action.onset !== null && action.onset > today) return { ok: false, reason: "onset_in_future" };
      return { ok: true, action };

    case "update_condition": {
      const condition = context.conditions.find((c) => sameID(c.id, action.condition_id));
      if (!condition) return { ok: false, reason: "unknown_condition" };
      const { severity, status, clearance, aggravating_movements } = action;
      if (severity === null && status === null && clearance === null && aggravating_movements === null) {
        return { ok: false, reason: "nothing_to_update" };
      }
      return { ok: true, action: { ...action, condition_id: condition.id } };
    }

    case "set_equipment_status": {
      const gym = context.gyms.find((g) => sameID(g.id, action.gym_id));
      if (!gym) return { ok: false, reason: "unknown_gym" };
      if (action.until !== null) {
        if (action.status !== "temporarily_unavailable") return { ok: false, reason: "until_without_unavailable" };
        if (action.until < today) return { ok: false, reason: "until_in_past" };
      }
      return { ok: true, action: { ...action, gym_id: gym.id } };
    }

    case "adjust_session":
      if (action.day !== today) return { ok: false, reason: "not_today" };
      return { ok: true, action: { ...action, avoid_regions: [...new Set(action.avoid_regions)] } };

    case "update_goal":
      if (new Set(action.goals).size !== action.goals.length) return { ok: false, reason: "duplicate_goals" };
      if (action.target_date !== null && action.target_date < today) return { ok: false, reason: "target_in_past" };
      return { ok: true, action: { ...action, target_event: action.target_event || null } };
  }
}

function sameID(a: string, b: string): boolean {
  return a.toLowerCase() === b.toLowerCase();
}
