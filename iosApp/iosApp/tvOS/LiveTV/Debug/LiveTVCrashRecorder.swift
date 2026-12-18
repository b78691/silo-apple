#if os(tvOS)
import Darwin
import Foundation
import MachO
import Synchronization

/// Writes down a crash as it happens, for the playback log to show next
/// time (Settings › Playback log › Send to iPhone): where the app was
/// (the call stack), what the system said about it (Swift's "Fatal error:
/// …", SwiftUI's own message), and the last things done in the guide (moves,
/// Back, group changes, preview streams).
///
/// Live TV only: it is armed while the Live TV tab is on screen (the guide,
/// the player and Multiview open from it) and disarmed when the tab goes,
/// handing crashes back to whatever handled them before. The VOD side of
/// the app is never watched: nothing is installed at launch, and nothing
/// outside Live TV calls it.
///
/// The crash handler runs in a broken process, so it only writes to a file
/// opened beforehand, from buffers set aside beforehand: no allocation, no
/// locks of its own. It then hands the crash on as before (the system's own
/// crash report still happens). The main thread gets a stack of its own for
/// the handler while armed, so a stack overflow is caught too.
///
/// Kept on this Apple TV only, in Caches: the last five crashes of the last
/// seven days. The stack names Silo's code by address; the images list
/// (load address and UUID) lets the build's dSYMs turn those into lines.
enum LiveTVCrashRecorder {
    /// Storage on an Apple TV is short: at most `keep` reports of
    /// `maxReportBytes` each (320 KB in all), none older than `maxAge`. A
    /// report is usually 15–30 KB.
    static let keep = 5
    static let maxAge: TimeInterval = 7 * 86_400
    static let maxReportBytes = 64 * 1024
    /// An uncaught exception's own text (its stack follows in the report).
    static let maxExceptionBytes = 16 * 1024
    static let trailSize = 48
    static let slotSize = 200
    private static let maxFrames = 128
    private static let maxCrashInfo = 96
    private static let altStackSize = 64 * 1024

    // Set up by `prepare`, then only read by the crash handler.
    nonisolated(unsafe) private static var fd: Int32 = -1
    nonisolated(unsafe) private static var header: UnsafeMutablePointer<CChar>?
    nonisolated(unsafe) private static var frames: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
    nonisolated(unsafe) private static var scratch: UnsafeMutablePointer<UInt8>?
    nonisolated(unsafe) private static var previous: UnsafeMutablePointer<sigaction>?
    nonisolated(unsafe) private static var altStack: UnsafeMutableRawPointer?
    nonisolated(unsafe) private static var previousAltStack = stack_t()
    /// Each loaded library's `__crash_info` (where Swift and the system
    /// leave the message for a crash report).
    nonisolated(unsafe) private static var crashInfo: UnsafeMutablePointer<UnsafeRawPointer?>?
    nonisolated(unsafe) private static var crashInfoCount = 0
    nonisolated(unsafe) private static var previousExceptionHandler: (@convention(c) (NSException) -> Void)?
    nonisolated(unsafe) private static var prepared = false
    nonisolated(unsafe) private static var armed = false
    /// 0 idle, 1 a thread is writing its crash, 2 written. Two threads
    /// crashing together: one writes, the other waits for it to finish
    /// before handing its crash on (which ends the process).
    private static let state = Atomic<Int32>(0)

    // The trail: a ring of fixed slots, written on the main actor.
    nonisolated(unsafe) private static var trail: UnsafeMutablePointer<UInt8>?
    nonisolated(unsafe) private static var trailNext = 0
    nonisolated(unsafe) private static var started: TimeInterval = 0

