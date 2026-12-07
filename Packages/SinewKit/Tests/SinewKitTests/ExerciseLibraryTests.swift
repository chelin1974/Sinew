import Foundation
import Testing
@testable import SinewKit

@Suite("Bundled exercise library")
struct BundledLibraryTests {
    let library: ExerciseLibrary

    init() throws {
        library = try ExerciseLibrary.bundled()
    }

    @Test func loadsAndPassesValidation() {
        #expect(library.exercises.count >= 90)
        #expect(library.equipment.count >= 30)
    }

    @Test func hasEnoughRehabExercises() {
        let rehab = library.exercises.filter { !$0.rehab.isEmpty }
        #expect(rehab.count >= 20)
        let dedicated = library.exercises(for: .rehab)
        #expect(dedicated.count >= 20)
    }

    @Test(arguments: [BodyRegion.lowerBack, .knee, .shoulder, .ankle, .hip, .neck, .elbow, .wrist])
    func coversCommonProblemAreas(region: BodyRegion) {
        let exercises = library.rehabExercises(for: region)
        #expect(exercises.count >= 2, "Only \(exercises.count) rehab exercise(s) for \(region)")
    }

    @Test func everyMainPatternHasExercises() {
        let main: [MovementPattern] = [
            .squat, .hinge, .lunge, .horizontalPush, .verticalPush,
            .horizontalPull, .verticalPull, .carry, .coreAntiExtension, .coreAntiRotation,
        ]
        for pattern in main {
            #expect(library.exercises(for: pattern).count >= 2, "Too few \(pattern) exercises")
        }
    }

    @Test func everyExerciseHasSummaryCuesAndMuscleGroups() {
        for exercise in library.exercises {
            #expect(!exercise.summary.isEmpty, "\(exercise.id) has no summary")
            #expect(!exercise.cues.isEmpty, "\(exercise.id) has no cues")
            #expect(!exercise.primaryGroups.isEmpty, "\(exercise.id) has no muscle groups")
        }
    }

    @Test func allContentIsMarkedDraftUntilReviewed() {
        #expect(library.exercises.allSatisfy { $0.reviewStatus == .draft })
    }

    @Test func rehabExercisesAreOrderedByStage() {
        let stages = library.rehabExercises(for: .knee).compactMap { exercise in
            exercise.rehab.filter { $0.region == .knee }.map(\.stage).min()
        }
        #expect(stages == stages.sorted())
    }

    @Test func rehabStageLimitExcludesLaterStages() {
        let early = library.rehabExercises(for: .shoulder, upTo: .isometric)
        #expect(!early.isEmpty)
        #expect(early.allSatisfy { $0.rehab.contains { $0.region == .shoulder && $0.stage == .isometric } })
    }

    @Test func bodyweightOnlyGymStillHasAFullSession() throws {
        let preset = try #require(library.preset("bodyweight-only"))
        let gym = Gym(name: "Park", preset: preset)
        let available = library.available(at: gym)
        #expect(available.allSatisfy { $0.isBodyweight })
        for pattern in [MovementPattern.squat, .lunge, .horizontalPush, .hinge, .coreAntiExtension] {
            #expect(available.contains { $0.pattern == pattern }, "No bodyweight \(pattern) exercise")
        }
    }

    @Test func gobletSquatShowsMuscleGroups() throws {
        let squat = try #require(library.exercise("goblet-squat"))
        #expect(squat.primaryGroups == [.legs])
        #expect(squat.secondaryGroups.contains(.core))
        #expect(!squat.secondaryGroups.contains(.legs))
    }
}

@Suite("Exercise substitution")
struct SubstitutionTests {
    let library: ExerciseLibrary

    init() throws {
        library = try ExerciseLibrary.bundled()
    }

