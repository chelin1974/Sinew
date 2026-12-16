extension Comparable {
    /// This value, or the nearest end of `limits` if it's outside them.
    public func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}
