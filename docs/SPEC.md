# Sinew: Product and Technical Spec

Status: draft v0.1
Platform: native iOS (Swift and SwiftUI), iOS 17 and later

---

## 1. Vision

Sinew is a personal trainer and rehab coach in your pocket. It learns who you are, what you want, what your body can and can't do right now, and what equipment you actually have. Then it writes training that fits, and it keeps adjusting as you train.

### Product principles

1. **Personal, not generic.** Every plan comes from the user's own profile, history and feedback, never from a template with a name swapped in.
2. **Safe by design.** Hard safety rules live in code, not just in a prompt. The AI works inside those rules and cannot override them.
3. **Fits the real world.** Plans use the equipment in the gym the user is standing in today. A missing machine never blocks a session.
4. **Explains itself.** Every recommendation comes with a short "why", so users learn and trust the plan.
5. **Private by default.** Health data and body photos are some of the most sensitive data a person has, and Sinew treats them that way.

### Non-goals (for v1)

- Diagnosing or treating medical conditions. Sinew is not a medical device and says so.
- Nutrition planning. Nutrition may come later; v1 only gives general guidance.
- Social features, leaderboards or sharing.
- Android or web. The backend is platform-neutral so these can come later.
- Users under 18.

---

## 2. Target users

| Persona | What they need from Sinew |
|---|---|
| **Returning lifter** (35, used to train, desk job, sore lower back) | A plan that rebuilds strength without aggravating the back, plus back-care work. |
| **Beginner** (24, new gym membership, intimidated) | Clear, simple sessions with machines they can find, and confidence that the plan makes sense. |
| **Busy multi-gym user** (41, office gym on weekdays, big gym on weekends, hotel gyms when travelling) | Sessions that switch to whichever gym they're in, without re-planning by hand. |
| **Older adult** (62, wants to stay strong and mobile, mild knee osteoarthritis) | Age-appropriate volume and recovery, joint-friendly exercise choices, balance and power work. |
| **Rehab-focused user** (29, ankle sprain 3 weeks ago) | A gradual return to training, with therapeutic exercises that progress as the ankle recovers. |

---

## 3. Core features

### 3.1 Onboarding and profile

A short, conversational onboarding (about 5 minutes) that builds the **user profile**. It's split into small steps and can be finished later.

Collected:

- **Basics**: age (18 or over, checked), sex (used only for training and recovery defaults, optional), height, weight (optional), and preferred units.
- **Goals**: a primary goal and up to two secondary goals, chosen from:
  - strength
  - muscle gain
  - fat loss
  - endurance
  - mobility and flexibility
  - general health
  - return from injury
  - sport-specific (free text)
- **Experience**: training age (years of consistent training) and confidence with the main lifts. Optional quick self-tests (push-ups, a bodyweight squat, a plank hold) to calibrate.
- **Schedule**: days per week, session length, preferred days.
- **Health screen**: a short readiness questionnaire modelled on the PAR-Q+, plus free-text "tell me about any injuries, illnesses, surgeries or conditions". See 3.3.
- **Preferences**: exercises they like or hate, and preferred training styles (free weights, machines, bodyweight, classes).
- **Gyms**: at least one training location. See 3.4.

The profile is always editable. The user can also just tell the coach in chat ("I've started running twice a week"), and the AI proposes the matching profile change for the user to confirm.

### 3.2 AI coach chat

A chat with the coach, available at any time. The user can:

- report injuries, pain, illness, poor sleep or stress ("my left shoulder hurts when I press overhead")
- ask questions ("why am I doing Romanian deadlifts?")
- change constraints ("I only have 30 minutes today", "the cable machine is broken")
- change goals ("I have a hike in 8 weeks")

The coach turns these messages into **structured updates**: a new or changed health condition, an equipment change, a goal change, or a one-off session change. The user confirms each update before it is saved, and the plan regenerates from the new state. The chat isn't a free-for-all: what the coach can change is limited to these typed actions (see section 6.3).

