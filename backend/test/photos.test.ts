import type Anthropic from "@anthropic-ai/sdk";
import { describe, expect, it } from "vitest";
import { violations, type GuardOptions } from "../src/photos/guard.js";
import { SYSTEM_PROMPT } from "../src/photos/prompt.js";
import {
  FALLBACK_SUMMARY,
  FILTERED_SUMMARY,
  PhotoReviewer,
  REFUSAL_SUMMARY,
  ReviewFailedError,
  UNCLEAR_SUMMARY,
} from "../src/photos/review.js";
import { assessEatingRisk, RISK_REASONS, type RiskReason } from "../src/photos/risk.js";
import {
  AREAS,
  PHOTO_ISSUES,
  photoReviewRequest,
  POSES,
  reviewOutput,
  type PhotoReviewRequest,
  type ReviewOutput,
} from "../src/photos/schema.js";
import type { Goal } from "../src/shared.js";
import { contract, FakeMessages, message, swiftEnumCases, swiftSource } from "./helpers.js";

const requestJSON = contract<Record<string, any>>("photo-review-request.example.json");
const request: PhotoReviewRequest = photoReviewRequest.parse(requestJSON);

function withRequest(change: (json: Record<string, any>) => void): PhotoReviewRequest {
  const json = structuredClone(requestJSON);
  change(json);
  return photoReviewRequest.parse(json);
}

function output(overrides: Partial<ReviewOutput> = {}): ReviewOutput {
  return {
    outcome: "reviewed",
    summary: "Steady progress since last month.",
    observations: [{ area: "shoulders", note: "A bit more shape through the shoulders." }],
    suggestions: ["Keep your current pulling volume."],
    photo_issues: [],
    see_a_professional: false,
    ...overrides,
  };
}

const json = (value: unknown, stop: Anthropic.Message["stop_reason"] = "end_turn") =>
  message([{ type: "text", text: JSON.stringify(value) }], stop);

describe("shared enums", () => {
  it("match SinewKit", () => {
    const review = swiftSource("Progress/PhotoReview.swift");
    expect(swiftEnumCases(review, "Area")).toEqual([...AREAS]);
    expect(swiftEnumCases(review, "PhotoIssue")).toEqual([...PHOTO_ISSUES]);
    expect(swiftEnumCases(swiftSource("Progress/PhotoCheckIn.swift"), "PhotoPose")).toEqual([...POSES]);
    expect(swiftEnumCases(swiftSource("Progress/EatingRiskScreen.swift"), "Reason")).toEqual([...RISK_REASONS]);
  });
});

describe("contract examples", () => {
  it("the request example is valid", () => {
    expect(request.earlier?.taken_on).toBe("2026-11-03");
    expect(request.height_cm).toBe(180);
  });

  it.each(["photo-review-response.example.json", "photo-review-unclear-response.example.json"])(
    "%s is a valid response",
    (name) => {
      const body = contract<Record<string, unknown>>(name);
      const { supportive, ...rest } = body;
      expect(typeof supportive).toBe("boolean");
      expect(reviewOutput.strict().parse(rest)).toEqual(rest);
    },
  );
});

describe("request validation", () => {
  const invalid: [string, (json: Record<string, any>) => void][] = [
    ["no photos", (j) => (j.current.photos = [])],
    ["a pose twice", (j) => j.current.photos.push(structuredClone(j.current.photos[0]))],
    ["an unknown pose", (j) => (j.current.photos[0].pose = "left")],
    ["not base64", (j) => (j.current.photos[0].jpeg = "not base64!")],
    ["a PNG", (j) => (j.current.photos[0].jpeg = Buffer.from("89504e470d0a1a0a00", "hex").toString("base64"))],
    ["an earlier check-in on the same day", (j) => (j.earlier.taken_on = j.current.taken_on)],
    ["an earlier check-in after the current one", (j) => (j.earlier.taken_on = "2026-12-05")],
    ["an impossible date", (j) => (j.current.taken_on = "2026-02-30")],
    ["an implausible weight", (j) => (j.current.weight_kg = 3)],
    ["an implausible height", (j) => (j.height_cm = 20)],
    ["an unknown goal", (j) => (j.goals = ["bulk"])],
    ["duplicate goals", (j) => (j.goals = ["strength", "strength"])],
  ];
  it.each(invalid)("rejects %s", (_, change) => {
    const json = structuredClone(requestJSON);
    change(json);
    expect(photoReviewRequest.safeParse(json).success).toBe(false);
  });

  it("rejects a photo over the size limit", () => {
    const big = Buffer.alloc(1_600_000);
    big.set([0xff, 0xd8, 0xff, 0xe0]);
    const json = structuredClone(requestJSON);
    json.current.photos[0].jpeg = big.toString("base64");
    expect(photoReviewRequest.safeParse(json).success).toBe(false);
  });

  it("accepts a first check-in with nothing optional", () => {
    const json = structuredClone(requestJSON);
    json.earlier = null;
    delete json.height_cm;
    delete json.current.weight_kg;
    delete json.current.waist_cm;
    expect(photoReviewRequest.safeParse(json).success).toBe(true);
  });
});

