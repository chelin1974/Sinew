# Sinew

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

```bash
open Sinew.xcodeproj
```

To run on a real iPhone, choose your team under **Signing & Capabilities** (or set `DEVELOPMENT_TEAM` in `project.yml`).

## Project layout

| Path | What it is |
|---|---|
| `project.yml` | XcodeGen spec: targets, settings, schemes |
| `Sinew/App` | App entry point, tab navigation and shared app state (`AppModel`) |
| `Sinew/Features` | One folder per feature: Today, Plan, Coach, Progress, Profile, Gyms |
| `Sinew/Services` | Device services: saved gyms (`GymStore`) and location (`LocationService`) |
| `Sinew/Resources` | Asset catalog (app icon, accent colour) |
| `SinewTests` | App unit tests |
| `Packages/SinewKit` | Platform-neutral domain models and logic (goals, gyms, conditions; later the progression engine and safety rules). Builds and tests on macOS and Linux. |
| `Packages/SinewKit/Sources/SinewKit/Resources` | The curated exercise library as JSON: `equipment.json` (catalogue and gym presets), `exercises.json` (main exercises) and `rehab.json` (therapeutic exercises). |

## Tests

- App: run the **Sinew** scheme's tests in Xcode (⌘U).
- Domain package, without Xcode:

```bash
cd Packages/SinewKit && swift test
```

CI runs both on every pull request.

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

## Gym recognition

When a saved gym has a location, Sinew checks where you are when you open the app and picks that gym for today's session.

- Permission is "While using the app" only. Sinew asks only once you've saved a gym's location.
- A gym matches within its radius (150 m by default), with a small allowance for GPS inaccuracy. Readings worse than 200 m are ignored.
- If two saved gyms are too close to tell apart, or nothing matches, Sinew asks, with your last-used gym preselected.
- Gym locations are stored only on the phone.

> Sinew is a fitness app, not a medical device. It does not diagnose or treat injuries or illnesses.