### 3.3 Injuries, illnesses and therapeutic exercise

Every reported issue becomes a **health condition** record:

| Field | Example |
|---|---|
| Body region | left shoulder |
| Type | injury, chronic condition, illness, post-surgery, pregnancy or postpartum, other |
| Description (user's words) | "pinching at the front when pressing overhead" |
| Onset | 2026-11-20 |
| Severity (0–10 pain scale) | 4 |
| Aggravating movements | overhead press, dips |
| Medical clearance | unknown / cleared by a professional / under care |
| Status | acute, recovering, resolved |

How the plan adapts:

1. **Avoid or modify.** Exercises whose movement pattern loads the affected region beyond tolerance are swapped or modified: smaller range of motion, lighter load, tempo work, or a different angle. For example, a landmine press replaces an overhead press.
2. **Add therapeutic work.** Each session gets a short block (5–15 minutes) of rehab exercises for that region, chosen from a curated rehab library: isometrics, then controlled range-of-motion work, then progressive loading.
3. **Monitor pain.** After each rehab or affected exercise, the user rates pain from 0 to 10. Sinew uses the pain-monitoring model common in physiotherapy:
   - Pain of 3/10 or less during exercise, settling by the next morning: carry on, and progress when it stays low.
   - Pain of 4–5/10, or worse the next day: regress (less load or range) and hold.
   - Pain above 5/10, or sharp or worsening pain: stop that exercise and suggest seeing a professional.
4. **Return to training.** As pain and function improve, the condition moves from acute to recovering to resolved, and normal exercises come back gradually.

**Illness.** Sinew uses the "neck check" rule of thumb. Mild symptoms above the neck (a stuffy nose) allow light training at reduced volume. Symptoms below the neck (fever, chest congestion, body aches, stomach illness) mean rest, and Sinew pauses the plan. On return, volume ramps back up over a few sessions.

**Red flags (hard stop).** Some symptoms stop training at once and show an advice screen to seek medical care. Examples:

- chest pain or pressure
- fainting or near-fainting
- unexplained shortness of breath
- numbness or tingling that spreads, or weakness in a limb
- loss of bladder or bowel control
- severe swelling or deformity after a fall
- fever with exercise intolerance
- surgery in the last 6 weeks without clearance
- palpitations or an irregular heartbeat
- thoughts of self-harm (shows crisis advice instead)

The check runs in deterministic code on every health input, before any AI step (see section 5). The rules are a shared file (`red-flags.json`) that the app and the backend both load, with shared test cases. They err on the side of caution, so a message that only mentions a symptom in passing can be stopped too: the advice screen says so, and the user can rephrase. A stopped message is never sent to the AI. Pregnancy and some chronic conditions (heart disease, uncontrolled blood pressure, diabetes on insulin) ask for confirmation of medical clearance and then use conservative defaults.

### 3.4 Gyms and equipment

- A user can set up **several gyms**, for example "Office gym", "Main gym" and "Home". Each has a name, an optional location (used to suggest the right gym on arrival, with permission), and an **equipment inventory**.
- Setup is fast: choose a preset ("Commercial gym", "Hotel gym", "Home with dumbbells", "Bodyweight only"), then remove what's missing or add extras.
- Equipment items come from a catalogue: barbell, squat rack, adjustable bench, dumbbells (with weight range), cable stack, leg press, Smith machine, lat pulldown, rowing machine, kettlebells, resistance bands, pull-up bar, and so on.
- Each item can be:
  - **available**
  - **temporarily unavailable**, for example "out of order" or "busy right now", with an optional expiry date
  - **not in this gym**
- **During a session**, the user can tap "Machine not available" on any exercise. Sinew immediately suggests 2–3 substitutes that:
  - train the same movement pattern and muscles
  - use available equipment
  - respect current health conditions
  - keep the session's intended training stimulus (for example, a heavy compound lift is replaced with another heavy compound lift)

  The user can choose to remember this for the gym ("never has a leg press") or just for today.
- A session belongs to the gym the user chooses (or the one detected on arrival). The weekly plan stays the same; only exercise choice changes between gyms. Progress is tracked per movement pattern, so it carries over between, for example, barbell and dumbbell versions.

### 3.5 Training plan generation

The **plan generator** produces a training block (usually 4–6 weeks) made up of weekly sessions. Sections 4 and 6 describe how it works. Each session lists:

- **Warm-up**: general, then movement-specific, adjusted for age and conditions.
- **Main work**: exercises, each with sets, a rep target, a load or effort target (RIR, reps in reserve), rest time and tempo where relevant.
- **Therapeutic and accessory block**: rehab and prehab work.
- **Cooldown and mobility.**
- **Why this session**: a short explanation.

Each exercise has a demo (video or animation), coaching cues, and common mistakes, all from the curated library.

**Before a session**, the app asks two questions, with its recommendation already picked so one tap is enough:

1. **What are you training?** Full body, upper body, legs, push, pull, arms and shoulders, or core. Sinew recommends the focus whose muscles are most recovered: each muscle group needs about 48 hours after hard work, a leg-heavy workout from another app (a run or ride of 20 minutes or more) counts as leg work, and people training fewer than about 3–4 times a week are steered to full body, others to a split. If everything was trained in the last day, it suggests core.
2. **How long do you have?** 20, 30, 45, 60, 75 or 90 minutes. Sinew recommends the length the user's recent sessions usually take (45 minutes for beginners and 60 for others to begin with), shorter when Apple Health suggests an easier day (section 3.10) or the coach has a time limit for today.

Each recommendation comes with its reasons in plain words ("Legs and glutes last trained 3 days ago"). The plan then shows every set with its target: warm-up sets first for heavy lifts, then the working sets with the weight from the user's progress (section 4). Sets are fitted to the time (4.1) and to the week's volume per muscle group.

### 3.6 Session logging and adaptation

- **Readiness check before each session** (10 seconds): sleep, energy, soreness, stress, and pain in any active condition. Optionally, it reads sleep and resting heart rate from Apple Health.
- **Logging**: weight, reps and RIR (how many more reps they could have done) per set, with big buttons, the previous session's numbers pre-filled, and a rest timer.
- **Adapting within a session**: if logged reps or RIR are far from target, Sinew adjusts the load for the remaining sets.
- **Adapting between sessions**: the progression engine (section 4) updates loads and volume from logged performance, readiness trends and pain reports.
- Apple Watch: see section 3.10.

### 3.7 Progress photos

- **Cadence**: default every 4 weeks, which the user can change to 2–8 weeks. A reminder notification goes out when a check-in is due.
- **Guided capture**: front, side and back poses, with an on-screen outline overlay and tips on lighting and distance so photos are comparable. Optional measurements (weight, waist).
- **Comparison view**: side-by-side and slider comparison between any two check-ins.
- **AI review (opt-in)**: a vision model compares the latest set with earlier ones and gives encouraging, specific, non-judgemental notes on visible changes (for example "more definition through the shoulders"). The notes connect to the plan: "upper back has developed well; keeping the current pulling volume". Guardrails:
  - No numeric body-fat estimates, no comments on attractiveness, no weight-loss pressure unless it's the user's stated goal.
  - If the photos are unclear (bad lighting, different poses), it says so and doesn't guess.
  - It never comments on anything medical it sees; it suggests a professional instead.
  - Users who show signs of disordered-eating risk (for example, very low reported weight together with an aggressive fat-loss goal) get softer messaging and a support link, and Sinew won't set a fat-loss focus.
- **Privacy**: see section 8. Photos stay on the device by default. Only check-ins the user explicitly sends for AI review are uploaded, and those are deleted from the server after analysis.

### 3.8 Progress dashboard

- Strength trend per movement pattern, using estimated 1RM (one-rep max), only for patterns trained heavy enough to be meaningful.
- Weekly volume per muscle group compared with target.
- Consistency (sessions done compared with planned).
- Condition timeline: pain trends per active injury.
- Photo check-in timeline.

### 3.9 Notifications

- Session reminders on planned days.
- Photo check-in due.
- "How's the shoulder?" follow-ups for active conditions every few days.
- No streak shaming. Missed sessions are rescheduled, not punished.

### 3.10 Apple Health, Fitness and Apple Watch

**Apple Health (HealthKit), opt-in.** Permission is asked per data type, when a feature first needs it, and Sinew works fully without it.

| | Data | Used for |
|---|---|---|
| Read | Steps, active energy, heart rate | Dashboard: daily activity alongside training. |
| Read | Resting heart rate, heart rate variability, sleep | Readiness: compared with the user's own 30-day baseline, never with population norms. Pre-fills the readiness check (section 3.6) instead of replacing it. |
| Read | Workouts from other apps (runs, rides, classes) | The progression engine counts them as training load, so a hard run the day before lowers leg volume. |
| Read | Body weight | Pre-fills check-in measurements, and feeds the eating-risk screen (section 3.7) when there's no recent check-in. |
| Write | Sinew sessions as strength workouts, with duration, active energy and average heart rate | Shows up in Apple Health and the **Fitness app**, and counts towards the Activity rings. |
| Write | Body weight from check-ins (a separate opt-in) | Keeps Health up to date. |

**Apple Watch companion app.**

- **During a session**: the watch runs the same session as the iPhone, in the same three steps: today's exercises (titled by what the session trains, e.g. Full body or Push) with live heart rate and active energy; an exercise's sets as a grid of reps and weights, adjusted with the Digital Crown, and one Complete button; then the rest countdown, with a haptic tap when it's over and the next set up. After an exercise's last set it goes back to the list. The phone owns the session: the watch sends each change to it and shows the change straight away until the phone confirms it. When the phone is out of reach, changes wait on the watch and reach the phone in order once it's back. If the watch app quits or crashes mid-session, watchOS relaunches it and the workout carries on. Opening an exercise starts a HealthKit workout on the watch for heart rate and calories; finishing the session ends it.
- **Logging from the wrist**: reps and RIR with the Digital Crown, confirmed with one tap. RIR is given for the set just completed, during the rest that follows (or on the phone, until the next Complete); a set much too easy or too hard moves the exercise's next sets by one increment.
- **The workout is saved by the watch** with heart rate and energy, so it closes the rings and appears in Fitness, exactly as Apple's own Workout app does.
- **All-day steps and heart rate**: the watch already measures these and saves them to Apple Health. Sinew reads them from Health rather than running its own background measurement, which would drain the battery. A watch face complication shows today's planned session (or that it's done, or a rest day) and steps.
- **No medical alerts.** Sinew doesn't warn about heart rate; Apple's own high and low heart rate notifications do that. In a session, heart rate is shown as effort only (for example "zone 3"), with zones from an age estimate (the age the user gave on the phone).

