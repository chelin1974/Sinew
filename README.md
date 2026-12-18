# Sinew

[![CI](https://github.com/chelin1974/Sinew/actions/workflows/ci.yml/badge.svg)](https://github.com/chelin1974/Sinew/actions/workflows/ci.yml)

**Training that adapts to you.**

Sinew is an AI-powered workout app for iPhone. It learns your goals, your body and your history, and builds training that fits:

- **Knows your goals**: strength, muscle, fat loss, endurance, mobility or getting back to normal after an injury.
- **Adapts to injuries and illnesses**: tell it what hurts or what you're recovering from, and it changes your plan and adds therapeutic exercises.
- **Tracks progress with photos**: regular, private photo check-ins show how your body is changing.
- **Fits your gyms**: set up one or more gyms, mark machines that aren't available, and get exercises you can actually do.
- **Individual sets and reps**: volume and intensity are set from your age, training history, recovery and how your sessions actually go.

## Status

Early design. See [`docs/SPEC.md`](docs/SPEC.md) for the product and technical spec.

## Platform

Native iOS (Swift and SwiftUI), backed by a small server that runs the AI coaching.

## Getting started

Requirements: a Mac with Xcode 16 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

The Xcode project is generated from `project.yml`, so it never has merge conflicts. Generate it after cloning and whenever you add, move or remove files:

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

Enable the repository's git hooks once per clone, so the project is regenerated automatically after every checkout, pull, merge and rebase (you still need to run `xcodegen generate` yourself after adding files locally):

```bash
git config core.hooksPath tools/githooks
```

```bash
open Sinew.xcodeproj
```

The first build asks you to trust the **OpenAPIGenerator** plugin: choose **Trust & Enable**. It's Apple's [swift-openapi-generator](https://github.com/apple/swift-openapi-generator), which generates the app's API client (the `SinewAPI` target in `Packages/SinewKit`) from `contract/openapi.yaml`.

To run on a real iPhone, choose your team under **Signing & Capabilities** (or set `DEVELOPMENT_TEAM` in `project.yml`).

## Project layout

| Path | What it is |
|---|---|
| `project.yml` | XcodeGen spec: targets, settings, schemes |
| `Sinew/App` | App entry point, tab navigation and shared app state (`AppModel`) |
| `Sinew/Features` | One folder per feature: Today, Plan, Coach, Progress, Profile, Gyms, Health |
| `Sinew/Services` | Device services: saved gyms (`GymStore`), goals and conditions (`ProfileStore`), progress photos (`PhotoVault`), check-in reminders, Apple Health (`HealthModel`, `HealthKitSource`), location (`LocationService`), and the API clients for the coach (`CoachClient`) and photo review (`PhotoReviewClient`) |
| `Sinew/Resources` | Asset catalog (app icon, accent colour) |
| `SinewTests` | App unit tests |
| `SinewWatchTests` | Watch app unit tests: the link to the phone, editing a set, the rest timer |
| `SinewWatch` | The Apple Watch app: workout session (`WorkoutManager`), the phone's session run from the wrist (`PhoneLink`, `SessionViews`), rest timer, today's steps and heart rate |
| `SinewWatchWidgets` | The watch face complication: today's planned session and steps |
| `Packages/SinewKit` | Platform-neutral domain models and logic (goals, gyms, conditions; later the progression engine and safety rules). Builds and tests on macOS and Linux. Its `SinewAPI` target is the API client, generated from `contract/openapi.yaml`. |
| `Packages/SinewKit/Sources/SinewKit/Resources` | The curated exercise library as JSON: `equipment.json` (catalogue and gym presets), `exercises.json` (main exercises) and `rehab.json` (therapeutic exercises). Also `red-flags.json`, the red-flag rules shared with the backend. |
| `deploy` | Running the backend: as a launchd service on a Mac (`deploy/macos`) or in Kubernetes (`deploy/k8s`, with `backend/Dockerfile`) |
| `backend` | The Sinew API (Java 25, Spring Boot 4.2): the coach chat and photo review endpoints, which call Claude. Its HTTP interfaces and models are generated from `contract/openapi.yaml`. |
| `tools/motions` | The script that draws the exercise animations: it writes `motions.json` and the test samples, and can write an HTML preview of every animation. |
| `contract` | The API contract: `openapi.yaml`, the source of truth for both the app's API client and the backend's interfaces, plus example requests and responses and the red-flag and eating-risk test cases that the app's and the backend's tests share. |

## Tests

- App: run the **Sinew** scheme's tests in Xcode (⌘U).
- Watch app: run the **SinewWatch** scheme's tests in Xcode (⌘U), on an Apple Watch simulator.
- Domain package, without Xcode:

```bash
cd Packages/SinewKit && swift test
```

- Backend (needs Java 25):

```bash
cd backend && ./mvnw verify
```

CI runs all four on every pull request. The runner needs an iPhone and an Apple Watch simulator; if the watch one is missing, install it with `xcodebuild -downloadPlatform watchOS`.

## Today's session

The Today tab plans a session from the gym you're at (spec sections 3.5 and 3.6). The first time, it asks your age and training experience; you can change them in Profile.

- **Before you start**: **Plan and start** asks what you're training (full body, upper body, legs, push, pull, arms and shoulders, or core) and how long you have (20–90 minutes). Sinew's recommendation is already picked, with its reasons: the muscles that have recovered most (a run or ride from Apple Health counts as leg work), your usual session length, and a shorter, easier session when Health's readiness is off or the coach has a time limit. The plan below updates as you choose, set by set.
- **Planning**: each focus has its own slots, main lifts first (full body alternates between squat, horizontal push and pull, and hinge, vertical push and pull), with accessories and core work. Every exercise is one your gym can do, no harder than your experience, and safe for your conditions; movements you've said aggravate a condition are left out, and a rehab exercise is added for each one. Today's change from the coach is respected: a time limit trims accessories, then sets; a lighter day cuts volume; a rest day has no session.
- **Doses**: sets, rep range, effort and rest come from the engine (section 4). The first sessions of an exercise are for finding a weight; after that, the weight progresses from what you logged. Sets are fitted to your time: spare minutes add sets (main lifts first, then the muscles with the fewest sets this week), and a muscle group already at its weekly limit gets one fewer.
- **Warm-ups**: heavy lifts start with warm-up sets that ramp up to the working weight (for example 40, 60 and 80% for low reps), rounded to the bar and plates; a lift for muscles that are already warm gets one. They have a short rest and don't count towards your progress or ask how hard they were.
- **During the session**: each set shows its reps and weight, pre-filled from the plan and last time. Adjust the next set with the − and + buttons (or tap the weight to type it; a weight carries to the exercise's later sets), then press the one **Complete** button. That records the set with its reps, weight and, if the watch is tracking the workout, the calories since the previous set, and starts the rest countdown on the phone and the watch. A completed set is final; only the last Complete can be undone, for a mis-tap.
- **When a machine is taken**: **Change** (or **Do this next** on an exercise) does another exercise first. When it's done, the session goes back to the first exercise that isn't finished, where you left off. You can also add or remove sets that aren't done, swap or remove exercises you haven't started, add exercises, and add or skip rest time. A session in progress is saved after every change.
- **Apple Watch**: shows the current exercise, how many of its sets are done, the reps and weight of the last and next set, and the rest countdown, with a tap on the wrist when rest is over. When the phone is locked, its "Rest over" notification reaches the watch instead.

## Cardio

Cardio is planned on the treadmill, bike or rower, whichever the gym has, either as a session on its own or as a finisher after strength work. A session is a warm-up, the main part and a cool-down that fill the minutes chosen; a finisher's length is chosen on its own, separate from the strength session's.

- **Steady**: one effort in heart-rate zone 2. **Intervals**: hard stretches in zone 4 with easy ones between, shorter and with longer recoveries for beginners.
- **Settings**: speed and incline on the treadmill, level and cadence on the bike, damper and pace per 500 m on the rower. They start from the user's experience, then follow how the last session on that machine with that goal felt: a step harder if it was too easy, a step easier if it was too hard.
- **During**: the current segment follows the clock. The user can pause, move on early, or change the settings, which carry on to the later segments of the same kind.

On the iPhone, **Plan cardio** on the Today tab (also on rest days) asks for the machine, steady or intervals, and the minutes, and shows the plan segment by segment. When a strength session's sets are done, the player offers **Add a cardio finisher** next to Finish; starting it saves the strength session first. The cardio player shows the current segment's settings, target zone and countdown, what's next, and the whole plan's progress, with Easier and Harder, Pause and Next segment. Finishing asks how it felt and, optionally, the distance from the machine.

On the watch, cardio shows the segment, what to set on the machine, the target zone with the heart rate, and the time left, with a tap on the wrist at each new segment; Easier, Harder, Pause and Next go to the phone. The phone starts and ends every session: the watch's **Done exercising** hands back to it, and the phone (with a notification, if it's in a pocket) offers a cardio finisher or Finish. Apple Health records cardio on its own as a walk, run, ride or row (treadmill sessions from 7 km/h are runs); a finisher continues the strength workout as a new activity.

The model and planner are in `Packages/SinewKit/Sources/SinewKit/Cardio`, the screens in `Sinew/Features/Cardio` and `SinewWatch/CardioViews.swift`; finished sessions are kept in `TrainingHistory.cardio`.

## Coach chat

The Coach tab is a chat with an AI coach (spec section 3.2). You can tell it about an injury or illness, a broken machine, a short day or a new goal, and ask it about your training. It replies and proposes typed changes, which you confirm or decline one by one. Nothing is saved until you confirm.

| Change | What it does |
|---|---|
| Add or update a condition | Records an injury or illness (region, side, pain 0–10, movements that hurt) in your profile, or updates one. |
| Equipment status | Marks a machine at one of your gyms as out of use (optionally until a date), missing, or back. |
| Today's session | A one-off change for today: less time, lighter, a rest day, or leaving a body region out. |
| Goals | New goals, most important first, and an event you're training for. |

How it stays safe:

- **Red-flag gate first.** Every message is checked against fixed rules (`red-flags.json`) for symptoms such as chest pain, fainting or spreading numbness, on the phone and again on the server, before any AI sees it. A match stops the message and shows advice to seek care.
- **Typed actions only.** The coach can only propose the kinds of change above, through strict tool schemas. The server checks every proposal against your actual conditions, gyms and the equipment catalogue, and the app checks again before saving.
- **Minimal context.** The app sends your goals, open conditions, gyms (names and equipment, never locations) and the recent conversation. No name, email or account ID.

The coach also keeps short notes about you (your schedule, preferences, what works), which it saves and forgets on its own and mentions in its reply. It never notes health details, weight, appearance or anything that identifies you. The notes and the conversation are saved on the phone; you can see and delete the notes in **Profile → What the coach remembers**, and start a new conversation from the Coach tab.

### Running the coach locally

The app needs the backend running. You need Java 25 and Claude API access: run `ant auth login` (Anthropic's CLI) to sign in with your Claude Console account, or set `ANTHROPIC_API_KEY`.

```bash
cp .env.example .env
```

Put a long random token in `.env` as `SINEW_API_TOKEN` (for example from `openssl rand -hex 32`), then start the server:

```bash
cd backend && ./mvnw spring-boot:run
```

The server reads the `.env` at the top of the repository whether it's started from there, from `backend/` or from `backend/target`. Elsewhere, put `.env` in the folder you start it from, or name it with `-Dsinew.env-file=/path/to/.env`.

It listens on `http://127.0.0.1:8787` and logs JSON lines. In the simulator, open **Profile → Coach server** (debug builds only), enter `http://localhost:8787` and the same token, tap **Test connection**, and save. The test checks, step by step, that the app reaches the server, that the server accepts the token, and that the server's Claude key works, and says what to fix when one doesn't. To use a real iPhone, put the server behind HTTPS, for example with `tailscale serve 8787` (reachable only from your own devices) or on a host, and enter that address instead.

### Keeping it running on a Mac

To keep the backend running on a Mac (for example the Mac mini that runs CI), install it as a launchd service from your clone:

```bash
deploy/macos/sinew-backend.sh install
```

It clones `main` into `~/sinew-server` (its own copy, so your branches and CI runs never touch it), copies your `.env` there or makes one with a new token, builds the jar and starts it as a LaunchAgent. It starts when you log in, restarts if it crashes, and logs to `~/Library/Logs/Sinew/backend.log`. After merges to `main`, run `deploy/macos/sinew-backend.sh update`; `status`, `logs`, `restart`, `stop` and `uninstall` do what they say. To have it come back after a reboot or power cut with nobody logging in, turn on automatic login (System Settings → Users & Groups) and "Start up automatically after a power failure".

The script exports `.env` into the server's environment, so an `ANTHROPIC_API_KEY` there reaches the Claude SDK (`./mvnw spring-boot:run` reads `.env` only as Spring settings, so set the key in your shell for that).

The token is a stand-in until accounts with Sign in with Apple exist. Don't put this server on the internet with only the token protecting it.

### Running in Kubernetes

The backend also runs in a Kubernetes cluster, for example a single-machine cluster on the Mac mini. It keeps nothing between requests, so it needs no volume or database. `backend/Dockerfile` builds a small image (a Java 25 JRE, running as a non-root user with a read-only filesystem), and `deploy/k8s` holds the manifests: a namespace, a Deployment with health probes, a ConfigMap and a LoadBalancer Service on port 8787.

On a Mac, the simplest clusters are [OrbStack](https://orbstack.dev) (`brew install orbstack`, then turn on Kubernetes in its settings) and [Colima](https://github.com/abiosoft/colima) with k3s. Images you build are available to the cluster straight away, and a LoadBalancer service is published on the Mac itself. Docker Desktop and Rancher Desktop work the same way; kind, k3d and minikube work too (the script loads the image into them).

With Colima:

```bash
brew install colima docker kubectl
```

```bash
colima start --kubernetes --cpu 2 --memory 4
```

```bash
kubectl config use-context colima
```

With Colima's default Docker runtime, the script builds with Colima's Docker (the `colima` docker context), even if another one such as OrbStack is the current docker context, so k3s sees the image. With `--runtime containerd` it builds straight into k3s's image store with `colima nerdctl`. A profile other than the default has the context `colima-<profile>`. To start Colima at login: `brew services start colima` (default profile only).

With OrbStack:

```bash
kubectl config use-context orbstack
```

```bash
deploy/k8s/sinew-k8s.sh deploy
```

`deploy` builds the image from your checkout (tagged with the commit), creates the `sinew-api` Secret from your `.env`, applies `deploy/k8s`, rolls out the new pod and waits until it's healthy on `http://127.0.0.1:8787`. `secret` updates only the secret (after changing `.env`), `check` checks that the cluster answers and the image can be built for it, `build` only builds the image, and `status`, `logs`, `restart` and `delete` do what they say.

To update everything in one go:

```bash
deploy/k8s/sinew-k8s.sh update
```

`update` fast-forwards the checkout to its upstream and carries on with the pulled copy of the script. It then looks for newer versions of:

- **Homebrew tools**: `colima`, `lima`, `docker` and `kubectl`.
- **k3s**: first the newest patch of the running version, otherwise the next minor version, because Kubernetes upgrades one minor version at a time.
- **Base images**: the Temurin JDK and JRE images the Dockerfile builds from, which pick up Java patch releases.

The base images are always pulled. Upgrading the tools or k3s is offered with a question first. A k3s upgrade restarts Colima, which stops the server for a minute or two. Last, it deploys as `deploy` does and lists what it found. `update --check` only reports what's out of date and changes nothing; `update --yes` applies every upgrade without asking. Local changes to tracked files stop the update, so what's deployed is always a commit.

- **Secrets**: `SINEW_API_TOKEN` and `ANTHROPIC_API_KEY` from `.env`, both required. `ant auth login` can't be used inside a container, so the cluster needs an API key. The secret is created from `.env` through kubectl, never written into the repository.
- **The phone**: as with the launchd service, put HTTPS in front with `tailscale serve --bg 8787` and point the app at the Mac's Tailscale address.
- **One or the other**: the launchd service also uses port 8787. To move an installed launchd service into the cluster, keeping its token and port, run:

  ```bash
  deploy/k8s/migrate-from-launchd.sh check     # what would happen, changes nothing
  deploy/k8s/migrate-from-launchd.sh migrate
  ```

  It builds the image while launchd still serves, then stops launchd, deploys with the secrets from `~/sinew-server/.env` (asking for an Anthropic API key if there's none, since `ant auth login` can't work in the cluster) and waits until the cluster answers. If it doesn't, launchd is started again. `rollback` goes back to launchd. After migrating, don't run `deploy/macos/sinew-backend.sh update`, which reinstalls the launchd service; update with the command `migrate` prints.
- **Grafana**: `deploy` also runs Grafana with the server's metrics, logs and traces next to it. See [Grafana dashboard](#grafana-dashboard).

To build the image without the script: `docker build -f backend/Dockerfile -t sinew-api:dev .` from the repository root.

### Observability

The backend uses OpenTelemetry for traces, metrics and logs:

- **Traces:** a span for every request (for example `POST /v1/coach/messages`), with `Coach.respond` or `PhotoReviewer.review` inside it, and a `chat claude-opus-5-5` span for each call to Claude.
- **Metrics:** request duration and errors (`http.server.request.duration`); `sinew.coach.respond` and `sinew.photos.review`, tagged with how each ended (`reply`, `red_flag`, `refusal`, …); and Claude's call duration and token usage (`gen_ai.client.operation`, `gen_ai.client.token.usage`).
- **Logs:** JSON on the console, with `traceId` and `spanId` on every line.
- **Health:** liveness and readiness at `/actuator/health`.

Messages, notes and photos are never recorded, only fixed values such as outcomes, models and red-flag IDs.

Outside Kubernetes nothing is exported by default. To send everything to an [OpenTelemetry Collector](https://opentelemetry.io/docs/collector/) over OTLP/HTTP, which then forwards it to your observability backend:

```bash
SPRING_PROFILES_ACTIVE=otel OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318 ./mvnw spring-boot:run
```

`DEPLOYMENT_ENVIRONMENT` sets `deployment.environment.name` (default `local`), and `TRACING_SAMPLING_PROBABILITY` sets the share of traces kept (default `1.0`).

To try the dashboard on a laptop, run Grafana's all-in-one image and point the server at it:

```bash
docker run -d --name lgtm -p 3000:3000 -p 4318:4318 grafana/otel-lgtm:0.43.0
```

Then open http://localhost:3000 and import `deploy/k8s/observability/sinew-dashboard.json`.

### Grafana dashboard

In Kubernetes, `deploy/k8s/sinew-k8s.sh deploy` also deploys `deploy/k8s/observability`. That's Grafana's all-in-one [`grafana/otel-lgtm`](https://github.com/grafana/docker-otel-lgtm) image in one pod, with:

- an OpenTelemetry Collector that the server sends to;
- Prometheus for metrics, Tempo for traces and Loki for logs;
- Grafana, with the **Sinew backend** dashboard as its home page.

It uses about 0.5–1 GB of memory and keeps its data on a 10 GiB volume, so it survives restarts.

The dashboard shows:

- **Overview**: requests, server errors, coach and advice response times, Claude tokens and an estimated cost.
- **API**: requests and errors per minute, and p95 response time for each endpoint.
- **Coach, photo reviews and workout advice**: how each ended. For the coach that's reply, red flag or refusal. For workout advice it's advice, retried (the content guard asked Claude again) or refusal. Supportive mode and failures are shown too.
- **Claude**: call times, tokens per minute by type, how calls ended, tokens per call, and a rolling 24-hour cost.
- **Server**: memory, CPU, garbage collection pauses, and warnings and errors logged.
- **Logs and traces**: recent warnings and errors, and the slowest requests. Each request opens its trace, showing every call to Claude inside it.

The cost is an estimate at Claude Opus 5.5 list prices: $4 per million input tokens, $20 output, $0.20 for cache reads and $5 for cache writes. Your invoice is the real number.

To deploy it or check it on its own:

```bash
deploy/k8s/sinew-k8s.sh observability
```

It deploys the stack, then sends the server a few requests. It waits until the server's metrics reach Prometheus and lists what the dashboard has so far, with logs and traces. If the Tailscale CLI is installed, it also publishes Grafana on the tailnet at `https://<your Mac>.<tailnet>.ts.net:8789`. This adds that one port and leaves the server's port as it is.

- **Signing in**: the user is `admin`. The password is `GRAFANA_ADMIN_PASSWORD` from `.env`, or one generated on the first deploy. `deploy/k8s/sinew-k8s.sh grafana-password` shows it. Grafana reads the password only when it first starts. To change it later, set `GRAFANA_ADMIN_PASSWORD` in `.env` and run `deploy/k8s/sinew-k8s.sh grafana-password --reset`.
- **On the Mac**: http://127.0.0.1:3001.
- **Changing the dashboard**: edit `deploy/k8s/observability/sinew-dashboard.json` and deploy again. Grafana reloads it from the file, so changes made in Grafana's editor are replaced. Save a copy under another name to experiment.
- **Turning it off**: remove `SPRING_PROFILES_ACTIVE` and `OTEL_EXPORTER_OTLP_ENDPOINT` from `deploy/k8s/configmap.yaml`, and `kubectl delete namespace observability`.

## Progress photos

The Progress tab runs regular photo check-ins (spec section 3.7).

- **Guided capture**: front, side and back photos. The camera shows a body outline to stand inside, a faint copy of your last photo of the same pose to line up with, and a 5 or 10 second self-timer. You can skip a pose, or pick a photo from your library (which is also how it works in the simulator, which has no camera). Weight and waist are optional, in kg and cm or lb and in depending on your region.
- **Comparison**: any two check-ins, side by side or with a slider, with the time between them and the change in weight and waist.
- **Schedule and reminders**: every 4 weeks by default (2–8). Reminders are off until you turn them on. The notification says only "Time for a progress check-in", in case others can see your lock screen.
- **Privacy**: photos are stored only on the phone, in a folder with complete file protection (unreadable while the phone is locked) that's left out of iCloud and computer backups. Photos are re-encoded when saved, which drops metadata such as location, and they're never added to your photo library. The app shows a blurred cover in the app switcher.

### AI notes on a check-in

On any check-in you can ask for AI notes (spec section 3.7). It's opt-in every time: a consent screen shows exactly which photos are sent, which earlier check-in they're compared with, and how they're handled, and nothing leaves the phone until you tap Send.

- **What's sent**: this check-in's photos, the same poses from an earlier check-in (the latest one at least two weeks before, so there's time for change), your goals, any weight and waist you entered, and optionally your height. Photos are downscaled to 1280 px and re-encoded first. No name, email, account ID or location.
- **On the server**: the photos are held in memory for the request, sent to Claude with vision, and never written to disk or logged. Only the written notes come back, and they're kept with the check-in on the phone. (Anthropic's API handles the request under its own data retention terms.)
- **What the notes say**: specific, encouraging notes on visible changes, area by area, and how they tie to training. If the photos are too different to compare fairly (lighting, pose, distance, clothing), it says so and gives tips instead of guessing.
- **Guardrails**: the prompt forbids body-fat or BMI numbers, comments on looks, weight-loss pressure unless fat loss is your goal, and any medical comment (it flags "see a professional" instead of describing anything). The server then checks every sentence against banned-content rules (`backend/src/photos/guard.ts`); if anything slips through it asks once more, then drops whatever still breaks a rule.
- **Eating-risk screen**: a simple rule set (`EatingRiskScreen`, mirrored on the server) looks for a very low BMI, a low BMI with a fat-loss goal, or losing more than 1.5% of body weight a week. If it finds any, the notes avoid size, weight and food entirely, measurements aren't sent to the AI, a support link is shown (Beat in the UK, Bodywhys in Ireland, the Butterfly Foundation in Australia, otherwise findahelpline.com), and the coach won't set a new fat-loss goal. It's a cautious screen, not a diagnosis.

AI review uses the same server and token as the coach.

## Apple Health

Connect Apple Health under **Profile → Apple Health** (spec section 3.10). Apple asks about each type of data, and Sinew works without any of them.

- **Today** shows steps, active energy, the 7-day step average, and workouts from other apps in the last three days.
- **Readiness**: last night's sleep, resting heart rate and heart rate variability are compared with your own last 30 days, once there's a week of data. A change only counts if it's bigger than your normal day-to-day swing. If two or more are worse than usual, Today suggests going a little lighter. It's a nudge, never a diagnosis.
- **Check-ins** pre-fill your weight from Health if you weighed yourself in the last week, and can save their weight to Health (off by default).
- **Eating-risk screen**: Health weights count alongside check-in weights.
- Sleep recorded by several devices for the same night is counted once.

Health data stays on the phone: it's never sent to the Sinew server or the AI. The baselines, readiness rules and sleep merging are plain code in SinewKit (`Health/`), tested on Linux; the app reads Health through a protocol, so its tests use a fake.

Not built yet: saving Sinew sessions logged on the iPhone as workouts, which needs session logging. Workouts started on the watch are saved already (below).

To use it on a real iPhone, the HealthKit capability must be allowed for your Apple team, which happens automatically with automatic signing. The simulator has the Health app too, so you can add sample data there.

## Apple Watch

The watch app (`SinewWatch/`) is installed with the iPhone app (spec section 3.10).

- **Start a strength workout** on the watch. It shows the time (not counting pauses), live heart rate and active energy, with pause, resume and end on the page above.
- **Rest timer** on the page below: 1:00, 1:30, 2:00 or 3:00, with ±15 s while it runs. The watch taps your wrist when rest is over, even with the screen down.
- **Saved to Apple Health** when you end it, with its heart rate and energy, so it appears in Fitness and counts towards your rings, as Apple's Workout app does. The iPhone app doesn't count these as "workouts from other apps".
- **Home screen**: today's steps and your latest heart rate, read from Health. The watch already measures these all day; Sinew doesn't run its own measurement.
- **Heart-rate zones**: "Zone 3" under the heart rate, from the age you gave on the iPhone. Effort only, never a warning.
- **Reps in reserve**: after Complete, tap "Reps left" during the rest (or on the exercise list after an exercise's last set), turn the Digital Crown and tap Done. A set much too easy or hard moves the next sets' weight by one increment. The iPhone has the same choice next to the set just done.
- **Out of reach**: changes made on the watch while the iPhone is away are kept and reach it in order when it's back ("Saved here. Waiting for your iPhone").
- **Crash recovery**: if the watch app quits mid-workout, watchOS relaunches it and the workout carries on.
- **Complication** (`SinewWatchWidgets/`): today's session ("Full body · 6 exercises", "In progress", "Done" or "Rest day") and steps, in rectangular, circular, corner and inline styles. It shares the plan and the last step count with the watch app through the app group `group.com.chelin1974.sinew`, and reads steps from Health itself.

The rest timer, formatting, workout summary and heart-rate zones are plain code in SinewKit (`Workout/`), tested on Linux. CI builds the watch app for the watch simulator; heart rate, energy and ring credit need a real watch.

Sensors, ring credit, the complication and crash recovery need a real iPhone and Apple Watch to check.

## Progression engine

`Packages/SinewKit/Sources/SinewKit/Engine` decides *how much*: sets, reps, effort (reps in reserve), rest and load, using the rules in spec section 4. It is plain, deterministic code with no AI, so every rule is unit-tested.

- Starting doses by goal, role, training age and age (older adults start lower and rest longer).
- Double progression with equipment-specific load jumps; bodyweight work moves to harder variations.
- Load changes between sets when a set is far too easy or too hard.
- Readiness adjustments, deloads every 4–6 weeks (sooner if readiness drops), reduced loads after a break, and plateau detection.
- Pain monitoring for rehab: progress, continue, regress or stop.
- Safety boundaries that nothing can override: no loading an acute region except with its rehab exercises, joint-load limits and reduced volume for recovering regions, never raising load and sets in the same week, and nothing prescribed while training is paused.

## Exercise library

The AI planner may only choose exercises from the curated library (spec section 6.4). Each exercise has a short summary of how to do it, the muscles and muscle groups it targets, required equipment, difficulty, how much it loads each joint, easier and harder variations, coaching cues, common mistakes and, for therapeutic exercises, the body region, rehab stage and a default dose.

The library is checked when it loads: unknown equipment, broken links between exercises, or missing summaries or cues make the tests fail.

All content is marked `draft`. **Rehab content must be reviewed by a licensed physiotherapist before launch.**

### How-to animations

Every exercise has a looping stick-figure animation on the iPhone, shown from the "How to" button on a planned exercise and during a session. The muscles it works are drawn in colour on the figure, and the screen lists the cues, common mistakes and easier or harder variations. On the watch, each exercise shows its first cue and target muscles.

The animations are written in `tools/motions/motions.py` as a few key poses per exercise; inverse kinematics keeps hands and feet on the floor, bar or handle. The script checks that knees and elbows bend the right way, nothing goes through the floor and fixed points stay put, then writes `Packages/SinewKit/Sources/SinewKit/Resources/motions.json` and the samples that the Swift tests compare against. After changing a motion, run:

```bash
python3 tools/motions/motions.py --preview /tmp/motions.html
```

and open the preview to watch every animation (add `#frames` to the URL for key-frame strips).

## Gym recognition

When a saved gym has a location, Sinew checks where you are when you open the app and picks that gym for today's session.

- Permission is "While using the app" only. Sinew asks only once you've saved a gym's location.
- A gym matches within its radius (150 m by default), with a small allowance for GPS inaccuracy. Readings worse than 200 m are ignored.
- If two saved gyms are too close to tell apart, or nothing matches, Sinew asks, with your last-used gym preselected.
- Gym locations are stored only on the phone.

> Sinew is a fitness app, not a medical device. It does not diagnose or treat injuries or illnesses.
