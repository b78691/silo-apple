#if os(tvOS)
import CoreGraphics

/// Multiview pictures at sizes the viewer chose. Pure geometry, unit tested.
///
/// A picture's size is a share of its size in the layout it started from (1:
/// as big as that layout makes it). Making one bigger takes the room from the
/// others: they shrink together, keeping their sizes relative to each other,
/// by no more than it takes for everything to fit; making it smaller hands
/// the room back. Pictures always keep 16:9, stay on screen and never
/// overlap.
struct LiveTVMultiviewSizing: Equatable {
    /// Each picture's size, in the order the pictures are in.
    var scales: [Double]
    /// The big picture in the focus layout; nil in the grid.
    var mainIndex: Int?
    /// "Add channel" is on screen too, after the pictures. It keeps to the
    /// smallest size, out of the way of the ones chosen.
    var hasEmpty = false

    /// One press: ten per cent.
    static let step = 0.1
    /// No picture gets smaller than this (its label still reads).
    static let minWidth: CGFloat = 288
    /// Where pictures may go: the screen, less a 40 pt margin.
    static let area = CGRect(x: 40, y: 40, width: 1840, height: 1000)
    static let gap: CGFloat = 24
    private static let aspect: CGFloat = 16 / 9
    /// A hair of tolerance, so a layout that fits exactly counts as fitting.
    private static let tolerance = 1e-6

    /// A picture's width at size 1: a quarter of the grid, or the focus
    /// layout's big picture and small ones.
    func baseWidth(_ index: Int) -> CGFloat {
        guard let mainIndex else { return (Self.area.height - Self.gap) / 2 * Self.aspect }
        return index == mainIndex ? 1376 : 440
    }

    // MARK: Resizing

    /// The sizes after picture `index` changes by `change` (0.1: ten per cent
    /// bigger), or nil when there is no room for that, or it would leave a
    /// picture too small.
    func resized(_ index: Int, by change: Double) -> [Double]? {
        guard scales.indices.contains(index), scales.count > 1, change != 0 else { return nil }
        var target = scales
        target[index] += change
        guard baseWidth(index) * target[index] >= Self.minWidth - 0.5 else { return nil }

        func others(at factor: Double) -> [Double] {
            target.enumerated().map { $0.offset == index ? $0.element : $0.element * factor }
        }
        // Growing, the others come down to what fits; shrinking, they go up.
        let range = change > 0 ? 0.01...1.0 : 1.0...4.0
        guard let factor = largest(in: range, where: { with(others(at: $0)).fits }) else { return nil }
        let result = others(at: factor)
        if change > 0 {
            for (i, scale) in result.enumerated() where i != index {
                guard baseWidth(i) * scale >= Self.minWidth - 0.5 else { return nil }
            }
        }
        return result
    }

    /// The same sizes, all brought down together if they no longer fit (a
    /// picture was added, or a set saved with other channels).
    func fitted() -> [Double] {
        if fits { return scales }
        let factor = largest(in: 0.01...1, where: { factor in with(scales.map { $0 * factor }).fits })
        return scales.map { $0 * (factor ?? 0.01) }
    }

    private var fits: Bool { capacity >= 1 - Self.tolerance }

