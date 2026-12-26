import Foundation
import SQLite3

/// One atomic file per report. The SwiftData store from 0.1 stays read-only.
@MainActor
final class RunStore {
    private let directory: URL?
    private var inMemoryRuns: [UUID: AnalysisRun] = [:]
    private(set) var warnings: [String] = []

    init(inMemory: Bool = false, directory: URL? = nil) throws {
        if inMemory {
            self.directory = nil
        } else {
            let folder = (directory ?? Self.defaultDirectory()).appendingPathComponent("Reports", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            self.directory = folder
        }
    }

    static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TradingAgentMac", isDirectory: true)
    }

    func save(_ run: AnalysisRun) throws {
        guard let directory else {
            inMemoryRuns[run.id] = run
            return
        }
        let url = directory.appendingPathComponent(run.id.uuidString).appendingPathExtension("json")
        try JSONEncoder().encode(run).write(to: url, options: .atomic)
    }

    func loadAll() throws -> [AnalysisRun] {
        warnings = []
        var runs = inMemoryRuns
        if let directory {
            let legacy = directory.deletingLastPathComponent().appendingPathComponent("runs.store")
            if FileManager.default.fileExists(atPath: legacy.path) {
                do { try readLegacy(legacy, into: &runs) }
                catch { warnings.append("Не удалось прочитать часть истории версии 0.1. Файл runs.store сохранён.") }
            }
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                   options: .skipsHiddenFiles)
            var skipped = 0
            for file in files where file.pathExtension == "json" {
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      let data = try? Data(contentsOf: file),
                      let run = try? JSONDecoder().decode(AnalysisRun.self, from: data), id == run.id
                else { skipped += 1; continue }
                runs[id] = run
            }
            if skipped > 0 { warnings.append("Не удалось прочитать отчётов: \(skipped). Файлы сохранены.") }
        }
        return runs.values.sorted { $0.createdAt > $1.createdAt }
    }

    private func readLegacy(_ url: URL, into runs: inout [UUID: AnalysisRun]) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let failure = CocoaError(.fileReadCorruptFile)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "SELECT ZPAYLOAD FROM ZSTOREDRUN", -1, &statement, nil) == SQLITE_OK
        else { throw failure }
        var skipped = false
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let bytes = sqlite3_column_blob(statement, 0),
                      let run = try? JSONDecoder().decode(AnalysisRun.self, from:
                        Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
                else { skipped = true; continue }
                runs[run.id] = run
            case SQLITE_DONE:
                if skipped { throw failure }
                return
            default: throw failure
            }
        }
    }
}
