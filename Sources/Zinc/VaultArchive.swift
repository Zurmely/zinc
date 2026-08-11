import Foundation
import ZincCore

/// Exports and imports a zip archive of the Markdown vault plus `clips.json`.
enum VaultArchive {
    static let vaultFolderName = "vault"
    static let indexFileName = "clips.json"

    /// Creates a zip at `destinationZIP` containing `clips.json` and a `vault/` folder.
    static func export(
        indexURL: URL,
        vaultURL: URL,
        to destinationZIP: URL,
        fileManager: FileManager = .default
    ) throws {
        let staging = fileManager.temporaryDirectory
            .appendingPathComponent("zinc-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }

        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        let stagedIndex = staging.appendingPathComponent(indexFileName)
        if fileManager.fileExists(atPath: indexURL.path) {
            try fileManager.copyItem(at: indexURL, to: stagedIndex)
        } else {
            let empty = try ClipCodec.encode([])
            try empty.write(to: stagedIndex, options: .atomic)
        }

        let stagedVault = staging.appendingPathComponent(vaultFolderName, isDirectory: true)
        try fileManager.createDirectory(at: stagedVault, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: vaultURL.path) {
            try VaultFileManager.copyVaultContents(from: vaultURL, to: stagedVault, fileManager: fileManager)
        }

        if fileManager.fileExists(atPath: destinationZIP.path) {
            try fileManager.removeItem(at: destinationZIP)
        }

        try runDitto(arguments: ["-c", "-k", "--sequesterRsrc", staging.path, destinationZIP.path])
    }

    /// Restores `clips.json` and vault files from a Zinc export archive.
    /// Returns the decoded clips from the archive index.
    @discardableResult
    static func importArchive(
        from zipURL: URL,
        indexURL: URL,
        vaultURL: URL,
        fileManager: FileManager = .default
    ) throws -> [Clip] {
        let extractRoot = fileManager.temporaryDirectory
            .appendingPathComponent("zinc-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: extractRoot) }

        try fileManager.createDirectory(at: extractRoot, withIntermediateDirectories: true)
        try runDitto(arguments: ["-x", "-k", zipURL.path, extractRoot.path])

        guard let payload = findPayload(in: extractRoot, fileManager: fileManager) else {
            throw ZincError.archiveFailed(message: "Archive is missing clips.json or a vault folder")
        }

        let clips: [Clip]
        do {
            let data = try Data(contentsOf: payload.indexURL)
            clips = try ClipCodec.decode(data)
        } catch {
            throw ZincError.archiveFailed(message: "Could not read clips.json: \(error.localizedDescription)")
        }

        try fileManager.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        try VaultFileManager.clearVaultContents(at: vaultURL, fileManager: fileManager)
        try VaultFileManager.copyVaultContents(from: payload.vaultURL, to: vaultURL, fileManager: fileManager)

        let indexDirectory = indexURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: indexDirectory, withIntermediateDirectories: true)
        let tempIndex = indexURL.appendingPathExtension("import-tmp")
        try fileManager.copyItem(at: payload.indexURL, to: tempIndex)
        if fileManager.fileExists(atPath: indexURL.path) {
            try fileManager.removeItem(at: indexURL)
        }
        try fileManager.moveItem(at: tempIndex, to: indexURL)

        return clips
    }

    // MARK: - Helpers

    private struct Payload {
        let indexURL: URL
        let vaultURL: URL
    }

    private static func findPayload(in extractRoot: URL, fileManager: FileManager) -> Payload? {
        // ditto --keepParent nests the staging folder name; also accept a flat layout.
        let candidates: [URL] = {
            var urls = [extractRoot]
            if let children = try? fileManager.contentsOfDirectory(
                at: extractRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                urls.append(contentsOf: children.filter { url in
                    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                })
            }
            return urls
        }()

        for root in candidates {
            let index = root.appendingPathComponent(indexFileName)
            let vault = root.appendingPathComponent(vaultFolderName, isDirectory: true)
            if fileManager.fileExists(atPath: index.path),
               fileManager.fileExists(atPath: vault.path)
            {
                return Payload(indexURL: index, vaultURL: vault)
            }
        }
        return nil
    }

    private static func runDitto(arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw ZincError.archiveFailed(message: error.localizedDescription)
        }

        guard process.terminationStatus == 0 else {
            let data = stderr.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ZincError.archiveFailed(
                message: message?.isEmpty == false ? message! : "ditto exited with status \(process.terminationStatus)"
            )
        }
    }
}