    /// The largest factor in `range` that passes (every smaller one does
    /// too), or nil when none does.
    private func largest(in range: ClosedRange<Double>, where passes: (Double) -> Bool) -> Double? {
        guard passes(range.lowerBound) else { return nil }
        if passes(range.upperBound) { return range.upperBound }
        var low = range.lowerBound, high = range.upperBound
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if passes(middle) { low = middle } else { high = middle }
        }
        return low
    }

    private func with(_ scales: [Double]) -> LiveTVMultiviewSizing {
        LiveTVMultiviewSizing(scales: scales, mainIndex: mainIndex, hasEmpty: hasEmpty)
    }

    // MARK: Arranging

    /// Two rows of two, or one picture beside a column of the rest.
    private enum Arrangement: Equatable {
        case rows
        case beside(main: Int, onRight: Bool)
    }

    private var widths: [CGFloat] {
        scales.enumerated().map { baseWidth($0.offset) * $0.element } + (hasEmpty ? [Self.minWidth] : [])
    }

    /// The arrangement with the most room for these sizes. In the grid, a
    /// picture that has grown well past the others gets the full height with
    /// the rest in a column beside it, on the side it was already on.
    private var arrangement: Arrangement {
        if let mainIndex { return .beside(main: mainIndex, onRight: false) }
        let widths = widths
        guard let largest = widths.indices.max(by: { widths[$0] < widths[$1] }) else { return .rows }
        let beside = Arrangement.beside(main: largest, onRight: largest % 2 == 1)
        return room(for: beside, widths) > room(for: .rows, widths) + 0.001 ? beside : .rows
    }

    /// How many times bigger every picture could be and still fit (below 1:
    /// they don't fit).
    var capacity: Double { room(for: arrangement, widths) }

    private func room(for arrangement: Arrangement, _ widths: [CGFloat]) -> Double {
        let area = Self.area, gap = Self.gap
        guard !widths.isEmpty else { return 1 }
        switch arrangement {
        case .rows:
            let rows = Self.rows(widths.count)
            var across = CGFloat.infinity, tall: CGFloat = 0
            for row in rows {
                across = min(across, (area.width - gap * CGFloat(row.count - 1)) / Self.total(row, widths))
                tall += Self.widest(row, widths) / Self.aspect
            }
            return Double(min(across, (area.height - gap * CGFloat(rows.count - 1)) / tall))
        case .beside(let main, _):
            let rest = widths.indices.filter { $0 != main }
            guard !rest.isEmpty else { return 1 }
            let across = (area.width - gap) / (widths[main] + Self.widest(rest, widths))
            let bigPicture = area.height / (widths[main] / Self.aspect)
            let column = (area.height - gap * CGFloat(rest.count - 1)) / (Self.total(rest, widths) / Self.aspect)
            return Double(min(across, bigPicture, column))
        }
    }

    private static func total(_ items: [Int], _ widths: [CGFloat]) -> CGFloat {
        items.reduce(CGFloat(0)) { $0 + widths[$1] }
    }

    private static func widest(_ items: [Int], _ widths: [CGFloat]) -> CGFloat {
        items.reduce(CGFloat(0)) { max($0, widths[$1]) }
    }

    private static func rows(_ count: Int) -> [[Int]] {
        stride(from: 0, to: count, by: 2).map { Array($0..<min($0 + 2, count)) }
    }

    /// Where each picture goes, then "Add channel" if it is there.
    func frames() -> [CGRect] {
        let fitting = with(fitted())
        let widths = fitting.widths, area = Self.area, gap = Self.gap
        var frames = [CGRect](repeating: .zero, count: widths.count)
        func height(_ i: Int) -> CGFloat { widths[i] / Self.aspect }
        switch fitting.arrangement {
        case .rows:
            let rows = Self.rows(widths.count)
            let heights = rows.map { Self.widest($0, widths) / Self.aspect }
            var y = area.midY - (heights.reduce(CGFloat(0), +) + gap * CGFloat(rows.count - 1)) / 2
            var leading = area.minX
            for (n, row) in rows.enumerated() {
                let total = Self.total(row, widths) + gap * CGFloat(row.count - 1)
                // A picture alone in the last row starts under the one above.
                var x = row.count == 1 && n > 0 ? leading : area.midX - total / 2
                if n == 0 { leading = x }
                for i in row {
                    // Rows meet along one line: the first sits on it, the
                    // next hangs from it.
                    let top = n == 0 && rows.count > 1 ? y + heights[n] - height(i) : y
                    frames[i] = CGRect(x: x, y: top, width: widths[i], height: height(i))
                    x += widths[i] + gap
                }
                y += heights[n] + gap
            }
        case .beside(let main, let onRight):
            let rest = widths.indices.filter { $0 != main }
            let widest = Self.widest(rest, widths)
            let left = area.midX - (widths[main] + gap + widest) / 2
            frames[main] = CGRect(x: onRight ? left + widest + gap : left, y: area.midY - height(main) / 2,
                                  width: widths[main], height: height(main))
            var y = area.midY - (Self.total(rest, widths) / Self.aspect + gap * CGFloat(rest.count - 1)) / 2
            for i in rest {
                // Against the big picture, whatever their own widths.
                let x = onRight ? left + widest - widths[i] : left + widths[main] + gap
                frames[i] = CGRect(x: x, y: y, width: widths[i], height: height(i))
                y += height(i) + gap
            }
        }
        return frames
    }
}
#endif
