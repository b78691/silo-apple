#if os(tvOS)
import Foundation

/// One `<programme>` as read from the guide, before any filtering.
struct XMLTVProgrammeRecord: Equatable, Sendable {
    var channelID: String
    var start: Date
    var stop: Date
    var title: String
    var subtitle: String?
    var description: String?
    /// The first `<category>` (genre), if any.
    var category: String? = nil
    /// New (`<new/>`, `<premiere>`, a "New" category or title marker) and
    /// live (`<live/>`, a "Live" category or title marker).
    var flags: LiveTVProgrammeFlags = []
}

/// A streaming XMLTV reader: bytes go in a chunk at a time, `<channel>` and
/// `<programme>` elements come out. Only the pieces Live TV shows are read
/// (channel id and name; programme times, title, sub-title, description,
/// categories and the `<new/>`, `<premiere>` and `<live/>` markers);
/// icons, credits, ratings and the rest are skipped without being decoded.
///
/// Memory is bounded by the largest single element, not the file: consumed
/// bytes are dropped after every chunk.
final class XMLTVStreamParser {
    enum Event: Equatable {
        case channel(id: String, displayName: String?)
        case programme(XMLTVProgrammeRecord)
    }

    /// Descriptions are cut to this many characters; the UI shows two lines.
    var maxDescriptionLength = 600
    /// An element larger than this is treated as malformed and skipped.
    var maxElementBytes = 4 * 1024 * 1024
    /// Asked with each programme's channel id and times, before its title,
    /// description and categories are decoded: false skips it for a few
    /// attribute reads. Provider guides list far more channels and days than
    /// a lineup and window keep, and decoding those was most of an import.
    var keepProgramme: ((_ channelID: String, _ start: Date, _ stop: Date) -> Bool)?

    private(set) var malformedElements = 0
    /// Programmes `keepProgramme` turned down.
    private(set) var skippedProgrammes = 0
    private var buffer: [UInt8] = []
    private var cursor = 0
    private var checkedPrologue = false
    private var prologue: [UInt8] = []
    private var isLatin1 = false

    /// An element name with its "<name" and "</name>" search needles, built
    /// once rather than for every programme.
    private struct Tag {
        let name: [UInt8]
        let open: [UInt8]
        let close: [UInt8]
        init(_ text: String) {
            name = Array(text.utf8)
            open = [60] + name // "<name"
            close = [60, 47] + name + [62] // "</name>"
        }
    }

    private static let programmeTag = Tag("programme")
    private static let channelTag = Tag("channel")
    private static let titleTag = Tag("title")
    private static let subtitleTag = Tag("sub-title")
    private static let descTag = Tag("desc")
    private static let categoryTag = Tag("category")
    private static let displayNameTag = Tag("display-name")
    private static let newTag = Tag("new")
    private static let premiereTag = Tag("premiere")
    private static let liveTag = Tag("live")
    private static let idKey = Array("id".utf8)
    private static let channelKey = Array("channel".utf8)
    private static let startKey = Array("start".utf8)
    private static let stopKey = Array("stop".utf8)
    private static let cdataOpen = Array("<![CDATA[".utf8)
    private static let cdataClose = Array("]]>".utf8)

    func feed(_ bytes: UnsafeRawBufferPointer, handler: (Event) throws -> Void) rethrows {
        if !checkedPrologue {
            prologue.append(contentsOf: bytes.prefix(256 - prologue.count))
            // The declaration ends at the first "?>"; decide once it's seen.
            if prologue.count >= 256 || prologue.contains(62) { checkPrologue() }
        }
        buffer.append(contentsOf: bytes)
        try drain(handler)
        if cursor > 0 {
            buffer.removeSubrange(0..<cursor)
            cursor = 0
        }
    }

    func feed(_ data: Data, handler: (Event) throws -> Void) rethrows {
        try data.withUnsafeBytes { try feed($0, handler: handler) }
    }

    /// Call once the input is exhausted.
    func finish(handler: (Event) throws -> Void) rethrows {
        if !checkedPrologue { checkPrologue() }
        try drain(handler)
        buffer.removeAll()
        cursor = 0
    }

    // MARK: - Scanning

    private func checkPrologue() {
        checkedPrologue = true
        let head = String(decoding: prologue, as: UTF8.self).lowercased()
        prologue = []
        if let range = head.range(of: "encoding=") {
            let rest = head[range.upperBound...].dropFirst()
            isLatin1 = rest.hasPrefix("iso-8859-1") || rest.hasPrefix("latin1") || rest.hasPrefix("windows-1252")
        }
    }

