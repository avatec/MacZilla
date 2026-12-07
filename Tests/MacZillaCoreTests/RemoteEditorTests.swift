import Foundation
import Testing
@testable import MacZillaCore

@Suite struct RemoteEditorTests {
    private final class Box: @unchecked Sendable {
        let lock = NSLock(); var uploads: [String] = []; var errors = 0
        func add(_ s: String) { lock.withLock { uploads.append(s) } }
    }

    @Test func downloadEditUploadCycle() async throws {
        let root = NSTemporaryDirectory() + "mzedit-\(UUID().uuidString)"
        let remoteDir = root + "/remote", cache = root + "/cache"
        try FileManager.default.createDirectory(atPath: remoteDir, withIntermediateDirectories: true)
        try "v1".write(toFile: remoteDir + "/notes.txt", atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: root) }

        let provider = LocalProvider()
        let box = Box()
        let editor = RemoteEditor(cacheRoot: URL(fileURLWithPath: cache), interval: .milliseconds(50),
                                  onChange: { s in
            box.add(try String(contentsOf: s.localURL, encoding: .utf8))
            try await Transfer.copy(from: LocalProvider(), s.localURL.path, to: s.provider,
                                    PathUtil.parent(s.remotePath), policy: .overwrite)
        })
        let session = try await editor.download(provider, remoteDir + "/notes.txt")
        #expect(session.name == "notes.txt")
        #expect(try String(contentsOf: session.localURL, encoding: .utf8) == "v1")
        await editor.watch(session)
        #expect(await editor.existingSession(provider: provider, path: remoteDir + "/notes.txt") != nil)

        await editor.poll()
        #expect(box.uploads.isEmpty)

        try "v2 dłuższe".write(to: session.localURL, atomically: true, encoding: .utf8)
        await editor.poll()            // wykrycie zmiany
        #expect(box.uploads.isEmpty)
        await editor.poll()            // stabilna – wysyłka
        #expect(box.uploads == ["v2 dłuższe"])
        #expect(try String(contentsOfFile: remoteDir + "/notes.txt", encoding: .utf8) == "v2 dłuższe")
        await editor.poll()
        #expect(box.uploads.count == 1)

        await editor.stopAll()
        #expect(!FileManager.default.fileExists(atPath: session.localURL.path))
    }

    @Test func directoryCannotBeDownloaded() async throws {
        let editor = RemoteEditor(cacheRoot: URL(fileURLWithPath: NSTemporaryDirectory() + "mzedit-x"), onChange: { _ in })
        await #expect(throws: FileProviderError.self) { _ = try await editor.download(LocalProvider(), NSTemporaryDirectory()) }
    }

    @Test func downloadOrRefreshOverwritesExistingSessionWithoutReupload() async throws {
        let root = NSTemporaryDirectory() + "mzedit-refresh-\(UUID().uuidString)"
        let remoteDir = root + "/remote", cache = root + "/cache"
        try FileManager.default.createDirectory(atPath: remoteDir, withIntermediateDirectories: true)
        let remoteFile = remoteDir + "/index.php"
        try "v1".write(toFile: remoteFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: root) }

        let provider = LocalProvider()
        let box = Box()
        let editor = RemoteEditor(cacheRoot: URL(fileURLWithPath: cache), interval: .milliseconds(50),
                                  onChange: { s in
            box.add(try String(contentsOf: s.localURL, encoding: .utf8))
            try await Transfer.copy(from: LocalProvider(), s.localURL.path, to: s.provider,
                                    PathUtil.parent(s.remotePath), policy: .overwrite)
        })

        let first = try await editor.downloadOrRefresh(provider, remoteFile, watch: true)
        #expect(try String(contentsOf: first.localURL, encoding: .utf8) == "v1")

        // Plik zmienia się na serwerze (nowsza wersja).
        try "v2 aktualny stan z serwera".write(toFile: remoteFile, atomically: true, encoding: .utf8)

        // Ponowne otwarcie / pobranie musi nadpisać lokalną kopię i nie uruchomić zwrotnego uploadu.
        let refreshed = try await editor.downloadOrRefresh(provider, remoteFile, watch: true)
        #expect(refreshed.id == first.id)
        #expect(refreshed.localURL == first.localURL)
        #expect(try String(contentsOf: refreshed.localURL, encoding: .utf8) == "v2 aktualny stan z serwera")

        await editor.poll()
        await editor.poll()
        #expect(box.uploads.isEmpty)

        // Kolejna lokalna edycja nadal wysyła się na serwer.
        try "v3 lokalna zmiana".write(to: refreshed.localURL, atomically: true, encoding: .utf8)
        await editor.poll()
        await editor.poll()
        #expect(box.uploads == ["v3 lokalna zmiana"])
        #expect(try String(contentsOfFile: remoteFile, encoding: .utf8) == "v3 lokalna zmiana")

        await editor.stopAll()
    }

    @Test func downloadOrRefreshForPreviewAlwaysFetchesLatest() async throws {
        let root = NSTemporaryDirectory() + "mzedit-preview-\(UUID().uuidString)"
        let remoteDir = root + "/remote", cache = root + "/cache"
        try FileManager.default.createDirectory(atPath: remoteDir, withIntermediateDirectories: true)
        let remoteFile = remoteDir + "/status.txt"
        try "stan 1".write(toFile: remoteFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: root) }

        let provider = LocalProvider()
        let editor = RemoteEditor(cacheRoot: URL(fileURLWithPath: cache), interval: .milliseconds(50),
                                  onChange: { _ in })

        _ = try await editor.downloadOrRefresh(provider, remoteFile, watch: true)
        try "stan 2".write(toFile: remoteFile, atomically: true, encoding: .utf8)

        let preview = try await editor.downloadOrRefresh(provider, remoteFile, watch: false)
        #expect(try String(contentsOf: preview.localURL, encoding: .utf8) == "stan 2")

        await editor.stopAll()
    }
}
