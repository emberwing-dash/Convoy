import Foundation

/// One small file for data that must not sit in UserDefaults, such as a rider's home address.
/// The file is encrypted by iOS data protection until the phone is first unlocked after a restart
/// (so GPS updates in the background can still read it), is never included in iCloud or computer
/// backups, and lives in Application Support, which other apps can't read.
nonisolated struct ProtectedFileStore: Sendable {
    let url: URL

    /// A file in this app's Application Support/Private folder.
    static func appSupport(_ fileName: String) -> ProtectedFileStore {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return ProtectedFileStore(url: base.appendingPathComponent("Private", isDirectory: true)
            .appendingPathComponent(fileName))
    }

    func load() -> Data? {
        try? Data(contentsOf: url)
    }

    func save(_ data: Data) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var u = url
        try u.setResourceValues(values)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Moves a value an earlier build kept in UserDefaults into this file (once), then deletes it
    /// from UserDefaults whether or not the file already had data.
    func adoptLegacy(from defaults: UserDefaults, key: String) {
        guard let legacy = defaults.data(forKey: key) else { return }
        if load() == nil { try? save(legacy) }
        if load() != nil { defaults.removeObject(forKey: key) }
    }
}