    @Test func legPressSubstitutesAreSquatsAvailableAtTheGym() throws {
        var gym = Gym(name: "Main", preset: try #require(library.preset("commercial-gym")))
        gym.equipment["leg-press"] = .temporarilyUnavailable(until: nil)

        let subs = library.substitutes(for: "leg-press", at: gym)
        #expect(subs.count == 3)
        #expect(subs.allSatisfy { $0.pattern == .squat })
        #expect(subs.allSatisfy { gym.hasAll($0.equipment) })
        #expect(!subs.contains { $0.id == "leg-press" })
    }

    @Test func hotelGymReplacesBarbellBenchWithDumbbellOrBodyweightPress() throws {
        let gym = Gym(name: "Hotel", preset: try #require(library.preset("hotel-gym")))
        let subs = library.substitutes(for: "barbell-bench-press", at: gym)
        #expect(!subs.isEmpty)
        #expect(subs.allSatisfy { $0.pattern == .horizontalPush && gym.hasAll($0.equipment) })
        #expect(subs.first?.id == "dumbbell-bench-press")
    }

    @Test func shoulderLimitAvoidsHighShoulderLoad() throws {
        let gym = Gym(name: "Main", preset: try #require(library.preset("commercial-gym")))
        let subs = library.substitutes(
            for: "barbell-overhead-press",
            at: gym,
            loadLimits: [.shoulder: .moderate]
        )
        #expect(!subs.isEmpty)
        #expect(subs.allSatisfy { ($0.load(on: .shoulder) ?? .low) <= .moderate })
        #expect(subs.contains { $0.id == "landmine-press" })
    }

    @Test func isolationSubstitutesShareAPrimaryMuscle() throws {
        let gym = Gym(name: "Home", preset: try #require(library.preset("home-dumbbells")))
        let subs = library.substitutes(for: "cable-triceps-pushdown", at: gym)
        #expect(subs.contains { $0.id == "overhead-dumbbell-triceps-extension" })
        #expect(subs.allSatisfy { $0.primaryMuscles.contains(.triceps) })
    }

    @Test func unknownExerciseHasNoSubstitutes() {
        #expect(library.substitutes(for: "not-an-exercise", at: Gym(name: "Any")).isEmpty)
    }
}

@Suite("Exercise library validation")
struct LibraryValidationTests {
    let bench = Equipment(id: "flat-bench", name: "Flat bench", category: .rackAndBench)

    func exercise(
        _ id: ExerciseID,
        pattern: MovementPattern = .squat,
        equipment: [EquipmentID] = [],
        regressions: [ExerciseID] = [],
        cues: [String] = ["Cue"],
        summary: String = "Summary",
        rehab: [RehabUse] = []
    ) -> Exercise {
        Exercise(
            id: id, name: id.rawValue, summary: summary, pattern: pattern, mechanics: .compound,
            primaryMuscles: [.quads], equipment: equipment, difficulty: .beginner,
            regressions: regressions, cues: cues, rehab: rehab
        )
    }

    func issues(_ exercises: [Exercise], presets: [GymPreset] = []) -> [LibraryIssue] {
        do {
            _ = try ExerciseLibrary(equipment: [bench], presets: presets, exercises: exercises)
            return []
        } catch let error as LibraryValidationError {
            return error.issues
        } catch {
            Issue.record("Unexpected error \(error)")
            return []
        }
    }

    @Test func validLibraryPasses() {
        #expect(issues([exercise("a", equipment: ["flat-bench"]), exercise("b", regressions: ["a"])]).isEmpty)
    }

    @Test func reportsDuplicateIDs() {
        #expect(issues([exercise("a"), exercise("a")]) == [.duplicateExercise("a")])
    }

    @Test func reportsUnknownEquipment() {
        #expect(issues([exercise("a", equipment: ["hover-board"])]) == [.unknownEquipment(exercise: "a", equipment: "hover-board")])
    }

    @Test func reportsUnknownPresetEquipment() {
        let preset = GymPreset(id: "p", name: "P", equipment: ["hover-board"])
        #expect(issues([exercise("a")], presets: [preset]) == [.unknownPresetEquipment(preset: "p", equipment: "hover-board")])
    }

    @Test func reportsBrokenAndSelfLinks() {
        #expect(issues([exercise("a", regressions: ["missing"])]) == [.unknownLinkedExercise(exercise: "a", linked: "missing")])
        #expect(issues([exercise("a", regressions: ["a"])]) == [.linksToItself("a")])
    }

    @Test func reportsMissingCuesAndSummary() {
        #expect(issues([exercise("a", cues: [])]) == [.missingCues("a")])
        #expect(issues([exercise("a", summary: "  ")]) == [.missingSummary("a")])
    }

    @Test func rehabPatternNeedsARehabUse() {
        #expect(issues([exercise("a", pattern: .rehab)]) == [.rehabExerciseWithoutRehabUse("a")])
        let use = RehabUse(region: .knee, stage: .isometric, dosage: "3 × 10")
        #expect(issues([exercise("a", pattern: .rehab, rehab: [use])]).isEmpty)
    }
}

@Suite("Joint load limits")
struct JointLoadTests {
    let press = Exercise(
        id: "press", name: "Press", summary: "Press", pattern: .verticalPush, mechanics: .compound,
        primaryMuscles: [.frontDelts], difficulty: .beginner,
        jointLoads: [.shoulder: .high, .elbow: .moderate], cues: ["Press"]
    )

    @Test func noLimitsFits() {
        #expect(press.fits(loadLimits: [:]))
    }

    @Test func loadAboveLimitDoesNotFit() {
        #expect(!press.fits(loadLimits: [.shoulder: .moderate]))
        #expect(press.fits(loadLimits: [.shoulder: .high]))
    }

    @Test func nilLimitMeansNoLoadAllowed() {
        #expect(!press.fits(loadLimits: [.elbow: nil]))
        #expect(press.fits(loadLimits: [.knee: nil]))
    }
}

@Suite("Muscle groups")
struct MuscleGroupTests {
    @Test func everyMuscleHasAGroupAndName() {
        for muscle in Muscle.allCases {
            #expect(!muscle.displayName.isEmpty)
            #expect(muscle.group.muscles.contains(muscle))
        }
    }

    @Test func groupsAreDistinctAndOrdered() {
        #expect(MuscleGroup.groups(of: [.glutes, .quads, .abs, .chest]) == [.chest, .core, .legs])
    }
}
