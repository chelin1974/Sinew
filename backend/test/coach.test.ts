import type Anthropic from "@anthropic-ai/sdk";
import { describe, expect, it } from "vitest";
import { Coach, EMPTY_REPLY, MEMORY_ONLY_REPLY, PROPOSALS_ONLY_REPLY, REFUSAL_REPLY } from "../src/coach/coach.js";
import { buildMessages, SYSTEM_PROMPT } from "../src/coach/prompt.js";
import { coachRequest, type CoachRequest } from "../src/coach/schema.js";
import { RedFlagGate } from "../src/redFlags.js";
import { loadEquipmentIDs } from "../src/shared.js";
import { contract, FakeMessages, message } from "./helpers.js";

const gate = RedFlagGate.load();
const equipmentIDs = loadEquipmentIDs();
const example = coachRequest.parse(contract("coach-request.example.json"));

function coachWith(fake: FakeMessages, warnings: unknown[] = []) {
  return new Coach({
    messages: fake,
    gate,
    equipmentIDs,
    logger: { info() {}, warn: (event, fields) => warnings.push({ event, ...fields }) },
  });
}

function withLatest(text: string): CoachRequest {
  return { ...example, messages: [...example.messages.slice(0, -1), { role: "user", text, proposals: [] }] };
}

const shoulder = {
  kind: "injury",
  region: "shoulder",
  side: "left",
  description: "Hurts when pressing overhead",
  severity: 4,
  aggravating_movements: ["verticalPush"],
  onset: null,
  status: "acute",
  clearance: "unknown",
};

describe("coach turn", () => {
  it("returns the reply and validated proposals", async () => {
    const fake = new FakeMessages(
      message(
        [
          { type: "text", text: "Sorry about the shoulder. I'll add it to your profile." },
          { type: "tool_use", id: "toolu_a", name: "add_condition", input: shoulder },
        ],
        "tool_use",
      ),
    );
    const response = await coachWith(fake).respond(example);
    expect(response).toEqual({
      status: "ok",
      reply: "Sorry about the shoulder. I'll add it to your profile.",
      proposals: [{ id: "toolu_a", action: { type: "add_condition", ...shoulder } }],
      memory: [],
    });
  });

  it("stops at the red-flag gate without calling Claude", async () => {
    const fake = new FakeMessages();
    const response = await coachWith(fake).respond(withLatest("I've had chest pain since this morning"));
    expect(response.status).toBe("red_flag");
    expect(response.status === "red_flag" && response.flags.map((f) => f.id)).toEqual(["chest-pain"]);
    expect(fake.requests).toHaveLength(0);
  });

  it("only gates the newest message", async () => {
    const fake = new FakeMessages(message([{ type: "text", text: "Glad you're feeling better." }]));
    const request: CoachRequest = {
      ...example,
      messages: [
        { role: "user", text: "I had a fever last week", proposals: [] },
        { role: "coach", text: "Rest up.", proposals: [] },
        { role: "user", text: "I'm better now", proposals: [] },
      ],
    };
    const response = await coachWith(fake).respond(request);
    expect(response.status).toBe("ok");
  });

  it("drops invalid proposals and logs why, without the user's words", async () => {
    const warnings: unknown[] = [];
    const fake = new FakeMessages(
      message([
        { type: "text", text: "Done." },
        { type: "tool_use", id: "t1", name: "update_condition", input: { condition_id: "11111111-2222-4333-8444-555555555555", severity: 2, status: null, clearance: null, aggravating_movements: null } },
        { type: "tool_use", id: "t2", name: "add_condition", input: { ...shoulder, severity: 42 } },
        { type: "tool_use", id: "t3", name: "launch_rocket", input: {} },
      ]),
    );
    const response = await coachWith(fake, warnings).respond(example);
    expect(response).toEqual({ status: "ok", reply: "Done.", proposals: [], memory: [] });
    expect(warnings).toEqual([
      { event: "coach.proposal_rejected", tool: "update_condition", reason: "unknown_condition" },
      { event: "coach.proposal_rejected", tool: "add_condition", reason: "invalid_input:severity" },
      { event: "coach.proposal_rejected", tool: "launch_rocket", reason: "unknown_tool" },
    ]);
  });

  it("caps the number of proposals", async () => {
    const calls = Array.from({ length: 7 }, (_, i) => ({
      type: "tool_use" as const,
      id: `t${i}`,
      name: "add_condition",
      input: shoulder,
    }));
    const response = await coachWith(new FakeMessages(message([{ type: "text", text: "Ok" }, ...calls]))).respond(example);
    expect(response.status === "ok" && response.proposals).toHaveLength(5);
  });

  it("writes a reply when Claude only calls tools", async () => {
    const fake = new FakeMessages(
      message([{ type: "tool_use", id: "t", name: "add_condition", input: shoulder }], "tool_use"),
    );
    const response = await coachWith(fake).respond(example);
    expect(response.status === "ok" && response.reply).toBe(PROPOSALS_ONLY_REPLY);
  });

  it("handles an empty answer", async () => {
    const response = await coachWith(new FakeMessages(message([]))).respond(example);
    expect(response).toEqual({ status: "ok", reply: EMPTY_REPLY, proposals: [], memory: [] });
  });

  it("handles a refusal without passing on partial output", async () => {
    const fake = new FakeMessages(
      message(
        [
          { type: "text", text: "partial" },
          { type: "tool_use", id: "t", name: "add_condition", input: shoulder },
        ],
        "refusal",
      ),
    );
    expect(await coachWith(fake).respond(example)).toEqual({ status: "ok", reply: REFUSAL_REPLY, proposals: [], memory: [] });
  });

  it("passes API errors on to the caller", async () => {
    const error = new Error("boom");
    await expect(coachWith(new FakeMessages(error)).respond(example)).rejects.toBe(error);
  });

  it("sends a cacheable, stable request", async () => {
    const fake = new FakeMessages(message([{ type: "text", text: "Hi" }]), message([{ type: "text", text: "Hi" }]));
    const coach = coachWith(fake);
    await coach.respond(example);
    await coach.respond(withLatest("Something else entirely"));

    const [first, second] = fake.requests;
    expect(first?.model).toBe("claude-opus-5-5");
    expect(first?.output_config).toEqual({ effort: "medium" });
    expect(first?.tool_choice).toEqual({ type: "auto" });
    expect(first?.system).toEqual([{ type: "text", text: SYSTEM_PROMPT, cache_control: { type: "ephemeral" } }]);
    // Tools and system prompt are the cached prefix, so they must not change between requests.
    expect(JSON.stringify(second?.tools)).toBe(JSON.stringify(first?.tools));
    expect(second?.system).toEqual(first?.system);
    // No budget_tokens or disabled thinking, which Opus 5.5 rejects.
    expect(first).not.toHaveProperty("thinking");
  });

  it("keeps the system prompt free of per-user values", () => {
    expect(SYSTEM_PROMPT).not.toMatch(/\d{4}-\d{2}-\d{2}/);
    expect(SYSTEM_PROMPT).not.toContain("${");
  });
});