**Privacy.** Health data stays on the phone and the watch. It's never sent to the Sinew server or the AI, except that the coach may get a coarse readiness summary (for example "slept less than usual") when the user turns that on. Follows Apple's HealthKit rules (section 8).

**Engineering.**

- HealthKit sits behind a protocol so the app's tests use a fake, and SinewKit holds the baseline and training-load logic as plain, Linux-tested code.
- A watchOS target in `project.yml`, sharing SinewKit. CI builds it for the watch simulator; its logic lives in SinewKit, which is tested on Linux.
- Sensors, mirroring and ring credit only work on real devices, so each release is checked on an iPhone and an Apple Watch.

---

## 4. Personalisation engine: sets, reps and progression

Sets, reps and loads are decided by a **two-part system**:

1. **The AI planner** (an LLM) decides *what* to do: which exercises from the library, in what order, with what emphasis. It does this from the whole user context, including the messy parts such as free-text injuries, preferences and goals.
2. **The deterministic progression engine** (plain code) decides *how much*: sets, rep ranges, effort targets, load progression and deloads. It uses evidence-based rules and the user's logged data.

This split makes training doses predictable, testable and safe, while the AI handles judgement and language. The AI can *propose* changes to the dose (for example "reduce leg volume this week because of the hike"), but the engine checks every proposal against hard limits before using it.

