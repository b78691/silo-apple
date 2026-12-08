#if os(tvOS)
import Foundation
import CoreGraphics

/// Where things go on the guide's time axis. Pure geometry, unit tested.
///
/// The axis starts at `origin` (the half hour at or before "now" when the
/// guide opens) at x = 0 of the programme track. 30 minutes = 288 pt.
struct LiveTVGuideLayout: Equatable {
    var origin: Date
    var pointsPerMinute: CGFloat = LiveTVTokens.Guide.pointsPerMinute
    var cellGap: CGFloat = LiveTVTokens.Guide.cellGap

    enum Status: Equatable { case past, live, upcoming }

    struct Cell: Equatable {
        var x: CGFloat
        var width: CGFloat
        /// Started before the window: drawn with a "‹" and "Started HH:MM".
        var startsBeforeWindow: Bool
    }

    /// The half hour at or before `date`.
    static func origin(for date: Date, calendar: Calendar = .current) -> Date {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        var floored = c
        floored.minute = (c.minute ?? 0) < 30 ? 0 : 30
        floored.second = 0
        return calendar.date(from: floored) ?? date
    }

    func x(for date: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(origin) / 60) * pointsPerMinute
    }

    func date(atX x: CGFloat) -> Date {
        origin.addingTimeInterval(TimeInterval(x / pointsPerMinute * 60))
    }

    /// A programme's cell, clipped at the window start; nil if it ended
    /// before the window. Width keeps the 8 pt gap to the next cell.
    func cell(start: Date, stop: Date) -> Cell? {
        guard stop > origin else { return nil }
        let clippedStart = max(start, origin)
        let x = self.x(for: clippedStart)
        let width = max(self.x(for: stop) - x - cellGap, 0)
        return Cell(x: x, width: width, startsBeforeWindow: start < origin)
    }

    static func status(start: Date, stop: Date, now: Date) -> Status {
        if stop <= now { return .past }
        if start > now { return .upcoming }
        return .live
    }

    /// Fraction of a programme elapsed at `now`, 0…1.
    static func progress(start: Date, stop: Date, now: Date) -> Double {
        let total = stop.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(max(now.timeIntervalSince(start) / total, 0), 1)
    }

    /// Ruler ticks every 30 minutes from the origin across `width` points.
    struct Tick: Hashable, Identifiable {
        var x: CGFloat
        var date: Date
        var id: CGFloat { x }
    }

    func ticks(width: CGFloat, scroll: CGFloat = 0) -> [Tick] {
        let step = 30 * pointsPerMinute
        let first = (scroll / step).rounded(.down)
        var result: [Tick] = []
        var i = first
        while i * step <= scroll + width {
            result.append(Tick(x: i * step, date: origin.addingTimeInterval(TimeInterval(i) * 1800)))
            i += 1
        }
        return result
    }

    /// How far the track must scroll so `[x, x + width]` is visible inside a
    /// viewport of `viewport` points that is currently scrolled to `scroll`.
    /// Keeps a 1-hour lead on the left when the cell is wider than the view.
    static func scroll(toShow x: CGFloat, width: CGFloat, viewport: CGFloat, current scroll: CGFloat,
                       trailingInset: CGFloat = LiveTVTokens.Guide.rightFadeWidth) -> CGFloat {
        let visibleEnd = scroll + viewport - trailingInset
        if x < scroll { return max(x, 0) }
        if x + width > visibleEnd {
            // Bring the cell's start into view, but not further than needed.
            let target = x + min(width, viewport - trailingInset) - (viewport - trailingInset)
            return max(min(x, target), 0)
        }
        return scroll
    }
}

/// Text shown for times and durations in the guide.
enum LiveTVGuideFormat {
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func range(_ start: Date, _ stop: Date, calendar: Calendar = .current) -> String {
        "\(clock(start, calendar: calendar)) – \(clock(stop, calendar: calendar))"
    }

    /// `3h 30m`, `2h`, `45m`.
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = max(Int((interval / 60).rounded()), 0)
        if minutes >= 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "\(h)h" : "\(h)h \(m)m"
        }
        return "\(minutes)m"
    }
}
#endif
