/// Keep at most one unconsumed refresh and one pointer sample. A late
/// completion may use a missed refresh, but never replay a backlog.
public struct DragSampler<Sample> {
    private var ready = true
    private var busy = false
    private var latest: Sample?

    public init() {}
    public mutating func submit(_ value: Sample) { latest = value }
    public mutating func refresh() { ready = true }
    public mutating func completed() { busy = false }

    public mutating func take() -> Sample? {
        guard ready, !busy, let latest else { return nil }
        self.latest = nil
        ready = false
        busy = true
        return latest
    }

    public mutating func finish(cancel: Bool) -> Sample? {
        defer { self = Self() }
        return cancel ? nil : latest
    }
}