### 4.1 Starting dose

**Rep ranges by goal** (main lifts / accessories):

| Goal | Main lifts | Accessories | Target RIR |
|---|---|---|---|
| Strength | 3–6 | 6–12 | 1–3 |
| Muscle gain | 6–12 | 8–20 | 0–3 |
| Fat loss / general health | 6–12 | 10–20 | 1–3 |
| Endurance | 12–20 | 15–25 | 1–3 |
| Rehab (affected region) | per rehab protocol: isometric holds, then 10–15 controlled reps | | pain ≤ 3/10 |

**Weekly hard sets per muscle group** (starting points):

| Training age | Sets per muscle per week |
|---|---|
| Beginner (< 1 year) | 6–10 |
| Intermediate (1–3 years) | 10–14 |
| Advanced (3+ years) | 12–20 |

**Changes from the starting dose:**

- **Age 50 and over**: start at the lower end of volume, use longer warm-ups, allow more recovery between sessions hitting the same muscles, and include power work (moving moderate loads quickly) and balance work. Progression is not capped by age, only by the user's response to training.
- **Age 65 and over**: add a dedicated balance and fall-prevention block, and prefer stable, supported variations at first.
- **Active conditions**: volume for the affected region starts at 50–70% of normal, or is replaced by rehab work.
- **Poor readiness** (low sleep, high stress or soreness): that session's volume is cut by 20–30%, or RIR targets go up by 1–2.
- **Session time limit**: the engine trims accessories first (keeping at least two exercises), then sets, and never removes the warm-up. Spare time adds sets, main lifts first, then for the muscles with the fewest sets this week, up to two more than the starting dose (at most 5 for a main lift, 4 for an accessory).
- **Weekly volume**: an exercise for a muscle group already at the top of its weekly range (table above, counting the last 7 days) gets one set fewer, and spare time never adds sets to it.
- **Warm-up sets** come before each main lift with a weight, and don't count towards progression. The first lift for a muscle group ramps up: 40%, 60% and 80% of the working weight for 8, 5 and 3 reps when the top of the rep range is 6 or fewer, otherwise 50% and 75% for 8 and 4. A later lift for muscles that are already warm gets one set at 60% for 5. Weights round down to the exercise's increment and never go below the empty bar; a working weight within two increments of the bar needs none. While an exercise is still being calibrated, there's one light warm-up set at about half the expected weight. Rest after a warm-up is 60 seconds.

