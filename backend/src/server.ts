// The HTTP API (contract/README.md). Plain node:http: one route doesn't need a framework.

import Anthropic from "@anthropic-ai/sdk";
import { createHash, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { z } from "zod";
import { silentLogger, type Logger } from "./coach/coach.js";
import { coachRequest, type CoachRequest, type CoachResponse } from "./coach/schema.js";
import { ReviewFailedError } from "./photos/review.js";
import {
  MAX_PHOTO_REVIEW_BODY_BYTES,
  photoReviewRequest,
  type PhotoReview,
  type PhotoReviewRequest,
} from "./photos/schema.js";

export const MAX_BODY_BYTES = 128 * 1024;

export interface CoachService {
  respond(request: CoachRequest): Promise<CoachResponse>;
}

export interface PhotoReviewService {
  review(request: PhotoReviewRequest): Promise<PhotoReview>;
}

export interface ServerOptions {
  coach: CoachService;
  photos: PhotoReviewService;
  /** The bearer token the app must send. */
  token: string;
  logger?: Logger;
}

class HTTPError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export function createAPIServer(options: ServerOptions): Server {
  const logger = options.logger ?? silentLogger;
  const expectedToken = digest(options.token);

  return createServer((request, response) => {
    handle(request, response).catch((error: unknown) => {
      const failure = toHTTPError(error);
      if (failure.status >= 500) {
        logger.warn("http.error", { status: failure.status, code: failure.code, error: describe(error) });
      }
      send(response, failure.status, { error: failure.code, message: failure.message });
    });
  });

  async function handle(request: IncomingMessage, response: ServerResponse): Promise<void> {
    const url = new URL(request.url ?? "/", "http://localhost");

    if (url.pathname === "/health") {
      if (request.method !== "GET") throw methodNotAllowed();
      return send(response, 200, { status: "ok" });
    }

    if (url.pathname === "/v1/coach/messages") {
      if (request.method !== "POST") throw methodNotAllowed();
      authorise(request);
      const body = coachRequest.safeParse(await readJSON(request));
      if (!body.success) {
        throw new HTTPError(400, "invalid_request", z.prettifyError(body.error));
      }
      return send(response, 200, await options.coach.respond(body.data));
    }

    if (url.pathname === "/v1/photos/review") {
      if (request.method !== "POST") throw methodNotAllowed();
      authorise(request);
      const body = photoReviewRequest.safeParse(await readJSON(request, MAX_PHOTO_REVIEW_BODY_BYTES));
      if (!body.success) {
        // Don't echo the error: it could include the start of a photo.
        throw new HTTPError(400, "invalid_request", describeIssues(body.error));
      }
      try {
        return send(response, 200, await options.photos.review(body.data));
      } catch (error) {
        throw asReviewError(error);
      }
    }

    throw new HTTPError(404, "not_found", "No such endpoint.");
  }

  function authorise(request: IncomingMessage): void {
    const header = request.headers.authorization ?? "";
    const match = /^Bearer\s+(.+)$/i.exec(header);
    if (!match?.[1] || !timingSafeEqual(digest(match[1].trim()), expectedToken)) {
      throw new HTTPError(401, "unauthorized", "Missing or wrong API token.");
    }
  }
}

/** Hashing first makes the comparison constant-time whatever the token lengths. */
function digest(value: string): Buffer {
  return createHash("sha256").update(value).digest();
}

async function readJSON(request: IncomingMessage, limit = MAX_BODY_BYTES): Promise<unknown> {
  const declared = Number(request.headers["content-length"] ?? 0);
  if (declared > limit) throw tooLarge(limit);

  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request) {
    const buffer = chunk as Buffer;
    size += buffer.length;
    if (size > limit) throw tooLarge(limit);
    chunks.push(buffer);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new HTTPError(400, "invalid_request", "The body isn't valid JSON.");
  }
}

function send(response: ServerResponse, status: number, body: unknown): void {
  if (response.headersSent) {
    response.end();
    return;
  }
  const json = JSON.stringify(body);
  response.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "content-length": Buffer.byteLength(json),
    "cache-control": "no-store",
  });
  response.end(json);
}

function toHTTPError(error: unknown): HTTPError {
  if (error instanceof HTTPError) return error;
  if (error instanceof Anthropic.RateLimitError) {
    return new HTTPError(503, "coach_busy", "The coach is busy. Try again in a moment.");
  }
  if (error instanceof Anthropic.APIError) {
    return new HTTPError(502, "coach_unavailable", "The coach couldn't answer just now. Try again shortly.");
  }
  return new HTTPError(500, "internal", "Something went wrong.");
}

/** The photo route's own codes, so the app can tell the reviewer and the coach apart. */
function asReviewError(error: unknown): unknown {
  if (error instanceof Anthropic.RateLimitError) {
    return new HTTPError(503, "review_busy", "Photo reviews are busy. Try again in a moment.");
  }
  if (error instanceof Anthropic.APIError || error instanceof ReviewFailedError) {
    return new HTTPError(502, "review_unavailable", "The photo review couldn't be done just now. Try again shortly.");
  }
  return error;
}

/** Where each problem is, without the values. */
function describeIssues(error: z.ZodError): string {
  return error.issues.map((issue) => `${issue.path.join(".") || "body"}: ${issue.message}`).join("; ");
}

function describe(error: unknown): string {
  if (error instanceof Anthropic.APIError) return `${error.name} ${error.status ?? ""}`.trim();
  if (error instanceof ReviewFailedError) return error.reason;
  return error instanceof Error ? error.name : "unknown";
}

const methodNotAllowed = () => new HTTPError(405, "method_not_allowed", "Method not allowed.");
const tooLarge = (limit: number) => new HTTPError(413, "too_large", `Requests can be up to ${limit} bytes.`);