    private func drain(_ handler: (Event) throws -> Void) rethrows {
        let count = buffer.count
        while cursor < count {
            guard let lt = indexOf(60, from: cursor, to: count) else { // '<'
                cursor = count
                return
            }
            // Need enough bytes to see the tag name.
            guard lt + 11 <= count else {
                cursor = lt
                return
            }
            let isProgramme = matches(Self.programmeTag.name, at: lt + 1) && isNameEnd(buffer[lt + 10])
            let isChannel = !isProgramme && matches(Self.channelTag.name, at: lt + 1) && isNameEnd(buffer[lt + 8])
            guard isProgramme || isChannel else {
                cursor = lt + 1
                continue
            }
            let tag = isProgramme ? Self.programmeTag : Self.channelTag
            guard let gt = tagEnd(from: lt + 1, to: count) else {
                if count - lt > maxElementBytes { skipMalformed(lt) } else { cursor = lt }
                return
            }
            let selfClosing = buffer[gt - 1] == 47 // '/'
            var end = gt + 1
            var bodyEnd = gt + 1
            if !selfClosing {
                guard let close = closingTag(tag, from: gt + 1, to: count) else {
                    if count - lt > maxElementBytes { skipMalformed(lt); continue }
                    cursor = lt
                    return
                }
                bodyEnd = close
                end = close + tag.close.count
            }
            if isProgramme {
                switch programme(openTag: (lt + 1)..<gt, body: (gt + 1)..<bodyEnd) {
                case .record(let record): try handler(.programme(record))
                case .skipped: skippedProgrammes += 1
                case .malformed: malformedElements += 1
                }
            } else if let id = attribute(Self.idKey, in: (lt + 1)..<gt) {
                let name = childText(Self.displayNameTag, in: (gt + 1)..<bodyEnd, limit: 200)
                try handler(.channel(id: id, displayName: name))
            }
            cursor = end
        }
    }

    private func skipMalformed(_ lt: Int) {
        malformedElements += 1
        cursor = lt + 1
    }

    private func isNameEnd(_ b: UInt8) -> Bool {
        b == 32 || b == 62 || b == 47 || b == 9 || b == 10 || b == 13 // space > / tab LF CR
    }

    private func matches(_ needle: [UInt8], at index: Int) -> Bool {
        guard index + needle.count <= buffer.count else { return false }
        for i in 0..<needle.count where buffer[index + i] != needle[i] { return false }
        return true
    }

    private func indexOf(_ byte: UInt8, from: Int, to: Int) -> Int? {
        guard from < to else { return nil }
        return buffer.withUnsafeBufferPointer { ptr -> Int? in
            guard let base = ptr.baseAddress,
                  let hit = memchr(base + from, Int32(byte), to - from)
            else { return nil }
            return base.distance(to: UnsafePointer(hit.assumingMemoryBound(to: UInt8.self)))
        }
    }

    private func indexOf(_ needle: [UInt8], from: Int, to: Int) -> Int? {
        guard from < to, to - from >= needle.count else { return nil }
        return buffer.withUnsafeBufferPointer { ptr -> Int? in
            needle.withUnsafeBufferPointer { n -> Int? in
                guard let base = ptr.baseAddress,
                      let hit = memmem(base + from, to - from, n.baseAddress, n.count)
                else { return nil }
                return base.distance(to: UnsafePointer(hit.assumingMemoryBound(to: UInt8.self)))
            }
        }
    }

    /// The `>` that ends the tag starting at `from`, skipping quoted values.
    private func tagEnd(from: Int, to: Int) -> Int? {
        var i = from
        var quote: UInt8 = 0
        while i < to {
            let b = buffer[i]
            if quote != 0 {
                if b == quote { quote = 0 }
            } else if b == 34 || b == 39 {
                quote = b
            } else if b == 62 {
                return i
            }
            i += 1
        }
        return nil
    }

    private func closingTag(_ tag: Tag, from: Int, to: Int) -> Int? {
        indexOf(tag.close, from: from, to: to)
    }

    // MARK: - Elements

    private enum ProgrammeResult {
        case record(XMLTVProgrammeRecord)
        case skipped
        case malformed
    }

