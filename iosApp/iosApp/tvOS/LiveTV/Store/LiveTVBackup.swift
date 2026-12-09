#if os(tvOS)
import Foundation
import os
import Security

/// A copy of everything the user chose in Live TV (accounts, favourites,
/// hidden, locked and reordered groups, renamed and hidden channels, their
/// own groups, reminders, settings) kept in the Keychain, which outlives the
/// app: a fresh install of a build signed by the same developer account
/// puts it all back before Live TV reads anything.
///
/// The copy is every `livetv.` key of Live TV's `UserDefaults` suite. The
/// passwords and the parental PIN are not in it: they already live in the
/// Keychain (`LiveTVKeychain`) and come back with it. Downloaded channels
/// and listings are not either: they are a cache, fetched again.
///
/// Kept on this Apple TV only: never synced, never in a device backup.
final class LiveTVBackup: @unchecked Sendable {
    static let service = "org.silo.livetv.backup"
    static let shared = LiveTVBackup()

    /// Seconds after the last change before the copy is written.
    static let saveDelay: TimeInterval = 1

    private let service: String
    private let account = "settings"
    private let queue = DispatchQueue(label: "org.silo.livetv.backup", qos: .utility)
    private let lock = NSLock()
    private var defaults: UserDefaults?
    private var observer: NSObjectProtocol?
    private var pendingSave: DispatchWorkItem?
    /// The values in the copy, compared as values: the same settings can
    /// encode in another key order, which isn't a change.
    private var lastWritten: NSDictionary?
    private var savedAtValue: Date?
    private var restoredAtValue: Date?
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Backup")

    init(service: String = LiveTVBackup.service) {
        self.service = service
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// When the copy was last written (nil: not yet, on this install).
    var savedAt: Date? {
        lock.lock(); defer { lock.unlock() }
        return savedAtValue
    }

    /// When this install was filled from the copy (nil: it wasn't).
    var restoredAt: Date? {
        lock.lock(); defer { lock.unlock() }
        return restoredAtValue
    }

    /// Restores into an empty `defaults` (a fresh install), then keeps the
    /// copy up to date with every change. Call once, before anything reads
    /// Live TV's settings.
    func attach(_ defaults: UserDefaults) {
        lock.lock()
        let alreadyAttached = self.defaults != nil
        if !alreadyAttached { self.defaults = defaults }
        lock.unlock()
        guard !alreadyAttached else { return }
        restoreIfEmpty(defaults)
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
        ) { [weak self] _ in self?.scheduleSave() }
        saveNow()
    }

    /// Writes the copy now (Settings › Back up now, and tests).
    func saveNow() {
        queue.sync { self.write() }
    }

    // MARK: Restore

    /// Fills `defaults` from the copy when it holds no Live TV key at all.
    /// Returns the number of keys restored.
    @discardableResult
    func restoreIfEmpty(_ defaults: UserDefaults) -> Int {
        guard Self.liveTVValues(in: defaults).isEmpty, let data = read(),
              let backup = Self.decode(data)
        else { return 0 }
        for (key, value) in backup.values where key.hasPrefix(Self.prefix) {
            defaults.set(value, forKey: key)
        }
        lock.lock()
        restoredAtValue = Date()
        savedAtValue = backup.savedAt
        lock.unlock()
        Self.logger.info("Restored \(backup.values.count, privacy: .public) Live TV settings from the Keychain")
        return backup.values.count
    }

    // MARK: Save

    private func scheduleSave() {
        let work = DispatchWorkItem { [weak self] in self?.write() }
        lock.lock()
        pendingSave?.cancel()
        pendingSave = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + Self.saveDelay, execute: work)
    }

    /// On `queue`. Skips the write when nothing changed since the last one.
    private func write() {
        lock.lock()
        let defaults = self.defaults
        let last = lastWritten
        lock.unlock()
        guard let defaults else { return }
        let values = Self.liveTVValues(in: defaults)
        // An empty suite (every account removed and nothing chosen) still
        // replaces the copy, so a removed setup doesn't come back.
        let current = values as NSDictionary
        guard last.map({ !$0.isEqual(current) }) ?? true else { return }
        let now = Date()
        guard let data = Self.encode(values: values, savedAt: now), store(data) else { return }
        lock.lock()
        lastWritten = current
        savedAtValue = now
        lock.unlock()
    }

    // MARK: Format

    static let prefix = "livetv."

    struct Backup {
        var values: [String: Any]
        var savedAt: Date?
    }

    static func liveTVValues(in defaults: UserDefaults) -> [String: Any] {
        defaults.dictionaryRepresentation().filter { $0.key.hasPrefix(prefix) }
    }

    /// A binary property list: `{version, savedAt?, values}`.
    static func encode(values: [String: Any], savedAt: Date? = nil) -> Data? {
        var root: [String: Any] = ["version": 1, "values": values]
        if let savedAt { root["savedAt"] = savedAt }
        return try? PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    static func decode(_ data: Data) -> Backup? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              (root["version"] as? Int) == 1, let values = root["values"] as? [String: Any]
        else { return nil }
        return Backup(values: values, savedAt: root["savedAt"] as? Date)
    }

    // MARK: Keychain

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read() -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func store(_ data: Data) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add.merge(attributes) { _, new in new }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess {
            Self.logger.error("Live TV backup not written: \(status, privacy: .public)")
        }
        return status == errSecSuccess
    }

    /// Removes the copy (tests).
    func removeCopy() {
        SecItemDelete(baseQuery as CFDictionary)
        lock.lock()
        lastWritten = nil
        savedAtValue = nil
        lock.unlock()
    }
}
#endif
