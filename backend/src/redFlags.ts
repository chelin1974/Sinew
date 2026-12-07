// The deterministic red-flag gate (docs/SPEC.md section 5). It runs on every user
// message before any model call, using the same rules file as the iOS app.

import { readSharedJSON } from "./shared.js";

export type Urgency = "emergency" | "urgent";

export interface RedFlag {
  id: string;
  title: string;
  urgency: Urgency;
  advice: string;
}

interface RedFlagRule extends RedFlag {
  patterns: string[];
}

export class RedFlagGate {
  private readonly rules: { flag: RedFlag; expressions: RegExp[] }[];

  constructor(rules: RedFlagRule[]) {
    this.rules = rules.map(({ patterns, ...flag }) => ({
      flag,
      expressions: patterns.map((pattern) => {
        try {
          return new RegExp(pattern, "i");
        } catch {
          throw new Error(`Invalid red-flag pattern in ${flag.id}: ${pattern}`);
        }
      }),
    }));
  }

  /** The rules in SinewKit's `red-flags.json`. */
  static load(directory?: string): RedFlagGate {
    const file = readSharedJSON("red-flags.json", directory) as { flags?: unknown };
    if (!Array.isArray(file.flags) || file.flags.length === 0 || !file.flags.every(isRule)) {
      throw new Error("red-flags.json is malformed");
    }
    return new RedFlagGate(file.flags);
  }

  get flags(): RedFlag[] {
    return this.rules.map((rule) => rule.flag);
  }

  /** Every flag `text` raises, in file order. Empty means it's safe to continue. */
  check(text: string): RedFlag[] {
    const normalised = normalise(text);
    return this.rules
      .filter((rule) => rule.expressions.some((expression) => expression.test(normalised)))
      .map((rule) => rule.flag);
  }
}

/** Lower-cases and turns curly apostrophes into straight ones, as SinewKit does. */
export function normalise(text: string): string {
  return text.toLowerCase().replace(/[‘’]/g, "'");
}

function isRule(value: unknown): value is RedFlagRule {
  if (typeof value !== "object" || value === null) return false;
  const rule = value as Record<string, unknown>;
  return (
    typeof rule.id === "string" &&
    typeof rule.title === "string" &&
    typeof rule.advice === "string" &&
    (rule.urgency === "emergency" || rule.urgency === "urgent") &&
    Array.isArray(rule.patterns) &&
    rule.patterns.length > 0 &&
    rule.patterns.every((pattern) => typeof pattern === "string")
  );
}
