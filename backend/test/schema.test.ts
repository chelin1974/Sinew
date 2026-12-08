import { describe, expect, it } from "vitest";
import { actionSchemas, coachRequest, isCalendarDay, type CoachContext } from "../src/coach/schema.js";
import { validateToolCall } from "../src/coach/validate.js";
import { loadEquipmentIDs } from "../src/shared.js";
import { contract } from "./helpers.js";

const schemas = actionSchemas(loadEquipmentIDs());
const requestExample = contract<Record<string, unknown>>("coach-request.example.json");
const responseExample = contract<{ proposals: { id: string; action: { type: string } & Record<string, unknown> }[] }>(
  "coach-response.example.json",
);
const context = coachRequest.parse(requestExample).context;

const KNEE = "6F9A1C2E-3B4D-4E5F-8A7B-9C0D1E2F3A4B";
const GYM = "0B1C2D3E-4F50-4617-8293-A4B5C6D7E8F9";

function inputOf(type: string): Record<string, unknown> {
  const proposal = responseExample.proposals.find((p) => p.action.type === type);
  if (!proposal) throw new Error(type);
  const { type: _type, ...input } = proposal.action;
  return input;
}

function validate(type: string, overrides: Record<string, unknown> = {}, ctx: CoachContext = context) {
  return validateToolCall(schemas, type, { ...inputOf(type), ...overrides }, ctx);
}

describe("calendar days", () => {
  it.each(["2026-12-07", "2028-02-29", "2027-01-01"])("accepts %s", (day) => expect(isCalendarDay(day)).toBe(true));
  it.each(["2026-02-30", "2027-02-29", "2026-13-01", "26-01-01", "2026-1-1", "2026-12-07T00:00:00Z", ""])(
    "rejects %s",
    (day) => expect(isCalendarDay(day)).toBe(false),
  );
});

describe("request schema", () => {
  it("accepts the contract example", () => {
    const parsed = coachRequest.parse(requestExample);
    expect(parsed.messages).toHaveLength(3);
    expect(parsed.context.gyms[0]?.unavailable).toEqual(["cable-stack"]);
  });

  it("accepts missing optional fields, as Swift leaves out nil values", () => {
    const minimal = {
      messages: [{ role: "user", text: "Hi", proposals: [] }],
      context: { today: "2026-12-07", goals: [], conditions: [], gyms: [] },
    };
    expect(coachRequest.safeParse(minimal).success).toBe(true);
  });

  it("reads notes, and defaults them to none for older apps", () => {
    expect(coachRequest.parse(requestExample).context.notes.map((n) => n.text)).toContain("Dislikes burpees");
    const parsed = coachRequest.parse({
      messages: [{ role: "user", text: "Hi" }],
      context: { today: "2026-12-07", goals: [], conditions: [], gyms: [] },
    });
    expect(parsed.context.notes).toEqual([]);
  });

  it("rejects too many notes", () => {
    const notes = Array.from({ length: 31 }, (_, i) => ({ id: `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`, text: "x" }));
    const context = { ...(requestExample.context as object), notes };
    expect(coachRequest.safeParse({ ...requestExample, context }).success).toBe(false);
  });

  it("defaults missing proposals to an empty list", () => {
    const parsed = coachRequest.parse({
      messages: [{ role: "user", text: "Hi" }],
      context: { today: "2026-12-07", goals: [], conditions: [], gyms: [] },
    });
    expect(parsed.messages[0]?.proposals).toEqual([]);
  });

  it.each([
    ["the last message is from the coach", { messages: [{ role: "coach", text: "Hi", proposals: [] }] }],
    ["the message is blank", { messages: [{ role: "user", text: "   ", proposals: [] }] }],
    ["the message is too long", { messages: [{ role: "user", text: "x".repeat(2001), proposals: [] }] }],
    ["there are no messages", { messages: [] }],
    ["today isn't a date", { context: { ...(requestExample.context as object), today: "tomorrow" } }],
    ["a goal is unknown", { context: { ...(requestExample.context as object), goals: ["flying"] } }],
  ])("rejects a request where %s", (_, overrides) => {
    expect(coachRequest.safeParse({ ...requestExample, ...overrides }).success).toBe(false);
  });
});

describe("validating tool calls", () => {
  it("accepts every action in the contract example unchanged", () => {
    for (const proposal of responseExample.proposals) {
      const result = validate(proposal.action.type);
      expect(result).toEqual({ ok: true, action: proposal.action });
    }
  });

  it("rejects unknown tools", () => {
    expect(validateToolCall(schemas, "delete_everything", {}, context)).toEqual({ ok: false, reason: "unknown_tool" });
  });

  it("checks ranges the strict schema can't", () => {
    expect(validate("add_condition", { severity: 11 }).ok).toBe(false);
    expect(validate("add_condition", { description: "  " }).ok).toBe(false);
    expect(validate("adjust_session", { max_minutes: 5 }).ok).toBe(false);
    expect(validate("update_goal", { goals: [] }).ok).toBe(false);
  });

  it("rejects an onset in the future", () => {
    expect(validate("add_condition", { onset: "2026-12-08" })).toEqual({ ok: false, reason: "onset_in_future" });
    expect(validate("add_condition", { onset: "2026-12-07" }).ok).toBe(true);
  });

  it("only updates conditions the user has", () => {
    expect(validate("update_condition", { condition_id: "11111111-2222-4333-8444-555555555555" })).toEqual({
      ok: false,
      reason: "unknown_condition",
    });
    expect(validate("update_condition", { severity: null })).toEqual({ ok: false, reason: "nothing_to_update" });
  });

  it("matches ids case-insensitively and returns the app's spelling", () => {
    const result = validate("update_condition", { condition_id: KNEE.toLowerCase() });
    expect(result.ok && result.action.type === "update_condition" && result.action.condition_id).toBe(KNEE);
    const gym = validate("set_equipment_status", { gym_id: GYM.toLowerCase() });
    expect(gym.ok && gym.action.type === "set_equipment_status" && gym.action.gym_id).toBe(GYM);
  });

  it("checks equipment changes", () => {
    expect(validate("set_equipment_status", { gym_id: "11111111-2222-4333-8444-555555555555" })).toEqual({
      ok: false,
      reason: "unknown_gym",
    });
    expect(validate("set_equipment_status", { equipment_id: "hoverboard" }).ok).toBe(false);
    expect(validate("set_equipment_status", { until: "2026-12-06" })).toEqual({ ok: false, reason: "until_in_past" });
    expect(validate("set_equipment_status", { status: "absent" })).toEqual({
      ok: false,
      reason: "until_without_unavailable",
    });
  });

  it("only adjusts today's session", () => {
    expect(validate("adjust_session", { day: "2026-12-08" })).toEqual({ ok: false, reason: "not_today" });
    const result = validate("adjust_session", { avoid_regions: ["knee", "knee"] });
    expect(result.ok && result.action.type === "adjust_session" && result.action.avoid_regions).toEqual(["knee"]);
  });

  it("checks goals", () => {
    expect(validate("update_goal", { goals: ["strength", "strength"] })).toEqual({ ok: false, reason: "duplicate_goals" });
    expect(validate("update_goal", { target_date: "2026-01-01" })).toEqual({ ok: false, reason: "target_in_past" });
    const result = validate("update_goal", { target_event: "" });
    expect(result.ok && result.action.type === "update_goal" && result.action.target_event).toBeNull();
  });
});
