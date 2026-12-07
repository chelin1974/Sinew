import Foundation

/// Shows and reads body weight and waist in the user's units. Values are stored in kg and cm.
struct BodyUnits {
    var metric: Bool

    static let poundsPerKilogram = 2.204_622_62
    static let centimetresPerInch = 2.54

    /// Metric unless the region uses US customary units.
    static var current: BodyUnits {
        BodyUnits(metric: Locale.current.measurementSystem != .us)
    }

    var weightUnit: String { metric ? "kg" : "lb" }
    var waistUnit: String { metric ? "cm" : "in" }
    var heightUnit: String { metric ? "cm" : "in" }

    func displayWeight(_ kg: Double) -> Double { metric ? kg : kg * Self.poundsPerKilogram }
    func displayWaist(_ cm: Double) -> Double { metric ? cm : cm / Self.centimetresPerInch }

    func weightText(_ kg: Double) -> String { format(displayWeight(kg), weightUnit) }
    func waistText(_ cm: Double) -> String { format(displayWaist(cm), waistUnit) }

    /// A change with its sign, for example "−2.5 kg" or "+1 cm".
    func weightChangeText(_ kg: Double) -> String { format(displayWeight(kg), weightUnit, signed: true) }
    func waistChangeText(_ cm: Double) -> String { format(displayWaist(cm), waistUnit, signed: true) }

    /// Reads what the user typed in their units; nil if empty or not a number.
    func parseWeight(_ text: String) -> Double? {
        parse(text).map { metric ? $0 : $0 / Self.poundsPerKilogram }
    }

    func parseWaist(_ text: String) -> Double? {
        parse(text).map { metric ? $0 : $0 * Self.centimetresPerInch }
    }

    /// Height is entered in centimetres or inches.
    func parseHeight(_ text: String) -> Double? { parseWaist(text) }
    func displayHeight(_ cm: Double) -> Double { displayWaist(cm) }

    /// The value as the user would type it, for editing.
    func inputText(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    private func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let value = try? Double(trimmed, format: .number) { return value }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private func format(_ value: Double, _ unit: String, signed: Bool = false) -> String {
        let rounded = (value * 10).rounded() / 10
        let number = abs(rounded).formatted(.number.precision(.fractionLength(0...1)))
        guard signed else { return "\(number) \(unit)" }
        let sign = rounded > 0 ? "+" : rounded < 0 ? "\u{2212}" : "±"
        return "\(sign)\(number) \(unit)"
    }
}
