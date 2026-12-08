# API contract

The iOS app and the backend share these files. Both test suites read them, so a change on one side that breaks the other fails CI.

**`openapi.yaml` is the source of truth.** It defines every endpoint, field, limit and error. The backend's Spring interfaces and models are generated from it at build time, and so is the app's API client. To change the API, change the spec first; the build on each side then shows what has to follow. The notes below explain the parts a schema can't.

| File | What it is |
|---|---|
| `openapi.yaml` | The API, in OpenAPI 3.0. |
| `coach-request.example.json` | A `POST /v1/coach/messages` request body. |
| `coach-response.example.json` | A `200` reply with one proposal of every action type. |
| `coach-red-flag-response.example.json` | A `200` response when the server's red-flag gate stops a message. |
| `red-flag-cases.json` | Messages and the red flags they must raise. Both gates run every case. |
| `photo-review-request.example.json` | A `POST /v1/photos/review` request body, with tiny stand-in JPEGs. |
| `photo-review-response.example.json` | A `200` review with notes. |
| `photo-review-unclear-response.example.json` | A `200` review when the photos couldn't be compared. |
| `eating-risk-cases.json` | Weights, heights and goals, and what the eating-risk screen must find. The app and the server both run every case. |

The red-flag rules themselves are in `Packages/SinewKit/Sources/SinewKit/Resources/red-flags.json`. The app bundles that file and the backend reads it from there.

## Coach chat

`POST /v1/coach/messages`, with `Authorization: Bearer <token>` and a JSON body.

| Status | Body |
|---|---|
| 200 | `{"status": "ok", "reply": "...", "proposals": [...], "memory": [...]}` or `{"status": "red_flag", "flags": [...]}` |
| 400 | `{"error": "invalid_request", "message": "..."}` |
| 401 | `{"error": "unauthorized", "message": "..."}` |
| 413 | `{"error": "too_large", "message": "..."}` |
| 502 | `{"error": "coach_unavailable", "message": "..."}` (the AI call failed) |
| 503 | `{"error": "coach_busy", "message": "..."}` (rate limited; try again shortly) |

### Coach notes

The coach keeps short notes about the user (preferences, schedule, what works for them). They live on the phone and go to the server in `context.notes` as `{"id", "text"}`, oldest first: at most 30, each up to 200 characters. Older apps leave `notes` out.

`memory` in a reply lists changes to the notes, which the app applies without asking and shows under the reply: `{"type": "save_note", "text"}` or `{"type": "forget_note", "note_id"}`, at most 5. The app makes the ids for new notes. Older servers leave `memory` out.

## Conventions

- Keys are `snake_case`. Enum values use SinewKit's raw values, for example `verticalPush`, `lowerBack` and `underCare`. Action types and equipment statuses are `snake_case`.
- Dates are calendar days, `YYYY-MM-DD`, in the user's time zone. There are no timestamps.
- IDs of conditions and gyms are UUIDs created on the phone.
- Nothing that identifies the user is sent: no name, email, account ID or location.

## Photo review

`POST /v1/photos/review`, with the same token. Bodies can be up to about 12 MB.

- `current` and the optional `earlier` check-in: `taken_on` (a calendar day; `earlier` must be before `current`), `photos` (1–3, each a `pose` of `front`, `side` or `back` at most once, and `jpeg` as base64, at most 1,500,000 bytes decoded and 1280 px on the longest side), and optional `weight_kg` and `waist_cm`.
- `goals`, and an optional `height_cm` used only for the eating-risk screen.

| Status | Body |
|---|---|
| 200 | `{"outcome": "reviewed" or "unclear", "summary", "observations": [{"area", "note"}], "suggestions", "photo_issues", "see_a_professional", "supportive"}` |
| 400 | `{"error": "invalid_request", ...}`. The message names the problem but never echoes values. |
| 401, 413 | As for the coach. |
| 502 | `{"error": "review_unavailable", ...}` |
| 503 | `{"error": "review_busy", ...}` |

`supportive` is true when the server's eating-risk screen found something. A refusal from the model comes back as an `unclear` review with no notes.

Photos are never stored or logged on the server.
