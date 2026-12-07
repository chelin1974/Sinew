# Coach API contract

The iOS app and the backend share these files. Both test suites read them, so a change on one side that breaks the other fails CI.

| File | What it is |
|---|---|
| `coach-request.example.json` | A `POST /v1/coach/messages` request body. |
| `coach-response.example.json` | A `200` reply with one proposal of every action type. |
| `coach-red-flag-response.example.json` | A `200` response when the server's red-flag gate stops a message. |
| `red-flag-cases.json` | Messages and the red flags they must raise. Both gates run every case. |

The red-flag rules themselves are in `Packages/SinewKit/Sources/SinewKit/Resources/red-flags.json`. The app bundles that file and the backend reads it from there.

## Endpoint

`POST /v1/coach/messages`, with `Authorization: Bearer <token>` and a JSON body.

| Status | Body |
|---|---|
| 200 | `{"status": "ok", "reply": "...", "proposals": [...]}` or `{"status": "red_flag", "flags": [...]}` |
| 400 | `{"error": "invalid_request", "message": "..."}` |
| 401 | `{"error": "unauthorized", "message": "..."}` |
| 413 | `{"error": "too_large", "message": "..."}` |
| 502 | `{"error": "coach_unavailable", "message": "..."}` (the AI call failed) |
| 503 | `{"error": "coach_busy", "message": "..."}` (rate limited; try again shortly) |

## Conventions

- Keys are `snake_case`. Enum values use SinewKit's raw values, for example `verticalPush`, `lowerBack` and `underCare`. Action types and equipment statuses are `snake_case`.
- Dates are calendar days, `YYYY-MM-DD`, in the user's time zone. There are no timestamps.
- IDs of conditions and gyms are UUIDs created on the phone.
- Nothing that identifies the user is sent: no name, email, account ID or location.