**Starting loads** are estimated from the user's self-reported experience and the first one or two sessions, which are set at a conservative RIR of 3–4 to calibrate. Nobody is asked to test a 1-rep max.

### 4.2 Progression

- **Double progression**: work within the rep range; when every set reaches the top of the range at the target RIR, increase the load by the smallest sensible jump (for example 2.5 kg for lower-body barbell lifts, 1–2 kg for dumbbells) and drop back to the bottom of the range.
- **Volume**: if a muscle group is progressing and recovery markers are good, add a set per week, up to the cap for the user's training age.
- **Plateaus**: no progress on a movement for 3 or more sessions triggers a variation swap or a rep-range change.
- **Deloads**: every 4–6 weeks, or sooner if readiness trends down for a week, cut volume by about 40–50% for one week.
- **After a break**: the engine scales returning loads down by how long the user was away (for example, 1–2 weeks off: -10%; 4 or more weeks off: -20–30%, then rebuild).

### 4.3 Engine boundaries (non-negotiable)

- Never prescribe exercises that load a region whose condition is acute, unless the exercise is from the rehab library for that region.
- Never increase load and volume together in the same week for the same movement.
- Never exceed the volume cap for the user's training age.
- Never schedule high-intensity sessions while the plan is paused for illness, or after a red flag.

