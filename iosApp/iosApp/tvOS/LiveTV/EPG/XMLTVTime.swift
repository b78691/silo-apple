#if os(tvOS)
import Foundation

/// XMLTV timestamps: `YYYYMMDDhhmmss ±hhmm`, where seconds, minutes and the
/// offset are each optional. Parsed by hand: a large guide has millions of
/// them, and `DateFormatter` would dominate the import.
enum XMLTVTime {
    static func parse(_ text: String) -> Date? {
        var copy = text
        return copy.withUTF8 { parse(bytes: $0) }
    }

    static func parse<C: Collection>(bytes: C) -> Date? where C.Element == UInt8 {
        var digits: [Int] = []
        digits.reserveCapacity(14)
        var index = bytes.startIndex
        while index != bytes.endIndex, digits.count < 14 {
            let b = bytes[index]
            if b >= 48 && b <= 57 { digits.append(Int(b - 48)) } else { break }
            index = bytes.index(after: index)
        }
        guard digits.count >= 8 else { return nil }
        func number(_ from: Int, _ length: Int) -> Int {
            guard from + length <= digits.count else { return 0 }
            var n = 0
            for i in from..<(from + length) { n = n * 10 + digits[i] }
            return n
        }
        let year = number(0, 4), month = number(4, 2), day = number(6, 2)
        let hour = number(8, 2), minute = number(10, 2), second = number(12, 2)
        guard (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else { return nil }

        // Optional offset after whitespace: +hhmm, -hhmm, +hh:mm, or "Z".
        var offsetSeconds = 0
        while index != bytes.endIndex, bytes[index] == 32 || bytes[index] == 9 { index = bytes.index(after: index) }
        if index != bytes.endIndex {
            let sign = bytes[index]
            if sign == 43 || sign == 45 { // + -
                index = bytes.index(after: index)
                var off: [Int] = []
                while index != bytes.endIndex, off.count < 4 {
                    let b = bytes[index]
                    if b >= 48 && b <= 57 { off.append(Int(b - 48)) } else if b != 58 { break }
                    index = bytes.index(after: index)
                }
                if off.count == 4 {
                    offsetSeconds = ((off[0] * 10 + off[1]) * 60 + off[2] * 10 + off[3]) * 60
                    if sign == 45 { offsetSeconds = -offsetSeconds }
                }
            }
        }
        let days = daysFromCivil(year: year, month: month, day: day)
        let seconds = days * 86_400 + hour * 3_600 + minute * 60 + second - offsetSeconds
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Days since 1970-01-01 for a proleptic Gregorian date (H. Hinnant).
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
#endif
