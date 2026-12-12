#if os(tvOS)
import CommonCrypto
import CryptoKit
import Foundation
import Security

/// The phone backup: everything in Live TV (accounts with their passwords,
/// favourites, Recent, hidden/locked/reordered groups, renamed and hidden
/// channels, your own groups, reminders, settings, the parental PIN and the
/// sports keys) in one file, encrypted with a password the viewer chooses.
///
/// Unlike the Keychain copy (`LiveTVBackup`) it isn't tied to the signing
/// certificate: any install of the app can restore it, but only with the
/// password. Without it the file is noise: nobody else can read your logins
/// from it, and you can't read anyone else's.
///
/// Layout: `SILOLTV1` · version (1 byte) · PBKDF2 rounds (UInt32, big end) ·
/// salt (16 bytes) · AES-256-GCM sealed box (nonce · ciphertext · tag). The
/// key is PBKDF2-HMAC-SHA256 of the password; the header is authenticated
/// data, so changing any byte of the file makes it fail to open.
enum LiveTVBackupFile {
    static let magic = Data("SILOLTV1".utf8)
    static let formatVersion: UInt8 = 1
    static let defaultRounds: UInt32 = 600_000
    /// Rounds a file may ask for; more would hang the Apple TV.
    static let roundsRange: ClosedRange<UInt32> = 1_000...5_000_000
    static let minimumPasswordLength = 8
    static let fileExtension = "silotvbackup"
    private static let saltLength = 16
    private static var headerLength: Int { magic.count + 1 + 4 + saltLength }

    enum Failure: Error, Equatable {
        /// Not a Live TV backup (another file was picked).
        case notABackup
        /// Made by a newer version of the app.
        case newerVersion
        /// The password is wrong, or the file was changed or cut short.
        case wrongPassword
        case damaged
        case encryptionFailed
    }

    /// Property-list values only (as read from `UserDefaults`), never shared
    /// while being changed.
    struct Contents: @unchecked Sendable {
        /// Every `livetv.` key of Live TV's `UserDefaults` suite.
        var values: [String: Any]
        /// Every item of the `org.silo.livetv.xtream` Keychain service.
        var secrets: [String: String]
        var createdAt: Date

        var accounts: [LiveTVAccount] {
            guard let data = values["livetv.accounts"] as? Data else { return [] }
            return (try? JSONDecoder().decode([LiveTVAccount].self, from: data)) ?? []
        }

        var favouriteCount: Int {
            values.filter { $0.key.hasPrefix("livetv.favourites.") }
                .reduce(0) { $0 + (($1.value as? [Any])?.count ?? 0) }
        }
    }

    // MARK: Collect and apply

    static func collect(defaults: UserDefaults = LiveTVSettings.shared.defaults,
                        keychain: LiveTVKeychain = .shared, now: Date = Date()) -> Contents {
        Contents(values: LiveTVBackup.liveTVValues(in: defaults), secrets: keychain.allValues(), createdAt: now)
    }

    /// Replaces everything Live TV keeps on this Apple TV with `contents`.
    /// The Keychain goes first, so a failure there leaves the settings as
    /// they were (and puts the old secrets back).
    static func apply(_ contents: Contents, to defaults: UserDefaults = LiveTVSettings.shared.defaults,
                      keychain: LiveTVKeychain = .shared) throws {
        let previous = keychain.allValues()
        do {
            try keychain.replaceAll(with: contents.secrets)
        } catch {
            try? keychain.replaceAll(with: previous)
            throw error
        }
        for key in LiveTVBackup.liveTVValues(in: defaults).keys {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in contents.values where key.hasPrefix(LiveTVBackup.prefix) {
            defaults.set(value, forKey: key)
        }
        defaults.synchronize()
    }

    static func fileName(_ date: Date = Date()) -> String {
        let day = date.formatted(.iso8601.year().month().day())
        return "Silo Live TV backup \(day).\(fileExtension)"
    }

    // MARK: Encrypt and decrypt

    static func encrypt(_ contents: Contents, password: String, rounds: UInt32 = defaultRounds) throws -> Data {
        let root: [String: Any] = [
            "version": Int(formatVersion),
            "createdAt": contents.createdAt,
            "values": contents.values,
            "secrets": contents.secrets,
        ]
        guard let plain = try? PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0),
              let salt = randomBytes(saltLength),
              let key = deriveKey(password: password, salt: salt, rounds: rounds)
        else { throw Failure.encryptionFailed }
        var header = magic
        header.append(formatVersion)
        withUnsafeBytes(of: rounds.bigEndian) { header.append(contentsOf: $0) }
        header.append(salt)
        guard let sealed = try? AES.GCM.seal(plain, using: key, authenticating: header).combined
        else { throw Failure.encryptionFailed }
        return header + sealed
    }

    /// True when `data` starts like a Live TV backup (before asking for the
    /// password).
    static func looksLikeBackup(_ data: Data) -> Bool {
        data.count > headerLength && data.prefix(magic.count) == magic
    }

    static func decrypt(_ data: Data, password: String) throws -> Contents {
        let data = Data(data) // start index 0
        guard looksLikeBackup(data) else { throw Failure.notABackup }
        guard data[magic.count] == formatVersion else { throw Failure.newerVersion }
        let rounds = data[(magic.count + 1)..<(magic.count + 5)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard roundsRange.contains(rounds) else { throw Failure.damaged }
        let header = data.prefix(headerLength)
        let salt = header.suffix(saltLength)
        guard let key = deriveKey(password: password, salt: Data(salt), rounds: rounds),
              let box = try? AES.GCM.SealedBox(combined: data.suffix(from: headerLength))
        else { throw Failure.damaged }
        guard let plain = try? AES.GCM.open(box, using: key, authenticating: header) else {
            throw Failure.wrongPassword
        }
        guard let root = try? PropertyListSerialization.propertyList(from: plain, format: nil) as? [String: Any],
              let values = root["values"] as? [String: Any]
        else { throw Failure.damaged }
        return Contents(values: values, secrets: root["secrets"] as? [String: String] ?? [:],
                        createdAt: root["createdAt"] as? Date ?? Date())
    }

    private static func deriveKey(password: String, salt: Data, rounds: UInt32) -> SymmetricKey? {
        let passwordBytes = Array(password.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBuffer in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                passwordBytes.map { CChar(bitPattern: $0) }, passwordBytes.count,
                saltBuffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                &derived, derived.count
            )
        }
        guard Int(status) == kCCSuccess else { return nil }
        return SymmetricKey(data: derived)
    }

    static func randomBytes(_ count: Int) -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { return nil }
        return Data(bytes)
    }
}
#endif
