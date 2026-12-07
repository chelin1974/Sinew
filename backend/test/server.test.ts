import Anthropic from "@anthropic-ai/sdk";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import { afterEach, describe, expect, it } from "vitest";
import type { CoachRequest, CoachResponse } from "../src/coach/schema.js";
import { createAPIServer, MAX_BODY_BYTES, type CoachService } from "../src/server.js";
import { contract } from "./helpers.js";

const TOKEN = "test-token-0123456789abcdef0123456789";
const example = contract("coach-request.example.json");

let server: Server | undefined;

afterEach(async () => {
  await new Promise<void>((resolve) => (server ? server.close(() => resolve()) : resolve()));
  server = undefined;
});

async function start(respond: CoachService["respond"]): Promise<string> {
  server = createAPIServer({ coach: { respond }, token: TOKEN });
  await new Promise<void>((resolve) => server!.listen(0, "127.0.0.1", resolve));
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
}

function post(base: string, body: unknown, token: string | null = TOKEN): Promise<Response> {
  return fetch(`${base}/v1/coach/messages`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(token === null ? {} : { authorization: `Bearer ${token}` }),
    },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

const okReply: CoachResponse = { status: "ok", reply: "Hi", proposals: [] };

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
});