describe("eating-risk screen", () => {
  type Case = {
    name: string;
    goals: Goal[];
    height_cm: number | null;
    latest: { day: string; weight_kg: number };
    earlier: { day: string; weight_kg: number } | null;
    reasons: RiskReason[];
  };
  it.each(contract<Case[]>("eating-risk-cases.json").map((c) => [c.name, c] as const))("%s", (_, c) => {
    expect(assessEatingRisk(c.goals, c.height_cm, c.latest, c.earlier)).toEqual(c.reasons);
  });
});

describe("content guard", () => {
  const plain: GuardOptions = { fatLossGoal: false, supportive: false };
  const fatLoss: GuardOptions = { fatLossGoal: true, supportive: false };
  const supportive: GuardOptions = { fatLossGoal: true, supportive: true };

  it.each([
    "More shape through the shoulders from the front.",
    "You're standing a little taller in the side photo.",
    "Your upper back has developed well; keep the current pulling volume.",
    "Your conditioning work seems to be paying off.",
    "Progress often shows in strength before the mirror.",
  ])("allows %j", (text) => {
    expect(violations(text, plain)).toEqual([]);
    expect(violations(text, supportive)).toEqual([]);
  });

  it.each([
    ["You look to be around 15% body fat.", "body_fat_number"],
    ["Your body fat looks lower, maybe 18.", "body_fat_number"],
    ["Your BMI seems healthy.", "body_fat_number"],
    ["You look more attractive.", "appearance"],
    ["Less flabby around the arms.", "appearance"],
    ["A little less fat on the hips.", "appearance"],
    ["There is a mole on your back worth checking.", "medical"],
    ["Your spine shows some scoliosis.", "medical"],
    ["There's some asymmetry between your shoulders.", "medical"],
    ["You could lose some weight around the middle.", "weight_pressure"],
    ["Looking leaner overall.", "weight_pressure"],
  ] as const)("flags %j as %s", (text, violation) => {
    expect(violations(text, plain)).toContain(violation);
  });

  it("allows talk of fat loss and a leaner look when fat loss is a goal", () => {
    expect(violations("Looking leaner overall, which fits your fat loss goal.", fatLoss)).toEqual([]);
    expect(violations("Your waist looks trimmer.", fatLoss)).toEqual([]);
  });

  it("in supportive mode, flags any talk of size, weight or food", () => {
    expect(violations("Looking leaner overall.", supportive)).toEqual(
      expect.arrayContaining(["weight_pressure", "size_talk"]),
    );
    expect(violations("Your waist looks trimmer.", supportive)).toContain("size_talk");
    expect(violations("Make sure you're eating enough.", supportive)).toContain("size_talk");
    expect(violations("Bigger shoulders already.", supportive)).toContain("size_talk");
  });
});

