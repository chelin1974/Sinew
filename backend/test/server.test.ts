import Anthropic from "@anthropic-ai/sdk";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import { afterEach, describe, expect, it } from "vitest";
import type { CoachRequest, CoachResponse } from "../src/coach/schema.js";
import { ReviewFailedError } from "../src/photos/review.js";
import { MAX_PHOTO_REVIEW_BODY_BYTES, type PhotoReview, type PhotoReviewRequest } from "../src/photos/schema.js";
import { createAPIServer, MAX_BODY_BYTES, type CoachService, type PhotoReviewService } from "../src/server.js";
import { contract } from "./helpers.js";

const TOKEN = "test-token-0123456789abcdef0123456789";
const example = contract("coach-request.example.json");
const photoExample = contract<Record<string, unknown>>("photo-review-request.example.json");
const reviewExample = contract<PhotoReview>("photo-review-response.example.json");

let server: Server | undefined;

afterEach(async () => {
  await new Promise<void>((resolve) => (server ? server.close(() => resolve()) : resolve()));
  server = undefined;
});

const noReviews: PhotoReviewService["review"] = async () => {
  throw new Error("unexpected review");
};

async function start(
  respond: CoachService["respond"],
  review: PhotoReviewService["review"] = noReviews,
): Promise<string> {
  server = createAPIServer({ coach: { respond }, photos: { review }, token: TOKEN });
  await new Promise<void>((resolve) => server!.listen(0, "127.0.0.1", resolve));
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
}

function post(
  base: string,
  body: unknown,
  token: string | null = TOKEN,
  path = "/v1/coach/messages",
): Promise<Response> {
  return fetch(`${base}${path}`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(token === null ? {} : { authorization: `Bearer ${token}` }),
    },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

const okReply: CoachResponse = { status: "ok", reply: "Hi", proposals: [], memory: [] };

describe("API server", () => {
  it("answers health checks", async () => {
    const base = await start(async () => okReply);
    const response = await fetch(`${base}/health`);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ status: "ok" });
  });

  it("passes a valid request to the coach", async () => {
    let received: CoachRequest | undefined;
    const base = await start(async (request) => {
      received = request;
      return okReply;
    });
    const response = await post(base, example);
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("no-store");
    expect(await response.json()).toEqual(okReply);
    expect(received?.context.today).toBe("2026-12-07");
  });

  it.each([
    ["no token", null],
    ["a wrong token", "nope"],
    ["a token that differs by one character", `${TOKEN.slice(0, -1)}X`],
  ])("rejects %s", async (_, token) => {
    const base = await start(async () => okReply);
    const response = await post(base, example, token);
    expect(response.status).toBe(401);
    expect(await response.json()).toMatchObject({ error: "unauthorized" });
  });

  it("rejects invalid JSON and invalid requests", async () => {
    const base = await start(async () => okReply);
    const broken = await post(base, "{not json");
    expect(broken.status).toBe(400);
    const invalid = await post(base, { messages: [] });
    expect(invalid.status).toBe(400);
    expect(await invalid.json()).toMatchObject({ error: "invalid_request" });
  });

  it("rejects bodies that are too large", async () => {
    const base = await start(async () => okReply);
    const response = await post(base, "x".repeat(MAX_BODY_BYTES + 1));
    expect(response.status).toBe(413);
  });

  it("returns 404 and 405 for other routes and methods", async () => {
    const base = await start(async () => okReply);
    expect((await fetch(`${base}/nope`)).status).toBe(404);
    expect((await fetch(`${base}/v1/coach/messages`)).status).toBe(405);
  });

  it("maps Claude errors to 502 and 503", async () => {
    const headers = new Headers();
    const errors = [
      [new Anthropic.RateLimitError(429, undefined, "rate limited", headers), 503, "coach_busy"],
      [new Anthropic.InternalServerError(500, undefined, "boom", headers), 502, "coach_unavailable"],
      [new Anthropic.APIConnectionError({ message: "offline" }), 502, "coach_unavailable"],
      [new Error("bug"), 500, "internal"],
    ] as const;
    for (const [error, status, code] of errors) {
      const base = await start(async () => {
        throw error;
      });
      const response = await post(base, example);
      expect(response.status).toBe(status);
      expect(await response.json()).toMatchObject({ error: code });
      await new Promise<void>((resolve) => server!.close(() => resolve()));
      server = undefined;
    }
  });

  describe("photo review", () => {
    const postPhotos = (base: string, body: unknown, token: string | null = TOKEN) =>
      post(base, body, token, "/v1/photos/review");

    it("passes a valid request to the reviewer with photos decoded", async () => {
      let received: PhotoReviewRequest | undefined;
      const base = await start(
        async () => okReply,
        async (request) => {
          received = request;
          return reviewExample;
        },
      );
      const response = await postPhotos(base, photoExample);
      expect(response.status).toBe(200);
      expect(response.headers.get("cache-control")).toBe("no-store");
      expect(await response.json()).toEqual(reviewExample);
      expect(received?.current.photos.map((p) => p.pose)).toEqual(["front", "side"]);
      expect(Buffer.isBuffer(received?.current.photos[0]?.jpeg)).toBe(true);
      expect(received?.current.photos[0]?.jpeg.subarray(0, 2)).toEqual(Buffer.from([0xff, 0xd8]));
    });

    it("requires the token", async () => {
      const base = await start(async () => okReply);
      expect((await postPhotos(base, photoExample, null)).status).toBe(401);
    });

    it("rejects invalid requests without echoing photo data", async () => {
      const base = await start(async () => okReply);
      const png = Buffer.from("89504e470d0a1a0a0000", "hex").toString("base64");
      const current = photoExample.current as Record<string, unknown>;
      const bad = { ...photoExample, current: { ...current, photos: [{ pose: "front", jpeg: png }] } };
      const response = await postPhotos(base, bad);
      expect(response.status).toBe(400);
      const body = (await response.json()) as { error: string; message: string };
      expect(body.error).toBe("invalid_request");
      expect(body.message).toContain("Expected a JPEG");
      expect(body.message).not.toContain(png);
    });

    it("accepts bodies over the coach limit but not over its own", async () => {
      const base = await start(async () => okReply, async () => reviewExample);
      const padded = { ...photoExample, padding: "x".repeat(MAX_BODY_BYTES * 2) };
      expect((await postPhotos(base, padded)).status).toBe(200);
      const huge = await postPhotos(base, "x".repeat(MAX_PHOTO_REVIEW_BODY_BYTES + 1));
      expect(huge.status).toBe(413);
    });

    it("maps reviewer errors to its own codes", async () => {
      const headers = new Headers();
      const errors = [
        [new Anthropic.RateLimitError(429, undefined, "rate limited", headers), 503, "review_busy"],
        [new Anthropic.InternalServerError(500, undefined, "boom", headers), 502, "review_unavailable"],
        [new ReviewFailedError("output isn't JSON"), 502, "review_unavailable"],
        [new Error("bug"), 500, "internal"],
      ] as const;
      for (const [error, status, code] of errors) {
        const base = await start(
          async () => okReply,
          async () => {
            throw error;
          },
        );
        const response = await postPhotos(base, photoExample);
        expect(response.status).toBe(status);
        expect(await response.json()).toMatchObject({ error: code });
        await new Promise<void>((resolve) => server!.close(() => resolve()));
        server = undefined;
      }
    });
  });
});
