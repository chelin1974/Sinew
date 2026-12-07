// The eating-risk screen. Same rules as SinewKit's EatingRiskScreen.swift; both are tested
// against contract/eating-risk-cases.json. See docs/SPEC.md section 3.7.

import type { Goal } from "../shared.js";

export const RISK_REASONS = ["veryLowWeight", "lowWeightWithFatLossGoal", "rapidWeightLoss"] as const;
export type RiskReason = (typeof RISK_REASONS)[number];

export const VERY_LOW_BMI = 17.5;
export const LOW_BMI = 18.5;
/** Fraction of body weight a week. */
export const RAPID_LOSS_PER_WEEK = 0.015;
/** Shorter gaps are mostly water and noise. */
export const MINIMUM_DAYS_FOR_RATE = 14;
export const HEIGHT_RANGE = { min: 100, max: 250 } as const;
export const WEIGHT_RANGE = { min: 25, max: 350 } as const;

export interface WeighIn {
  /** YYYY-MM-DD */
  day: string;
  weight_kg: number;
}

export function assessEatingRisk(
  goals: readonly Goal[],
  heightCm: number | null | undefined,
  latest: WeighIn | null | undefined,
  earlier: WeighIn | null | undefined,
): RiskReason[] {
  const reasons: RiskReason[] = [];
  if (
    latest &&
    heightCm != null &&
    heightCm >= HEIGHT_RANGE.min &&
    heightCm <= HEIGHT_RANGE.max &&
    latest.weight_kg >= WEIGHT_RANGE.min &&
    latest.weight_kg <= WEIGHT_RANGE.max
  ) {
    const metres = heightCm / 100;
    const bmi = latest.weight_kg / (metres * metres);
    if (bmi < VERY_LOW_BMI) {
      reasons.push("veryLowWeight");
    } else if (bmi < LOW_BMI && goals.includes("fatLoss")) {
      reasons.push("lowWeightWithFatLossGoal");
    }
  }
  if (latest && earlier && earlier.weight_kg > 0) {
    const days = daysBetween(earlier.day, latest.day);
    if (days >= MINIMUM_DAYS_FOR_RATE) {
      const lossPerWeek = (earlier.weight_kg - latest.weight_kg) / earlier.weight_kg / (days / 7);
      if (lossPerWeek > RAPID_LOSS_PER_WEEK) reasons.push("rapidWeightLoss");
    }
  }
  return reasons;
}

/** Whole days from `from` to `to`, both YYYY-MM-DD. */
export function daysBetween(from: string, to: string): number {
  return Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000);
}