    private func programme(openTag: Range<Int>, body: Range<Int>) -> ProgrammeResult {
        guard let channel = attribute(Self.channelKey, in: openTag),
              let startRange = attributeRange(Self.startKey, in: openTag),
              let stopRange = attributeRange(Self.stopKey, in: openTag),
              let start = XMLTVTime.parse(bytes: buffer[startRange]),
              let stop = XMLTVTime.parse(bytes: buffer[stopRange]),
              stop > start
        else { return .malformed }
        // Everything below costs string work: only for programmes kept.
        if let keepProgramme, !keepProgramme(channel, start, stop) { return .skipped }
        let title = childText(Self.titleTag, in: body, limit: 300) ?? ""
        let subtitle = childText(Self.subtitleTag, in: body, limit: 300)
        var flags = LiveTVProgrammeFlags.from(title: title)
        if let subtitle { flags.formUnion(.from(title: subtitle)) }
        if hasChild(Self.newTag, in: body) || hasChild(Self.premiereTag, in: body) { flags.insert(.new) }
        if hasChild(Self.liveTag, in: body) { flags.insert(.live) }
        // The first category is the genre; any of them can say Live or New.
        var category: String?
        var from = body.lowerBound
        while let (text, next) = nextChild(Self.categoryTag, in: from..<body.upperBound, limit: 80) {
            from = next
            guard let text else { continue }
            if category == nil { category = text }
            switch text.lowercased() {
            case "live", "live event", "live sport", "live sports": flags.insert(.live)
            case "new", "new series", "new episode", "premiere", "series premiere": flags.insert(.new)
            default: break
            }
        }
        return .record(XMLTVProgrammeRecord(
            channelID: channel,
            start: start,
            stop: stop,
            title: title,
            subtitle: subtitle,
            description: childText(Self.descTag, in: body, limit: maxDescriptionLength),
            category: category,
            flags: flags
        ))
    }

    /// Whether `<tag …>` or `<tag/>` appears directly in `range` (flags such
    /// as `<new/>`, whose presence is the whole message).
    private func hasChild(_ tag: Tag, in range: Range<Int>) -> Bool {
        var from = range.lowerBound
        while let open = indexOf(tag.open, from: from, to: range.upperBound) {
            let after = open + tag.open.count
            if after < range.upperBound, isNameEnd(buffer[after]) { return true }
            from = open + 1
        }
        return false
    }

    /// The text of the next `<tag>` in `range` (nil for an empty one) and
    /// where to look for the one after; nil when there are no more.
    private func nextChild(_ tag: Tag, in range: Range<Int>, limit: Int) -> (String?, Int)? {
        var from = range.lowerBound
        while let open = indexOf(tag.open, from: from, to: range.upperBound) {
            let after = open + tag.open.count
            guard after < range.upperBound, isNameEnd(buffer[after]) else {
                from = open + 1
                continue
            }
            guard let gt = tagEnd(from: open + 1, to: range.upperBound) else { return nil }
            if buffer[gt - 1] == 47 { return (nil, gt + 1) } // <category/>
            guard let close = closingTag(tag, from: gt + 1, to: range.upperBound) else { return nil }
            let text = decodeText((gt + 1)..<close, limit: limit)
            return (text.isEmpty ? nil : text, close + tag.close.count)
        }
        return nil
    }

    private func attribute(_ key: [UInt8], in range: Range<Int>) -> String? {
        attributeRange(key, in: range).map { decodeText($0, limit: 512) }
    }

    /// The value range of `name="…"` inside an opening tag.
    private func attributeRange(_ key: [UInt8], in range: Range<Int>) -> Range<Int>? {
        var i = range.lowerBound
        // Skip the element name.
        while i < range.upperBound, !isNameEnd(buffer[i]) { i += 1 }
        while i < range.upperBound {
            while i < range.upperBound, isSpace(buffer[i]) { i += 1 }
            let nameStart = i
            while i < range.upperBound, buffer[i] != 61, !isSpace(buffer[i]), buffer[i] != 62, buffer[i] != 47 { i += 1 }
            let nameEnd = i
            while i < range.upperBound, isSpace(buffer[i]) { i += 1 }
            guard i < range.upperBound, buffer[i] == 61 else {
                i += 1
                continue
            }
            i += 1
            while i < range.upperBound, isSpace(buffer[i]) { i += 1 }
            guard i < range.upperBound, buffer[i] == 34 || buffer[i] == 39 else { continue }
            let quote = buffer[i]
            let valueStart = i + 1
            var j = valueStart
            while j < range.upperBound, buffer[j] != quote { j += 1 }
            if nameEnd - nameStart == key.count, matches(key, at: nameStart) {
                return valueStart..<j
            }
            i = j + 1
        }
        return nil
    }

