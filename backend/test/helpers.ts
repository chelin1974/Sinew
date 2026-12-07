import type Anthropic from "@anthropic-ai/sdk";
import { readFileSync } from "node:fs";
import path from "node:path";
import type { MessageCreator } from "../src/coach/coach.js";
import { repositoryRoot } from "../src/shared.js";

export const root = repositoryRoot();

export function contract<T = unknown>(name: string): T {
  return JSON.parse(readFileSync(path.join(root, "contract", name), "utf8")) as T;
}

export function swiftSource(relative: string): string {
  return readFileSync(path.join(root, "Packages", "SinewKit", "Sources", "SinewKit", relative), "utf8");
}

/** The raw case names of a Swift enum declared in `source`. */
export function swiftEnumCases(source: string, name: string): string[] {
  const start = source.search(new RegExp(`\\benum ${name}\\b`));
  if (start === -1) throw new Error(`enum ${name} not found`);
  const rest = source.slice(start);
  const bodyStart = rest.indexOf("{") + 1;
  const ends = [rest.indexOf("}", bodyStart), rest.indexOf("public var", bodyStart)].filter((i) => i !== -1);
  const body = rest.slice(bodyStart, Math.min(...ends));
  return [...body.matchAll(/^\s*case\s+([^\n]+)$/gm)].flatMap((match) =>
    (match[1] ?? "").split(",").map((part) => {
      const [caseName, raw] = part.split("=").map((s) => s.trim());
      return raw ? JSON.parse(raw) : caseName;
    }),
  );
}

/** A fake Messages API that returns `responses` in order and records each request. */
export class FakeMessages implements MessageCreator {
  readonly requests: Anthropic.MessageCreateParamsNonStreaming[] = [];
  private readonly queue: (Anthropic.Message | Error)[];

  constructor(...responses: (Anthropic.Message | Error)[]) {
    this.queue = responses;
  }

  async create(params: Anthropic.MessageCreateParamsNonStreaming): Promise<Anthropic.Message> {
    this.requests.push(params);
    const next = this.queue.shift();
    if (!next) throw new Error("No fake response left");
    if (next instanceof Error) throw next;
    return next;
  }
}

type Block = { type: "text"; text: string } | { type: "tool_use"; id: string; name: string; input: unknown };

export function message(content: Block[], stop_reason: Anthropic.Message["stop_reason"] = "end_turn"): Anthropic.Message {
  return {
    id: "msg_test",
    type: "message",
    role: "assistant",
    model: "claude-opus-5-5",
    content: content.map((block) =>
      block.type === "text" ? { type: "text", text: block.text, citations: null } : { ...block, caller: { type: "direct" } },
    ),
    stop_reason,
    stop_sequence: null,
    usage: {
      input_tokens: 100,
      output_tokens: 20,
      cache_creation_input_tokens: 0,
      cache_read_input_tokens: 0,
    },
  } as unknown as Anthropic.Message;
}
