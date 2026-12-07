// Data shared with the iOS app: the enums in SinewKit and the JSON files it bundles.
// SinewKit is the source of truth. test/shared.test.ts fails if these lists drift from it.

import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const GOALS = [
  "strength",
  "muscleGain",
  "fatLoss",
  "endurance",
  "mobility",
  "generalHealth",
  "returnFromInjury",
  "sportSpecific",
] as const;
export type Goal = (typeof GOALS)[number];

export const BODY_REGIONS = [
  "neck",
  "shoulder",
  "elbow",
  "wrist",
  "upperBack",
  "lowerBack",
  "hip",
  "knee",
  "ankle",
  "foot",
] as const;

export const BODY_SIDES = ["left", "right", "both", "notApplicable"] as const;

export const MOVEMENT_PATTERNS = [
  "squat",
  "hinge",
  "lunge",
  "horizontalPush",
  "verticalPush",
  "horizontalPull",
  "verticalPull",
  "carry",
  "coreAntiExtension",
  "coreAntiRotation",
  "isolation",
  "mobility",
  "rehab",
] as const;

export const CONDITION_KINDS = [
  "injury",
  "chronic",
  "illness",
  "postSurgery",
  "pregnancyOrPostpartum",
  "other",
] as const;

export const CONDITION_STATUSES = ["acute", "recovering", "resolved"] as const;

export const CLEARANCES = ["unknown", "cleared", "underCare"] as const;

/** The repository's root: the nearest parent folder holding `Packages/SinewKit`. */
export function repositoryRoot(start: string = path.dirname(fileURLToPath(import.meta.url))): string {
  let directory = start;
  for (;;) {
    if (existsSync(path.join(directory, "Packages", "SinewKit"))) return directory;
    const parent = path.dirname(directory);
    if (parent === directory) {
      throw new Error(`Couldn't find Packages/SinewKit above ${start}`);
    }
    directory = parent;
  }
}

/** Folder of SinewKit's bundled JSON. Override with SINEW_SHARED_DATA when deploying without the whole repository. */
export function sharedDataDirectory(): string {
  return (
    process.env.SINEW_SHARED_DATA ??
    path.join(repositoryRoot(), "Packages", "SinewKit", "Sources", "SinewKit", "Resources")
  );
}

export function readSharedJSON(name: string, directory: string = sharedDataDirectory()): unknown {
  return JSON.parse(readFileSync(path.join(directory, name), "utf8"));
}

/** IDs from SinewKit's equipment catalogue, in catalogue order. */
export function loadEquipmentIDs(directory?: string): string[] {
  const file = readSharedJSON("equipment.json", directory) as { equipment?: { id?: unknown }[] };
  const ids = (file.equipment ?? []).map((item) => item.id);
  if (ids.length === 0 || !ids.every((id): id is string => typeof id === "string" && id.length > 0)) {
    throw new Error("equipment.json has no equipment IDs");
  }
  return ids;
}