---

## 5. Safety model

Safety works in three layers:

1. **Deterministic gate (before the AI).** Every health input (onboarding answers, chat messages and pain reports) goes through a rules-based red-flag check: keyword and symptom patterns plus structured answers. A hit stops training and shows a care-seeking screen. This runs in the backend before any model call, and again in the app offline.
2. **Constrained AI.** The model can only pick exercises from the curated library, by ID, and returns structured output that the backend checks against the schema and the engine boundaries (section 4.3). Anything invalid is rejected and regenerated, or replaced by a safe default.
3. **Safe defaults when unsure.** If the AI is unavailable or returns something invalid, Sinew falls back to a rules-based plan built from templates by the progression engine. Users can always train.

The AI's system prompt also tells it to escalate (suggest seeing a professional) when in doubt. The prompt is a second line of defence, not the main one.

**Disclaimers and consent**: onboarding shows a clear "not medical advice" statement and asks for explicit consent to processing health data. Sinew suggests professional input for any post-surgical, cardiac, pregnancy-related or severe condition.

---

## 6. Architecture

```
┌──────────────────────────┐        HTTPS (JWT)        ┌──────────────────────────────┐
│ iOS app (SwiftUI)        │ ────────────────────────▶ │ Sinew API (Java/Spring Boot) │
│ • SwiftData local store  │                           │ • Auth (Sign in with Apple)  │
│ • Offline session logging│ ◀──────────────────────── │ • Red-flag gate              │
│ • Camera + photo vault   │                           │ • Progression engine         │
│ • HealthKit (opt-in)     │                           │ • AI orchestration           │
│ • Offline red-flag check │                           │ • Postgres                   │
└──────────────────────────┘                           └──────────────┬───────────────┘
                                                                      │
                                                                      ▼
                                                        ┌──────────────────────────┐
                                                        │ Claude API               │
                                                        │ (planning, chat, photos) │
                                                        └──────────────────────────┘
```

### 6.1 iOS app

- **Swift 6, SwiftUI, iOS 17+**, with SwiftData for local persistence. The app is offline-first for logging: sessions can be done and logged without a connection, and sync when back online.
- **Sign in with Apple** for accounts.
- **HealthKit** (opt-in): read sleep, resting heart rate, HRV and body weight; write completed workouts.
- **Camera**: AVFoundation capture with a pose-outline overlay. Photos are stored in an encrypted local vault using iOS Data Protection (`completeUnlessOpen` or stricter), and are excluded from the shared photo library.
- **Location** (opt-in, "when in use"): suggests which gym you're at.
- **Exercise media**: bundled or CDN-hosted demo videos.
- The app never holds AI provider credentials. All AI calls go through the Sinew API.

### 6.2 Backend

- **Java 25 and Spring Boot 4.2**, on virtual threads, using the official Anthropic Java SDK (`com.anthropic:anthropic-java`).
- **Contract first**: the API is defined in `contract/openapi.yaml`. The backend's Spring interfaces and models and the app's API client are generated from it.
- **Postgres** for user data, plans, logs and conditions. Photos sent for AI review are analysed in memory and never stored on the server, so no object storage is needed for them.
- Modules:
  - `auth`: verifies Sign in with Apple tokens and issues session JWTs.
  - `safety`: the red-flag gate and the engine boundaries.
  - `engine`: the deterministic progression engine (pure functions, thoroughly unit-tested).
  - `ai`: prompt building, Claude calls, schema validation and retries.
  - `library`: the exercise and rehab library, plus the equipment catalogue.
- Hosting is an open question (section 11).

### 6.3 AI layer

**Model**: Claude Opus 5.5 (`claude-opus-5-5`) for all AI features in v1. Sending some routes to a cheaper model (for example, chat parsing) is something to decide after measuring quality.