describe("building messages", () => {
  const text = (content: Anthropic.MessageParam["content"]) =>
    typeof content === "string" ? [content] : content.map((block) => (block.type === "text" ? block.text : block.type));

  it("puts decisions in the next user message and the state in the last", () => {
    const messages = buildMessages(example.messages, example.context);
    expect(messages.map((m) => m.role)).toEqual(["user", "assistant", "user"]);
    expect(text(messages[0]!.content)).toEqual(["The cable machine is broken today"]);
    expect(messages[1]!.content).toBe("Thanks for letting me know. I'll swap your cable rows for dumbbell rows today.");

    const last = text(messages[2]!.content);
    expect(last).toHaveLength(3);
    expect(last[0]).toMatch(/^<user_state>\n\{/);
    expect(last[0]).toContain('"today": "2026-12-07"');
    expect(last[1]).toBe(
      "<decisions>\nWhat the user did with the changes you proposed:\n- Cable stack at Main gym is out of use until 2026-12-07: confirmed\n</decisions>",
    );
    expect(last[2]).toBe("Also my left shoulder hurts when I press overhead, about a 4 out of 10");
  });

  it("drops coach turns before the first user message", () => {
    const messages = buildMessages(
      [
        { role: "coach", text: "Welcome!", proposals: [] },
        { role: "user", text: "Hi", proposals: [] },
      ],
      example.context,
    );
    expect(messages.map((m) => m.role)).toEqual(["user"]);
  });

  it("skips empty coach turns", () => {
    const messages = buildMessages(
      [
        { role: "user", text: "Hi", proposals: [] },
        { role: "coach", text: "  ", proposals: [] },
        { role: "user", text: "Hello?", proposals: [] },
      ],
      example.context,
    );
    expect(messages.map((m) => m.role)).toEqual(["user", "user"]);
  });
});

describe("coach notes", () => {
  const BURPEES = "2A3B4C5D-6E7F-4801-92A3-B4C5D6E7F809";

  it("returns saved and forgotten notes alongside proposals", async () => {
    const fake = new FakeMessages(
      message(
        [
          { type: "text", text: "Noted, I'll keep your sessions short and burpees are back in." },
          { type: "tool_use", id: "toolu_a", name: "save_note", input: { text: " Has about 40 minutes on weekdays " } },
          { type: "tool_use", id: "toolu_b", name: "forget_note", input: { note_id: BURPEES.toLowerCase() } },
          { type: "tool_use", id: "toolu_c", name: "add_condition", input: shoulder },
        ],
        "tool_use",
      ),
    );
    const response = await coachWith(fake).respond(example);
    expect(response).toMatchObject({
      status: "ok",
      proposals: [{ id: "toolu_c" }],
      memory: [
        { type: "save_note", text: "Has about 40 minutes on weekdays" },
        { type: "forget_note", note_id: BURPEES },
      ],
    });
  });

  it("drops repeated, unknown and invalid notes, and logs why without the note", async () => {
    const warnings: Record<string, unknown>[] = [];
    const fake = new FakeMessages(
      message(
        [
          { type: "text", text: "Ok." },
          { type: "tool_use", id: "a", name: "save_note", input: { text: "dislikes BURPEES" } },
          { type: "tool_use", id: "b", name: "forget_note", input: { note_id: "11111111-2222-4333-8444-555555555555" } },
          { type: "tool_use", id: "c", name: "save_note", input: { text: "x".repeat(201) } },
          { type: "tool_use", id: "d", name: "save_note", input: { text: "Likes rowing" } },
          { type: "tool_use", id: "e", name: "save_note", input: { text: "likes rowing" } },
        ],
        "tool_use",
      ),
    );
    const response = await coachWith(fake, warnings).respond(example);
    expect(response).toMatchObject({ memory: [{ type: "save_note", text: "Likes rowing" }] });
    expect(warnings.map((w) => w.reason)).toEqual(["duplicate_note", "unknown_note", "invalid_input:text"]);
    expect(JSON.stringify(warnings)).not.toContain("BURPEES");
  });

  it("caps the changes in one reply", async () => {
    const saves = Array.from({ length: 7 }, (_, i) => ({
      type: "tool_use" as const,
      id: `t${i}`,
      name: "save_note",
      input: { text: `Fact ${i}` },
    }));
    const fake = new FakeMessages(message([{ type: "text", text: "Ok." }, ...saves], "tool_use"));
    const response = await coachWith(fake).respond(example);
    expect(response.status === "ok" && response.memory).toHaveLength(5);
  });

  it("writes a reply when Claude only saves a note", async () => {
    const fake = new FakeMessages(
      message([{ type: "tool_use", id: "a", name: "save_note", input: { text: "Likes rowing" } }], "tool_use"),
    );
    expect(await coachWith(fake).respond(example)).toMatchObject({ reply: MEMORY_ONLY_REPLY });
  });

  it("offers the note and reply tools after the action tools", async () => {
    const fake = new FakeMessages(message([{ type: "text", text: "Hi" }]));
    await coachWith(fake).respond(example);
    expect(fake.requests[0]?.tools?.map((tool) => ("name" in tool ? tool.name : "")).slice(-3)).toEqual([
      "save_note",
      "forget_note",
      "reply_to_user",
    ]);
  });

  it("sends the notes in the user's state", () => {
    const messages = buildMessages(example.messages, example.context);
    const last = messages.at(-1)?.content as Anthropic.TextBlockParam[];
    expect(last[0]?.text).toContain("Dislikes burpees");
    expect(SYSTEM_PROMPT).toContain("Never note:");
  });
});

describe("replies sent with tools", () => {
  it("uses the reply_to_user text, since text beside tool calls is hidden on Opus 5.5", async () => {
    const fake = new FakeMessages(
      message(
        [
          { type: "tool_use", id: "r", name: "reply_to_user", input: { text: "I'll remember you train at 4pm." } },
          { type: "tool_use", id: "a", name: "save_note", input: { text: "Trains around 4pm" } },
          { type: "tool_use", id: "b", name: "add_condition", input: shoulder },
        ],
        "tool_use",
      ),
    );
    const response = await coachWith(fake).respond(example);
    expect(response).toMatchObject({
      reply: "I'll remember you train at 4pm.",
      proposals: [{ id: "b" }],
      memory: [{ type: "save_note", text: "Trains around 4pm" }],
    });
  });

  it("falls back when the reply tool's text is empty", async () => {
    const fake = new FakeMessages(
      message(
        [
          { type: "tool_use", id: "r", name: "reply_to_user", input: { text: "  " } },
          { type: "tool_use", id: "b", name: "add_condition", input: shoulder },
        ],
        "tool_use",
      ),
    );
    expect(await coachWith(fake).respond(example)).toMatchObject({ reply: PROPOSALS_ONLY_REPLY });
  });
});