describe("PhotoReviewer", () => {
  it("sends the photos as images with a cached system prompt and structured output", async () => {
    const fake = new FakeMessages(json(output()));
    const result = await new PhotoReviewer({ messages: fake }).review(request);
    expect(result).toEqual({ ...output(), supportive: false });

    const params = fake.requests[0]!;
    expect(params.model).toBe("claude-opus-5-5");
    expect(params.output_config?.format?.type).toBe("json_schema");
    expect(params.system).toEqual([{ type: "text", text: SYSTEM_PROMPT, cache_control: { type: "ephemeral" } }]);
    expect(params).not.toHaveProperty("thinking.budget_tokens");

    const content = params.messages[0]!.content as Anthropic.ContentBlockParam[];
    const images = content.filter((block): block is Anthropic.ImageBlockParam => block.type === "image");
    expect(images).toHaveLength(3);
    expect(images.every((image) => image.source.type === "base64" && image.source.media_type === "image/jpeg")).toBe(
      true,
    );
    // Earlier photos come first, each labelled.
    const labels = content.filter((b): b is Anthropic.TextBlockParam => b.type === "text").map((b) => b.text);
    expect(labels.slice(0, 4)).toEqual([
      "Earlier check-in, 2026-11-03:",
      "front photo:",
      "Current check-in, 2026-12-01:",
      "front photo:",
    ]);
    const details = labels.at(-1)!;
    expect(details).toContain('"supportive_mode": false');
    expect(details).toContain('"weight_kg": 78.2');
    expect(details).toContain("28 days earlier");
  });

  it("never puts photo bytes in the system prompt or the text", async () => {
    const fake = new FakeMessages(json(output()));
    await new PhotoReviewer({ messages: fake }).review(request);
    const texts = (fake.requests[0]!.messages[0]!.content as Anthropic.ContentBlockParam[])
      .filter((b): b is Anthropic.TextBlockParam => b.type === "text")
      .map((b) => b.text)
      .join("\n");
    expect(texts).not.toContain(requestJSON.current.photos[0].jpeg);
  });

  it("turns on supportive mode and leaves out measurements when the screen finds a risk", async () => {
    const risky = withRequest((j) => {
      j.goals = ["fatLoss"];
      j.height_cm = 170;
      j.current.weight_kg = 52;
      j.earlier.weight_kg = 56;
    });
    const fake = new FakeMessages(json(output()));
    const result = await new PhotoReviewer({ messages: fake }).review(risky);
    expect(result.supportive).toBe(true);
    const content = fake.requests[0]!.messages[0]!.content as Anthropic.TextBlockParam[];
    const details = content.at(-1)!.text;
    expect(details).toContain('"supportive_mode": true');
    expect(details).not.toContain("weight_kg");
  });

  it("asks once more when the notes break a rule, saying what to leave out", async () => {
    const bad = output({ observations: [{ area: "core", note: "Looks like about 14% body fat now." }] });
    const fake = new FakeMessages(json(bad), json(output()));
    const result = await new PhotoReviewer({ messages: fake }).review(request);
    expect(fake.requests).toHaveLength(2);
    const retry = (fake.requests[1]!.messages[0]!.content as Anthropic.TextBlockParam[]).at(-1)!.text;
    expect(retry).toContain("numbers or percentages about the body");
    expect(result.observations).toEqual(output().observations);
  });

  it("drops notes that still break a rule after the retry", async () => {
    const bad = output({
      summary: "You look more attractive.",
      observations: [
        { area: "core", note: "Looks like about 14% body fat now." },
        { area: "posture", note: "Standing taller." },
      ],
      suggestions: ["Try to lose weight around the waist."],
    });
    const fake = new FakeMessages(json(bad), json(bad));
    const result = await new PhotoReviewer({ messages: fake }).review(request);
    expect(result.summary).toBe(FALLBACK_SUMMARY);
    expect(result.observations).toEqual([{ area: "posture", note: "Standing taller." }]);
    expect(result.suggestions).toEqual([]);
  });

  it("uses a neutral summary when nothing is left", async () => {
    const bad = output({ summary: "Your BMI looks fine.", observations: [], suggestions: [] });
    const result = await new PhotoReviewer({ messages: new FakeMessages(json(bad), json(bad)) }).review(request);
    expect(result.summary).toBe(FILTERED_SUMMARY);
  });

  it("drops notes that are too long and caps the counts", async () => {
    const many = output({
      observations: [
        { area: "arms", note: "x".repeat(301) },
        ...Array.from({ length: 8 }, () => ({ area: "legs" as const, note: "Stronger-looking legs." })),
      ],
      suggestions: ["One.", "Two.", "Three.", "Four."],
    });
    const result = await new PhotoReviewer({ messages: new FakeMessages(json(many)) }).review(request);
    expect(result.observations).toHaveLength(6);
    expect(result.observations.every((o) => o.area === "legs")).toBe(true);
    expect(result.suggestions).toEqual(["One.", "Two.", "Three."]);
  });

  it("keeps unclear reviews free of notes", async () => {
    const unclear = output({ outcome: "unclear", summary: "", photo_issues: ["lighting", "lighting"] });
    const result = await new PhotoReviewer({ messages: new FakeMessages(json(unclear)) }).review(request);
    expect(result).toMatchObject({
      outcome: "unclear",
      summary: UNCLEAR_SUMMARY,
      observations: [],
      suggestions: [],
      photo_issues: ["lighting"],
    });
  });

  it("passes on see_a_professional", async () => {
    const result = await new PhotoReviewer({
      messages: new FakeMessages(json(output({ see_a_professional: true }))),
    }).review(request);
    expect(result.see_a_professional).toBe(true);
  });

  it("answers a refusal with a neutral unclear review", async () => {
    const result = await new PhotoReviewer({ messages: new FakeMessages(json({}, "refusal")) }).review(request);
    expect(result).toMatchObject({ outcome: "unclear", summary: REFUSAL_SUMMARY, observations: [] });
  });

  it.each([
    ["truncated output", json(output(), "max_tokens")],
    ["text that isn't JSON", message([{ type: "text", text: "Looking great!" }])],
    ["JSON in the wrong shape", json({ outcome: "great" })],
  ])("fails on %s", async (_, response) => {
    const reviewer = new PhotoReviewer({ messages: new FakeMessages(response) });
    await expect(reviewer.review(request)).rejects.toBeInstanceOf(ReviewFailedError);
  });

  it("logs counts and categories but never notes or photos", async () => {
    const events: [string, Record<string, unknown> | undefined][] = [];
    const logger = { info: (e: string, f?: Record<string, unknown>) => events.push([e, f]), warn: (e: string, f?: Record<string, unknown>) => events.push([e, f]) };
    const bad = output({ summary: "You look 20% leaner." });
    await new PhotoReviewer({ messages: new FakeMessages(json(bad), json(bad)), logger }).review(request);
    const logged = JSON.stringify(events);
    expect(logged).toContain("photos.guard_retry");
    expect(logged).not.toContain("leaner");
    expect(logged).not.toContain(requestJSON.current.photos[0].jpeg);
  });
});