| AI task | Input | Output | Notes |
|---|---|---|---|
| **Plan generation** | profile, goals, conditions, gym inventory, recent logs, engine dose limits, exercise library subset | structured `TrainingBlock` JSON (exercise IDs, ordering, emphasis, rationale) | Structured outputs (`output_config.format`) with a JSON schema; streamed; effort `high`. |
| **Coach chat** | conversation, user state summary | reply text + typed actions (`add_condition`, `update_condition`, `set_equipment_status`, `adjust_session`, `update_goal`) | Tool use with `strict: true` schemas. Actions need user confirmation before they're applied. |
| **Exercise substitution** | current exercise, available equipment, conditions, candidate list pre-filtered by the engine | ranked 2–3 substitutes with reasons | Low latency matters; effort `low`. Falls back to engine ranking if slow. |
| **Photo review** | current and earlier check-in images, goal, training summary | supportive, structured notes | Vision input; strict guardrails in the prompt; output checked for banned content (numbers for body fat, appearance judgements). |
| **Condition intake** | the user's free-text description | structured `HealthCondition` draft | Runs after the deterministic red-flag gate. |

**Implementation rules:**

- Use **structured outputs or strict tool schemas** for everything machine-readable, and validate every response again on the server.
- **Refusal handling**: check `stop_reason` on every response, and turn on the API's server-side refusal fallbacks so a declined request is retried on a fallback model automatically.
- **Prompt caching**: the system prompt and the exercise library slice go first and stay stable, so repeat calls are cheaper and faster.
- **Thinking**: adaptive thinking (the default on Opus 5.5), with effort set explicitly per route.
- **No training on user data**; send the minimum context the task needs, with no names, emails or other identifiers.
- **Evals**: a test set of synthetic user profiles (including tricky injury cases) with expected properties, for example "no overhead pressing with an acute shoulder impingement". Run on every prompt change.

### 6.4 Exercise library

The AI never invents exercises. The curated library is the single source of truth. Each entry has:

- ID, name and aliases
- movement pattern: squat, hinge, lunge, horizontal push, vertical push, horizontal pull, vertical pull, carry, core anti-extension or anti-rotation, isolation, mobility, or rehab
- primary and secondary muscles
- required equipment (with alternatives)
- difficulty level
- **joint stress profile**: which regions it loads and how much (for example shoulder: high for an overhead press). The engine uses this to filter exercises for conditions.
- contraindications
- regressions and progressions (linked IDs)
- demo media, cues and common mistakes
- for rehab exercises: target region, stage (isometric, range of motion, loading, return to sport) and pain rules

v1 target: about 250 exercises, plus about 80 rehab exercises covering the most common problem areas (low back, knee, shoulder, ankle, hip, neck, elbow and wrist). Rehab content should be reviewed by a licensed physiotherapist before launch.

---

## 7. Data model (first pass)

```
User              id, created_at, birth_year, sex?, height_cm, units, training_age, consent_flags
Goal              id, user_id, type, priority, target?, target_date?, active
HealthCondition   id, user_id, region, kind, description, onset, severity, aggravators[], clearance, status, updated_at
PainReport        id, condition_id, session_id?, exercise_id?, score_0_10, timing(during|next_day), created_at
Gym               id, user_id, name, location?, preset
GymEquipment      gym_id, equipment_id, status(available|temp_unavailable|absent), until?, note?
Exercise          id, name, pattern, muscles[], equipment[], joint_stress{}, contraindications[], regressions[], progressions[], media
TrainingBlock     id, user_id, start_date, weeks, goal_snapshot, rationale, generated_by(ai|fallback)
PlannedSession    id, block_id, week, day, focus, items[]
PlannedItem       id, session_id, exercise_id, order, sets, rep_min, rep_max, target_rir, rest_s, tempo?, role(main|accessory|rehab|warmup|cooldown)
SessionLog        id, user_id, planned_session_id?, gym_id, started_at, readiness{}, notes
SetLog            id, session_log_id, exercise_id, set_no, load_kg, reps, rir, pain?
Substitution      id, session_log_id, from_exercise_id, to_exercise_id, reason, scope(today|gym)
PhotoCheckIn      id, user_id, taken_at, local_ref, uploaded(bool), measurements{}, ai_notes?
ChatMessage       id, user_id, role, content, actions[], created_at
```

