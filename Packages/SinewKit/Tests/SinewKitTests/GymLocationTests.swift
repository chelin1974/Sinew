import Foundation
import Testing
@testable import SinewKit

/// Offsets a coordinate by roughly `north` and `east` metres (fine for short distances).
private func offset(_ c: GeoCoordinate, north: Double = 0, east: Double = 0) -> GeoCoordinate {
    let metresPerDegree = GeoCoordinate.earthRadius * .pi / 180
    return GeoCoordinate(
        latitude: c.latitude + north / metresPerDegree,
        longitude: c.longitude + east / (metresPerDegree * cos(c.latitude * .pi / 180))
    )
}

@Suite("Distance")
struct DistanceTests {
    @Test func samePointIsZero() {
        let p = GeoCoordinate(latitude: 59.3293, longitude: 18.0686)
        #expect(p.distance(to: p) == 0)
    }

    @Test func knownCityDistance() {
        // Stockholm to Gothenburg is about 398 km in a straight line.
        let stockholm = GeoCoordinate(latitude: 59.3293, longitude: 18.0686)
        let gothenburg = GeoCoordinate(latitude: 57.7089, longitude: 11.9746)
        let km = stockholm.distance(to: gothenburg) / 1000
        #expect(abs(km - 398) < 5)
    }

    @Test func shortOffsetsAreAccurate() {
        let p = GeoCoordinate(latitude: 40.7128, longitude: -74.0060)
        #expect(abs(p.distance(to: offset(p, north: 100)) - 100) < 1)
        #expect(abs(p.distance(to: offset(p, east: 100)) - 100) < 1)
    }

    @Test func isSymmetric() {
        let a = GeoCoordinate(latitude: 51.5074, longitude: -0.1278)
        let b = GeoCoordinate(latitude: 48.8566, longitude: 2.3522)
        #expect(abs(a.distance(to: b) - b.distance(to: a)) < 0.001)
    }
}

@Suite("Gym matching")
struct GymMatcherTests {
    let centre = GeoCoordinate(latitude: 59.3293, longitude: 18.0686)
    let matcher = GymMatcher()

    func gym(_ name: String, at coordinate: GeoCoordinate?, radius: Double = GymLocation.defaultRadius) -> Gym {
        Gym(name: name, location: coordinate.map { GymLocation(coordinate: $0, radius: radius) })
    }

    func fix(_ coordinate: GeoCoordinate, accuracy: Double = 10) -> LocationFix {
        LocationFix(coordinate: coordinate, accuracy: accuracy)
    }

    @Test func matchesGymYouAreIn() {
        let main = gym("Main", at: centre)
        guard case .at(let found, let distance) = matcher.match(fix(offset(centre, north: 40)), gyms: [main]) else {
            Issue.record("Expected a match")
            return
        }
        #expect(found == main)
        #expect(abs(distance - 40) < 1)
    }

    @Test func noMatchWhenFarAway() {
        let main = gym("Main", at: centre)
        #expect(matcher.match(fix(offset(centre, north: 1000)), gyms: [main]) == .noMatch)
    }

    @Test func gymsWithoutLocationNeverMatch() {
        let home = gym("Home", at: nil)
        #expect(matcher.match(fix(centre), gyms: [home]) == .noMatch)
    }

    @Test func inaccurateReadingIsUnreliable() {
        let main = gym("Main", at: centre)
        #expect(matcher.match(fix(centre, accuracy: 500), gyms: [main]) == .unreliable)
        #expect(matcher.match(fix(centre, accuracy: -1), gyms: [main]) == .unreliable)
    }

    @Test func accuracyAllowanceExtendsTheRadiusALittle() {
        let main = gym("Main", at: centre, radius: 100)
        let justOutside = offset(centre, north: 130)
        #expect(matcher.match(fix(justOutside, accuracy: 10), gyms: [main]) == .noMatch)
        if case .at = matcher.match(fix(justOutside, accuracy: 40), gyms: [main]) {} else {
            Issue.record("Expected a match within radius plus accuracy allowance")
        }
        // The allowance is capped, so a very fuzzy reading doesn't stretch the radius far.
        #expect(matcher.match(fix(offset(centre, north: 180), accuracy: 150), gyms: [main]) == .noMatch)
    }

    @Test func picksTheClearlyNearerGym() {
        let near = gym("Near", at: offset(centre, north: 20))
        let far = gym("Far", at: offset(centre, north: 140))
        guard case .at(let found, _) = matcher.match(fix(centre), gyms: [far, near]) else {
            Issue.record("Expected a match")
            return
        }
        #expect(found == near)
    }

    @Test func asksWhenTwoGymsAreTooClose() {
        // Two gyms in the same building.
        let a = gym("Office gym", at: offset(centre, east: 10))
        let b = gym("Climbing gym", at: offset(centre, east: -15))
        #expect(matcher.match(fix(centre), gyms: [b, a]) == .ambiguous([a, b]))
    }
}

@Suite("Gym suggestion")
struct GymSuggestionTests {
    let main = Gym(name: "Main")
    let office = Gym(name: "Office")
    let hotel = Gym(name: "Hotel")

    @Test func noGymsSaved() {
        #expect(GymSuggestion.make(match: nil, gyms: [], lastUsedGymID: nil) == .noGyms)
    }

    @Test func detectedGymIsUsed() {
        let s = GymSuggestion.make(match: .at(office, distance: 12), gyms: [main, office], lastUsedGymID: main.id)
        #expect(s == .detected(office))
        #expect(s.gym == office)
    }

    @Test func ambiguousPrefersLastUsedCandidate() {
        let s = GymSuggestion.make(match: .ambiguous([main, office]), gyms: [main, office, hotel], lastUsedGymID: office.id)
        #expect(s == .choose(options: [main, office], preselected: office))
    }

    @Test func ambiguousFallsBackToNearest() {
        let s = GymSuggestion.make(match: .ambiguous([main, office]), gyms: [main, office, hotel], lastUsedGymID: hotel.id)
        #expect(s.gym == main)
    }

    @Test(arguments: [GymMatch.noMatch, .unreliable])
    func noLocationMatchPreselectsLastUsed(match: GymMatch) {
        let s = GymSuggestion.make(match: match, gyms: [main, office, hotel], lastUsedGymID: hotel.id)
        #expect(s == .choose(options: [main, office, hotel], preselected: hotel))
    }

    @Test func noLocationAndNoHistoryPreselectsFirst() {
        let s = GymSuggestion.make(match: nil, gyms: [main, office], lastUsedGymID: nil)
        #expect(s.gym == main)
    }

    @Test func savedLocationRoundTripsThroughJSON() throws {
        var gym = Gym(name: "Main")
        gym.location = GymLocation(coordinate: GeoCoordinate(latitude: 1.5, longitude: -2.25), radius: 120)
        let decoded = try JSONDecoder().decode(Gym.self, from: JSONEncoder().encode(gym))
        #expect(decoded == gym)
    }

    @Test func gymsSavedBeforeLocationsExistedStillDecode() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","equipment":{}}"#
        let gym = try JSONDecoder().decode(Gym.self, from: Data(json.utf8))
        #expect(gym.location == nil)
    }
}
