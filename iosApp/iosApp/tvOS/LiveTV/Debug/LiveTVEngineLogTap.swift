#if os(tvOS)
import AetherEngine
import Foundation

/// Hands AetherEngine's log lines to `LiveTVPlaybackLog` while a Live TV
/// stream is open.
///
/// It uses the engine's `structuredHandler`, which Silo's own diagnostics
/// don't use (they use `handler`, `AetherDiagnosticsBridge`), so the VOD side
/// is left exactly as it was. A handler someone else installed there first
/// is kept and still called. Lines reach it already redacted by the engine;
/// `LiveTVPlaybackLog` redacts again (addresses, logins, hosts).
enum LiveTVEngineLogTap {
    private static let installOnce: Void = {
        let previous = EngineLog.structuredHandler
        EngineLog.structuredHandler = { line, category, level in
            previous?(line, category, level)
            // Cheap when nothing of Live TV is playing: one lock, no formatting.
            let log = LiveTVPlaybackLog.shared
            guard log.isCapturing else { return }
            log.log("engine.\(category.rawValue)", line)
        }
    }()

    static func install() {
        _ = installOnce
    }

    /// The provider password, so the engine itself never writes it to the
    /// system log either (it already strips the Xtream path layout; this
    /// covers any other shape). Values under four bytes are ignored by it.
    static func registerSecrets(_ passwords: [String]) {
        lock.lock(); defer { lock.unlock() }
        for password in passwords where !registered.contains(password) {
            if EngineLog.registerSecret(password) { registered.insert(password) }
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var registered: Set<String> = []
}
#endif
