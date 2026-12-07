// Starts the Sinew API. Configuration comes from the environment; see .env.example.

import Anthropic from "@anthropic-ai/sdk";
import { Coach, type Logger } from "./coach/coach.js";
import { PhotoReviewer } from "./photos/review.js";
import { RedFlagGate } from "./redFlags.js";
import { createAPIServer } from "./server.js";
import { loadEquipmentIDs } from "./shared.js";

const MIN_TOKEN_LENGTH = 32;

const logger: Logger = {
  info: (event, fields) => console.log(JSON.stringify({ level: "info", event, ...fields })),
  warn: (event, fields) => console.warn(JSON.stringify({ level: "warn", event, ...fields })),
};

const token = process.env.SINEW_API_TOKEN ?? "";
if (token.length < MIN_TOKEN_LENGTH) {
  console.error(
    `Set SINEW_API_TOKEN to a random string of at least ${MIN_TOKEN_LENGTH} characters, for example the output of: openssl rand -hex 32`,
  );
  process.exit(1);
}

const host = process.env.HOST ?? "127.0.0.1";
const port = Number(process.env.PORT ?? 8787);

// Credentials come from ANTHROPIC_API_KEY or an `ant auth login` profile.
const client = new Anthropic({ timeout: 60_000, maxRetries: 2 });
// Vision requests with up to six photos take longer.
const photoClient = client.withOptions({ timeout: 120_000 });

const coach = new Coach({
  messages: { create: (params) => client.messages.create(params) },
  gate: RedFlagGate.load(),
  equipmentIDs: loadEquipmentIDs(),
  logger,
});

const photos = new PhotoReviewer({
  messages: { create: (params) => photoClient.messages.create(params) },
  logger,
});

const server = createAPIServer({ coach, photos, token, logger });
server.listen(port, host, () => {
  logger.info("server.listening", { host, port });
});

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, () => {
    logger.info("server.stopping", { signal });
    server.close(() => process.exit(0));
  });
}
