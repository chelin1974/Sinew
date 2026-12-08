import { describe, expect, it } from "vitest";
import { ACTION_TYPES, MEMORY_TOOLS } from "../src/coach/schema.js";
import { coachTools, memoryTools, replyTool } from "../src/coach/tools.js";
import { loadEquipmentIDs } from "../src/shared.js";

const equipmentIDs = loadEquipmentIDs();
const tools = coachTools(equipmentIDs);
const noteTools = memoryTools();

// Keywords strict tool schemas don't support (the SDK would strip them, so they'd be unchecked).
const UNSUPPORTED = ["minimum", "maximum", "minLength", "maxLength", "minItems", "maxItems", "pattern", "multipleOf"];

function walk(schema: unknown, visit: (node: Record<string, unknown>, path: string) => void, path = "$"): void {
  if (Array.isArray(schema)) {
    schema.forEach((item, index) => walk(item, visit, `${path}[${index}]`));
    return;
  }
  if (typeof schema !== "object" || schema === null) return;
  const node = schema as Record<string, unknown>;
  visit(node, path);
  for (const [key, value] of Object.entries(node)) walk(value, visit, `${path}.${key}`);
}

describe("coach tools", () => {
  it("has one strict tool per action type, in a fixed order", () => {
    expect(tools.map((tool) => tool.name)).toEqual([...ACTION_TYPES]);
    expect(tools.every((tool) => tool.strict === true && (tool.description ?? "").length > 50)).toBe(true);
  });

  it("is identical every time, so the prompt cache holds", () => {
    expect(JSON.stringify(coachTools(equipmentIDs))).toEqual(JSON.stringify(tools));
  });

  it("has strict note tools that say they're saved without asking", () => {
    expect(noteTools.map((tool) => tool.name)).toEqual([...MEMORY_TOOLS]);
    expect(noteTools.every((tool) => tool.strict === true && tool.description?.includes("without asking"))).toBe(true);
  });

  it.each([...tools, ...noteTools, replyTool()].map((tool) => [tool.name, tool] as const))("%s follows the strict schema rules", (_, tool) => {
    walk(tool.input_schema, (node, path) => {
      if (node.type === "object") {
        expect(node.additionalProperties, path).toBe(false);
        expect([...((node.required as string[]) ?? [])].sort(), path).toEqual(
          Object.keys((node.properties as object) ?? {}).sort(),
        );
      }
      for (const keyword of UNSUPPORTED) {
        // `properties` maps names to schemas, so a property may be called anything.
        if (!path.endsWith(".properties")) expect(node, `${path} uses ${keyword}`).not.toHaveProperty(keyword);
      }
    });
  });

  it("offers every catalogue item for equipment", () => {
    const tool = tools.find((t) => t.name === "set_equipment_status");
    const properties = tool?.input_schema.properties as Record<string, { enum?: string[] }>;
    expect(properties.equipment_id?.enum).toEqual(equipmentIDs);
  });
});
