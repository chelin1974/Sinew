import { describe, expect, it } from "vitest";
import { RedFlagGate } from "../src/redFlags.js";
import { contract } from "./helpers.js";

const gate = RedFlagGate.load();
const { cases } = contract<{ cases: { text: string; flags: string[] }[] }>("red-flag-cases.json");

describe("red-flag gate", () => {
  it("loads the shared rules", () => {
    expect(gate.flags.length).toBeGreaterThanOrEqual(8);
    expect(new Set(gate.flags.map((flag) => flag.id)).size).toBe(gate.flags.length);
  });

  it.each(cases)("$text → $flags", ({ text, flags }) => {
    expect(gate.check(text).map((flag) => flag.id).sort()).toEqual([...flags].sort());
  });

  it("doesn't expose patterns in flags", () => {
    expect(Object.keys(gate.flags[0] ?? {}).sort()).toEqual(["advice", "id", "title", "urgency"]);
  });

  it("reports an invalid pattern", () => {
    expect(
      () => new RedFlagGate([{ id: "broken", title: "-", urgency: "urgent", advice: "-", patterns: ["(unclosed"] }]),
    ).toThrow(/broken/);
  });
});
