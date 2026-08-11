import Foundation

/// Result of attempting to load the clip index from disk.
public enum ClipIndexLoadResult: Equatable {
    /// No `clips.json` present — fresh install or cleared state.
    case missing
    /// Successfully decoded clips (versioned or legacy bare-array format).
    case loaded([Clip])
    /// File existed but could not be decoded. The damaged bytes were moved aside
    /// to `preservedURL` and must never be overwritten in place.
    case corrupt(preservedURL: URL)
}

/// Atomic, versioned persistence for the clip index with corrupt-file quarantine
/// and a single rolling backup of the last good write.
public final class ClipIndexFile {
    public let directoryURL: URL
    public let fileURL: URL
    public let backupURL: URL

    private let fileManager: FileManager
    private let now: () -> Date

    public init(
        directoryURL: URL,
        filename: String = "clips.json",
        fileManager: FileManager = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.directoryURL = directoryURL
        self.fileURL = directoryURL.appendingPathComponent(filename)
        self.backupURL = directoryURL.appendingPathComponent("\(filename).bak")
        self.fileManager = fileManager
        self.now = now
    }

    /// Convenience for stores that already know the live file URL.
    public convenience init(
        fileURL: URL,
        fileManager: FileManager = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.init(
            directoryURL: fileURL.deletingLastPathComponent(),
            filename: fileURL.lastPathComponent,
            fileManager: fileManager,
            now: now
        )
    }

    /// Loads the index. On decode failure, quarantines the bad file as
    /// `clips.corrupt-<timestamp>.json` and returns `.corrupt`.
    public func load() -> ClipIndexLoadResult {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return .missing
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let clips = try ClipCodec.decode(data)
            return .loaded(clips)
        } catch {
            let preservedURL = quarantineCorruptFile()
            return .corrupt(preservedURL: preservedURL)
        }
    }

    /// Writes a versioned envelope atomically. Keeps one rolling backup of the
    /// previous good index at `clips.json.bak`.
    public func save(_ clips: [Clip]) throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let data = try ClipCodec.encode(clips)
        let tempURL = directoryURL.appendingPathComponent(
            "\(fileURL.lastPathComponent).tmp-\(UUID().uuidString)"
        )
        do {
            try data.write(to: tempURL, options: .atomic)

            if fileManager.fileExists(atPath: fileURL.path) {
                try refreshRollingBackup()
                try atomicallyReplaceLiveFile(with: tempURL, encoded: data)
            } else {
                try fileManager.moveItem(at: tempURL, to: fileURL)
            }
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw error
        }
    }

    /// Restores clips from the rolling backup, if present and valid.
    public func loadBackup() -> [Clip]? {
        guard fileManager.fileExists(atPath: backupURL.path) else { return nil }
        guard let data = try? Data(contentsOf: backupURL) else { return nil }
        return try? ClipCodec.decode(data)
    }

    public var hasBackup: Bool {
        fileManager.fileExists(atPath: backupURL.path)
    }

    // MARK: - Private

    private func atomicallyReplaceLiveFile(with tempURL: URL, encoded data: Data) throws {
        // Preferred on Apple platforms: metadata-preserving atomic swap.
        do {
            _ = try fileManager.replaceItemAt(fileURL, withItemAt: tempURL)
            return
        } catch {
            // Fallback: atomic write renames over the destination on POSIX so the
            // live path is never deleted before the new bytes are visible.
            try data.write(to: fileURL, options: .atomic)
            try? fileManager.removeItem(at: tempURL)
        }
    }

    /// Moves an unreadable index aside as `clips.corrupt-<timestamp>.json`.
    private func quarantineCorruptFile() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now())
        let stem = fileURL.deletingPathExtension().lastPathComponent
        var preservedURL = directoryURL.appendingPathComponent("\(stem).corrupt-\(stamp).json")

        var suffix = 1
        while fileManager.fileExists(atPath: preservedURL.path) {
            preservedURL = directoryURL.appendingPathComponent("\(stem).corrupt-\(stamp)-\(suffix).json")
            suffix += 1
        }

        // Prefer move so the live path is vacated without destroying bytes.
        do {
            try fileManager.moveItem(at: fileURL, to: preservedURL)
        } catch {
            // Last resort: copy then remove so a subsequent save cannot clobber
            // the only remaining copy of the damaged (but possibly recoverable) file.
            try? fileManager.copyItem(at: fileURL, to: preservedURL)
            try? fileManager.removeItem(at: fileURL)
        }

        return preservedURL
    }

    private func refreshRollingBackup() throws {
        if fileManager.fileExists(atPath: backupURL.path) {
            try fileManager.removeItem(at: backupURL)
        }
        try fileManager.copyItem(at: fileURL, to: backupURL)
    }
}
