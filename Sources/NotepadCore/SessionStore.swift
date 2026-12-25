import Foundation

public struct TabState: Codable, Equatable {
    public var id: UUID
    public var name: String
    public var path: String?
    public var encoding: TextEncoding
    public var lineEnding: LineEnding
    public var isDirty: Bool
    public var diskDate: Date?
    public var cursor: Int
    public var showsTable: Bool

    public init(name: String, path: String? = nil, encoding: TextEncoding = .utf8,
                lineEnding: LineEnding = .lf, isDirty: Bool = false, diskDate: Date? = nil) {
        self.id = UUID()
        self.name = name
        self.path = path
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.isDirty = isDirty
        self.diskDate = diskDate
        self.cursor = 0
        self.showsTable = false
    }
}

public struct Session: Codable, Equatable {
    public var tabs: [TabState] = []
    public var selected: Int = 0
    public var fontSize: Double = 13
    public var wordWrap: Bool = true
    public var recent: [String] = []
    public init() {}
}

/// Keeps the open tabs on disk: one manifest plus one backup file per tab.
public final class SessionStore {
    public let directory: URL
    private var backups: URL { directory.appendingPathComponent("backups", isDirectory: true) }
    private var manifest: URL { directory.appendingPathComponent("session.json") }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
    }

    private func backupURL(_ id: UUID) -> URL {
        backups.appendingPathComponent(id.uuidString + ".txt")
    }

    /// `changed` holds the text of tabs edited since the last successful save.
    /// Order matters: texts first, then the manifest, then removal of closed tabs,
    /// so an interruption at any point leaves a loadable session.
    public func save(_ session: Session, changed: [UUID: String]) throws {
        for (id, text) in changed {
            try Data(text.utf8).write(to: backupURL(id), options: .atomic)
        }
        try JSONEncoder().encode(session).write(to: manifest, options: .atomic)

        let live = Set(session.tabs.map { $0.id.uuidString + ".txt" })
        for file in (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []
        where file.hasSuffix(".txt") && !live.contains(file) {
            try? FileManager.default.removeItem(at: backups.appendingPathComponent(file))
        }
    }

    public func load() -> (session: Session, texts: [UUID: String]) {
        var texts: [UUID: String] = [:]
        if let data = try? Data(contentsOf: manifest) {
            if let session = try? JSONDecoder().decode(Session.self, from: data) {
                for tab in session.tabs {
                    if let d = try? Data(contentsOf: backupURL(tab.id)) {
                        texts[tab.id] = String(decoding: d, as: UTF8.self)
                    }
                }
                return (session, texts)
            }
            // Unreadable manifest: keep a copy for inspection.
            let aside = directory.appendingPathComponent("session-damaged-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: manifest, to: aside)
        }
        // No usable manifest: bring back every backup as an unsaved tab.
        var session = Session()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []
        for file in files.sorted() where file.hasSuffix(".txt") {
            guard let id = UUID(uuidString: String(file.dropLast(4))),
                  let d = try? Data(contentsOf: backups.appendingPathComponent(file)) else { continue }
            var tab = TabState(name: "recovered \(session.tabs.count + 1)", isDirty: true)
            tab.id = id
            session.tabs.append(tab)
            texts[id] = String(decoding: d, as: UTF8.self)
        }
        return (session, texts)
    }
}