    private static let signals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE, SIGSYS]

    static func defaultDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LiveTV", isDirectory: true)
            .appendingPathComponent("Crashes", isDirectory: true)
    }

    /// The Live TV tab came on screen: crashes from now on are written down.
    @MainActor static func arm() {
        prepare()
        guard fd >= 0, !armed else { return }
        armed = true
        // The handler's own stack, so a stack overflow on the main thread
        // (endless view recursion) can still be written down.
        if let altStack {
            var alt = stack_t(ss_sp: altStack, ss_size: altStackSize, ss_flags: 0)
            sigaltstack(&alt, &previousAltStack)
        }
        for sig in signals {
            var action = sigaction()
            action.__sigaction_u.__sa_sigaction = liveTVCrashSignal
            action.sa_flags = SA_SIGINFO | SA_ONSTACK
            sigemptyset(&action.sa_mask)
            sigaction(sig, &action, previous.map { $0 + Int(sig) })
        }
        previousExceptionHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler { exception in
            let text = "Uncaught exception \(exception.name.rawValue): \(exception.reason ?? "")\n"
                + exception.callStackSymbols.joined(separator: "\n") + "\n"
            LiveTVCrashRecorder.writeText(text)
            LiveTVCrashRecorder.previousExceptionHandler?(exception)
        }
    }

    /// The Live TV tab went: everything is handed back as it was.
    @MainActor static func disarm() {
        guard armed else { return }
        armed = false
        for sig in signals {
            if let previous { sigaction(sig, previous + Int(sig), nil) }
        }
        NSSetUncaughtExceptionHandler(previousExceptionHandler)
        previousExceptionHandler = nil
        var old = previousAltStack
        if old.ss_sp == nil { old.ss_flags = SS_DISABLE }
        sigaltstack(&old, nil)
    }

    /// Once, when Live TV first opens: keeps a crash the last run left and
    /// opens this run's file.
    @MainActor private static func prepare(directory: URL? = defaultDirectory()) {
        guard !prepared, let directory else { return }
        prepared = true
        let files = FileManager.default
        try? files.createDirectory(at: directory, withIntermediateDirectories: true)
        let current = directory.appendingPathComponent("current.txt")
        if let data = try? Data(contentsOf: current), !data.isEmpty {
            let stamp = Int(((try? files.attributesOfItem(atPath: current.path)[.modificationDate]) as? Date ?? Date())
                .timeIntervalSince1970)
            // Never more than `maxReportBytes` a report (storage is short).
            let kept = data.count > maxReportBytes ? data.prefix(maxReportBytes) + Data("\n… (cut)\n".utf8) : data
            try? kept.write(to: directory.appendingPathComponent("crash-\(stamp).txt"))
            LiveTVPlaybackLog.shared.log("app", "the last run crashed: its report is at the top of the export")
        }
        prune(directory)

        fd = open(current.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return }
        _ = state.load(ordering: .relaxed)
        started = ProcessInfo.processInfo.systemUptime
        frames = .allocate(capacity: maxFrames)
        scratch = .allocate(capacity: 64)
        trail = .allocate(capacity: trailSize * slotSize)
        trail?.initialize(repeating: 0, count: trailSize * slotSize)
        previous = .allocate(capacity: 32)
        previous?.initialize(repeating: sigaction(), count: 32)
        altStack = .allocate(byteCount: altStackSize, alignment: 16)
        crashInfo = .allocate(capacity: maxCrashInfo)
        header = strdup(makeHeader())
        findCrashInfo()
    }


    // MARK: The trail

    /// One thing done (a guide move, Back, a preview stream), for the crash
    /// report. Cheap: it fills one fixed slot of a ring.
    @MainActor static func note(_ text: @autoclosure () -> String) {
        guard let trail else { return }
        let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        let fraction = String(ms % 1000)
        let line = "+\(ms / 1000).\(String(repeating: "0", count: 3 - fraction.count))\(fraction)s \(text())"
        let bytes = Array(line.utf8.prefix(slotSize - 1))
        let slot = trail + (trailNext % trailSize) * slotSize
        // Read as empty while it's being written.
        slot[0] = 0
        for (i, byte) in bytes.enumerated().dropFirst() { slot[i] = byte }
        slot[bytes.count] = 0
        if let first = bytes.first { slot[0] = first }
        trailNext &+= 1
    }

    // MARK: Reports

    /// The crashes kept, newest first.
    static func reports(directory: URL? = defaultDirectory()) -> [String] {
        guard let directory else { return [] }
        prune(directory)
        return crashFiles(directory).reversed().compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    static func clear(directory: URL? = defaultDirectory()) {
        guard let directory else { return }
        for file in crashFiles(directory) { try? FileManager.default.removeItem(at: file) }
    }

    private static func crashFiles(_ directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("crash-") && $0.hasSuffix(".txt") }
            .sorted { stamp($0) < stamp($1) }
            .map { directory.appendingPathComponent($0) }
    }

    private static func stamp(_ name: String) -> Int {
        Int(name.dropFirst("crash-".count).dropLast(".txt".count)) ?? 0
    }

    private static func prune(_ directory: URL) {
        let files = crashFiles(directory)
        let cutoff = Int(Date().timeIntervalSince1970 - maxAge)
        for (index, file) in files.enumerated()
        where index < files.count - keep || stamp(file.lastPathComponent) < cutoff {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Set up at launch

    private static func makeHeader() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var lines = [
            "Live TV \(LiveTVGuideView.liveTVVersion) · App \(version) (\(build)) · \(model) · "
                + ProcessInfo.processInfo.operatingSystemVersionString,
            "Launched \(ISO8601DateFormatter().string(from: Date()))",
            "Images (load address, UUID):",
        ]
        let bundle = Bundle.main.bundlePath
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index).map({ String(cString: $0) }), name.hasPrefix(bundle),
                  let image = _dyld_get_image_header(index)
            else { continue }
            let address = String(UInt(bitPattern: image), radix: 16)
            lines.append("  \((name as NSString).lastPathComponent) 0x\(address) \(uuid(of: image) ?? "?")")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func uuid(of image: UnsafePointer<mach_header>) -> String? {
        guard image.pointee.magic == MH_MAGIC_64 else { return nil }
        var command = UnsafeRawPointer(image).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<image.pointee.ncmds {
            let load = command.loadUnaligned(as: load_command.self)
            if load.cmd == UInt32(LC_UUID) {
                return UUID(uuid: command.loadUnaligned(as: uuid_command.self).uuid).uuidString
            }
            command = command.advanced(by: Int(load.cmdsize))
        }
        return nil
    }

    private static func findCrashInfo() {
        guard let crashInfo else { return }
        for index in 0..<_dyld_image_count() where crashInfoCount < maxCrashInfo {
            guard let image = _dyld_get_image_header(index) else { continue }
            let header64 = UnsafeRawPointer(image).assumingMemoryBound(to: mach_header_64.self)
            for segment in ["__DATA", "__DATA_DIRTY"] {
                var size: UInt = 0
                // version, message, signature, backtrace, message2, …
                if let data = getsectiondata(header64, segment, "__crash_info", &size), size >= 40 {
                    crashInfo[crashInfoCount] = UnsafeRawPointer(data)
                    crashInfoCount += 1
                    break
                }
            }
        }
    }

    // MARK: Writing (also from the crash handler: nothing below allocates)

    fileprivate static func record(signal sig: Int32, address: UnsafeMutableRawPointer?) {
        guard fd >= 0 else { return }
        // One report: a second thread crashing meanwhile waits (up to two
        // seconds) for the first to finish writing before it hands its crash
        // on, which would end the process mid-report.
        guard state.compareExchange(expected: 0, desired: 1, ordering: .acquiringAndReleasing).exchanged else {
            var waited = 0
            while state.load(ordering: .acquiring) == 1, waited < 200 {
                usleep(10_000)
                waited += 1
            }
            return
        }
        write("\n=== CRASH: ")
        writeSignalName(sig)
        write(" (signal ")
        writeNumber(UInt(sig), radix: 10)
        write(") at time ")
        writeNumber(UInt(max(time(nil), 0)), radix: 10)
        write(" (Unix), ")
        write(pthread_main_np() != 0 ? "main thread" : "background thread")
        write(", fault address ")
        writeNumber(UInt(bitPattern: address), radix: 16)
        write("\n")
        if let header { writeCString(header) }

        write("System messages:\n")
        if let crashInfo {
            for index in 0..<crashInfoCount {
                guard let info = crashInfo[index] else { continue }
                // `message` and `message2` (no array here: nothing may allocate).
                writeMessage(info.load(fromByteOffset: 8, as: UInt.self))
                writeMessage(info.load(fromByteOffset: 32, as: UInt.self))
            }
        }

        write("Call stack:\n")
        if let frames {
            let count = backtrace(frames, Int32(maxFrames))
            backtrace_symbols_fd(frames, count, fd)
        }

        write("Last guide actions (oldest first):\n")
        if let trail {
            for step in 0..<trailSize {
                let slot = trail + ((trailNext + step) % trailSize) * slotSize
                guard slot[0] != 0 else { continue }
                var length = 0
                while length < slotSize, slot[length] != 0 { length += 1 }
                write("  ")
                _ = Darwin.write(fd, slot, length)
                write("\n")
            }
        }
        write("=== END ===\n")
        fsync(fd)
        state.store(2, ordering: .releasing)
    }

    /// Back to whoever handled `sig` before: returning re-runs the faulting
    /// instruction, which crashes as it would have (the system's report too).
    fileprivate static func restore(_ sig: Int32) {
        if let previous { sigaction(sig, previous + Int(sig), nil) } else { signal(sig, SIG_DFL) }
    }

    fileprivate static func writeText(_ text: String) {
        guard fd >= 0 else { return }
        let bytes = Array(text.utf8.prefix(maxExceptionBytes))
        bytes.withUnsafeBufferPointer { _ = Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    private static func write(_ text: StaticString) {
        _ = Darwin.write(fd, text.utf8Start, text.utf8CodeUnitCount)
    }

    private static func writeCString(_ text: UnsafePointer<CChar>) {
        _ = Darwin.write(fd, text, strlen(text))
    }

    private static func writeMessage(_ address: UInt) {
        guard address != 0, let text = UnsafePointer<CChar>(bitPattern: address) else { return }
        write("  ")
        writeCString(text)
        write("\n")
    }

    private static func writeNumber(_ value: UInt, radix: UInt) {
        guard let scratch else { return }
        var value = value
        var index = 63
        repeat {
            let digit = UInt8(value % radix)
            scratch[index] = digit < 10 ? 48 + digit : 87 + digit
            value /= radix
            index -= 1
        } while value != 0 && index > 1
        if radix == 16 {
            scratch[index] = 120 // x
            scratch[index - 1] = 48 // 0
            index -= 2
        }
        _ = Darwin.write(fd, scratch + index + 1, 63 - index)
    }

    private static func writeSignalName(_ sig: Int32) {
        switch sig {
        case SIGABRT: write("SIGABRT (abort: a Swift or system check failed)")
        case SIGSEGV: write("SIGSEGV (bad memory access)")
        case SIGBUS: write("SIGBUS (bad memory access)")
        case SIGILL: write("SIGILL (illegal instruction)")
        case SIGTRAP: write("SIGTRAP (a Swift runtime check failed)")
        case SIGFPE: write("SIGFPE (arithmetic error)")
        case SIGSYS: write("SIGSYS (bad system call)")
        default: write("signal")
        }
    }
}

private func liveTVCrashSignal(_ sig: Int32, _ info: UnsafeMutablePointer<__siginfo>?, _ context: UnsafeMutableRawPointer?) {
    LiveTVCrashRecorder.record(signal: sig, address: info?.pointee.si_addr)
    LiveTVCrashRecorder.restore(sig)
}
#endif
