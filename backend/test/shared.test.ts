import { describe, expect, it } from "vitest";
import {
  BODY_REGIONS,
  BODY_SIDES,
  CLEARANCES,
  CONDITION_KINDS,
  CONDITION_STATUSES,
  GOALS,
  loadEquipmentIDs,
  MOVEMENT_PATTERNS,
} from "../src/shared.js";
import { swiftEnumCases, swiftSource } from "./helpers.js";

describe("lists shared with SinewKit", () => {
  const taxonomy = swiftSource("Taxonomy.swift");
  const goals = swiftSource("Goal.swift");
  const health = swiftSource("HealthCondition.swift");

  it.each([
    ["Goal", goals, GOALS],
    ["BodyRegion", taxonomy, BODY_REGIONS],
    ["BodySide", taxonomy, BODY_SIDES],
    ["MovementPattern", taxonomy, MOVEMENT_PATTERNS],
    ["Kind", health, CONDITION_KINDS],
    ["Status", health, CONDITION_STATUSES],
    ["Clearance", health, CLEARANCES],
  ] as const)("%s matches the Swift enum", (name, source, values) => {
    expect(swiftEnumCases(source, name)).toEqual([...values]);
  });

  it("action types match CoachAction.Kind", () => {
    const cases = swiftEnumCases(swiftSource("Coach/CoachAction.swift"), "Kind");
    expect(cases).toEqual(["add_condition", "update_condition", "set_equipment_status", "adjust_session", "update_goal"]);
  });

  it("loads the equipment catalogue", () => {
    const ids = loadEquipmentIDs();
    expect(ids.length).toBeGreaterThan(20);
    expect(new Set(ids).size).toBe(ids.length);
    expect(ids).toContain("cable-stack");
  });
});