---

## 8. Privacy and compliance

- **Data minimisation**: collect only what the training actually uses. Birth year instead of full date of birth.
- **Health data** is special-category data under GDPR. That means explicit consent, a clear privacy policy, data export, and full account deletion that also deletes server data and any uploaded photos.
- **Photos** stay on the device by default and are encrypted at rest. Uploads for AI review are opt-in per check-in, sent over TLS, analysed in memory, and never stored or logged on the server; only the written notes are kept, on the phone.
- **HealthKit**: follow Apple's rules; HealthKit data is never used for advertising and is never sold.
- **App Store**: health and fitness apps get extra review; include the medical disclaimer, and avoid claims of diagnosing or treating.
- **Security**: encryption at rest and in transit, least-privilege access, no health data in logs, and secrets in a managed secret store.

---

## 9. Roadmap

### Phase 0: Foundations (this PR and next)
- Spec (this document), repository structure, CI.
- Exercise library schema, plus a first set of about 60 exercises and 20 rehab exercises to develop against.

### Phase 1: MVP (core loop)
- Onboarding, profile, single gym with an equipment inventory.
- Plan generation (AI planner and progression engine) with the rules-based fallback.
- Session player: logging, rest timer, "machine not available" swaps.
- Basic injury handling: add a condition, avoid and modify exercises, rehab block, pain monitoring.
- Red-flag gate.

### Phase 2: Adaptive coach
- Coach chat with typed actions.
- Multiple gyms, location-based gym suggestion.
- Readiness check-ins.
- Illness pause and gradual return.
- Progress dashboard.

### Phase 3: Progress photos
- Guided capture, encrypted vault, comparisons, reminders.
- Opt-in AI photo review.

### Phase 4: Apple Health and Apple Watch (next)
- HealthKit: read steps, heart rate, resting heart rate, HRV, sleep, body weight and other workouts; write Sinew sessions and check-in weight. Section 3.10.
- Readiness baselines and dashboard activity from Health.
- Apple Watch app: workout sessions with live heart rate, rest timer and saving to Health and Fitness; running the phone's session from the watch, heart-rate zones, a complication and workout recovery (done).
- Logging sets from the wrist, with reps, weight and RIR (done).

### Phase 5: Polish and expansion
- Widgets and Live Activities for the current session.
- A bigger library and professional review of rehab content.
- Nutrition guidance (exploratory).

---

## 10. Success metrics

- **Activation**: finishes onboarding and logs a first session within 7 days.
- **Retention**: share of users still training in weeks 4 and 12.
- **Plan adherence**: sessions completed compared with planned.
- **Progress**: share of users with a rising strength trend on their main patterns by week 8.
- **Safety**: no plans generated that break the engine boundaries (measured by eval runs and production checks); pain-trend improvement for users with active conditions.
- **Trust**: "the plan fits me" rating after each training block.

---

## 11. Open questions

1. **Backend hosting**: a managed platform (for example Fly.io, Render or AWS App Runner) or serverless? It affects cost and where data is stored (EU data residency for GDPR?).
2. **Business model**: subscription, freemium with paid AI features, or a one-time purchase? AI costs per user make a subscription the likely fit.
3. **Professional review**: partner with a physiotherapist or strength coach to review the rehab library and the safety rules?
4. **Exercise media**: film our own videos, license a library, or use 3D animation?
5. **Cheaper AI routes**: after the evals exist, test whether a cheaper model is good enough for chat parsing and substitutions.
6. **Coach personality**: one coach voice, or let users choose a style (supportive, direct, technical)?