    private func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 }

    /// The text of the first `<tag …>text</tag>` inside `range`.
    private func childText(_ tag: Tag, in range: Range<Int>, limit: Int) -> String? {
        var from = range.lowerBound
        while let open = indexOf(tag.open, from: from, to: range.upperBound) {
            let after = open + tag.open.count
            guard after < range.upperBound, isNameEnd(buffer[after]) else {
                from = open + 1
                continue
            }
            guard let gt = tagEnd(from: open + 1, to: range.upperBound) else { return nil }
            if buffer[gt - 1] == 47 { return nil } // <desc/>
            guard let close = closingTag(tag, from: gt + 1, to: range.upperBound) else { return nil }
            let text = decodeText((gt + 1)..<close, limit: limit)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    // MARK: - Text

    /// Element or attribute text with entities and CDATA resolved, trimmed,
    /// cut to `limit` characters.
    private func decodeText(_ range: Range<Int>, limit: Int) -> String {
        guard !range.isEmpty else { return "" }
        let slice = buffer[range]
        let needsWork = slice.contains(38) || slice.contains(60) // & <
        var text: String
        if !needsWork {
            text = isLatin1
                ? (String(bytes: slice, encoding: .isoLatin1) ?? "")
                : String(decoding: slice, as: UTF8.self)
        } else {
            var out: [UInt8] = []
            out.reserveCapacity(slice.count)
            var i = range.lowerBound
            while i < range.upperBound {
                let b = buffer[i]
                if b == 60, matches(Self.cdataOpen, at: i) {
                    let start = i + Self.cdataOpen.count
                    let end = indexOf(Self.cdataClose, from: start, to: range.upperBound) ?? range.upperBound
                    appendText(buffer[start..<end], to: &out)
                    i = end + Self.cdataClose.count
                } else if b == 38, let (scalar, length) = entity(at: i, limit: range.upperBound) {
                    out.append(contentsOf: Array(String(scalar).utf8))
                    i += length
                } else if b == 60 {
                    // A nested tag (rare in text): skip it.
                    i = (tagEnd(from: i + 1, to: range.upperBound) ?? range.upperBound - 1) + 1
                } else {
                    appendByte(b, to: &out)
                    i += 1
                }
            }
            // Raw bytes were converted as they were copied, so `out` is all
            // UTF-8, whatever the file's encoding.
            text = String(decoding: out, as: UTF8.self)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // UTF-8 length is O(1); characters are counted only for long text.
        if text.utf8.count > limit, text.count > limit {
            text = String(text.prefix(limit - 1)) + "…"
        }
        return text
    }

    /// Copies raw document bytes into UTF-8 `out`. Latin-1 bytes are
    /// converted one by one (each is the code point of the same value), so
    /// they sit safely next to entity output, which is always UTF-8.
    private func appendText(_ bytes: ArraySlice<UInt8>, to out: inout [UInt8]) {
        guard isLatin1 else {
            out.append(contentsOf: bytes)
            return
        }
        for b in bytes { appendByte(b, to: &out) }
    }

    @inline(__always)
    private func appendByte(_ b: UInt8, to out: inout [UInt8]) {
        if b < 0x80 || !isLatin1 {
            out.append(b)
        } else {
            out.append(0xC0 | (b >> 6))
            out.append(0x80 | (b & 0x3F))
        }
    }

    private func entity(at index: Int, limit: Int) -> (Character, Int)? {
        let end = min(index + 12, limit)
        guard let semi = indexOf(59, from: index + 1, to: end) else { return nil } // ';'
        let name = String(decoding: buffer[(index + 1)..<semi], as: UTF8.self)
        let length = semi - index + 1
        switch name {
        case "amp": return ("&", length)
        case "lt": return ("<", length)
        case "gt": return (">", length)
        case "quot": return ("\"", length)
        case "apos": return ("'", length)
        case "nbsp": return ("\u{00A0}", length)
        default:
            guard name.hasPrefix("#") else { return nil }
            let digits = name.dropFirst()
            let value = digits.hasPrefix("x") || digits.hasPrefix("X")
                ? UInt32(digits.dropFirst(), radix: 16)
                : UInt32(digits, radix: 10)
            guard let value, let scalar = Unicode.Scalar(value) else { return nil }
            return (Character(scalar), length)
        }
    }
}
#endif
