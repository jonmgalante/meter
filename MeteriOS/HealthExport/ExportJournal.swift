import Foundation

@MainActor final class ExportJournal {
    struct Contents: Codable {
        var version = 1
        var automatic = false
        var entries: [UUID: ExportEntry] = [:]
    }

    private let url: URL
    init(url: URL) { self.url = url }
    convenience init() {
        self.init(url: URL.applicationSupportDirectory.appending(path: "MeterHealthExports/receipts.json"))
    }

    func read() throws -> Contents {
        do {
            let contents = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: url))
            guard contents.version == 1 else { throw ExportFailure("Unsupported Health export receipts. The file was retained.") }
            return contents
        } catch let err as CocoaError where err.code == .fileReadNoSuchFile {
            return Contents()
        }
    }

    func update(_ body: (inout Contents) throws -> Void) throws {
        var contents = try read()
        try body(&contents)
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        try JSONEncoder().encode(contents).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func set(_ entry: ExportEntry, for id: UUID) throws {
        try update { $0.entries[id] = entry }
    }
}
