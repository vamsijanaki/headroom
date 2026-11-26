import Foundation

public enum SectionID: String, CaseIterable, Identifiable, Sendable, Codable {
    case overview, caches, projects, xcode, android, docker, aiData, databases, devEnv
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .caches: "Package Caches"
        case .projects: "Project Junk"
        case .xcode: "Xcode & Simulators"
        case .android: "Android"
        case .docker: "Docker"
        case .aiData: "AI & Editor Data"
        case .databases: "Local Databases"
        case .devEnv: "Dev Environment"
        }
    }

    public var symbol: String {
        switch self {
        case .overview: "internaldrive.fill"
        case .caches: "shippingbox.fill"
        case .projects: "folder.fill"
        case .xcode: "hammer.fill"
        case .android: "apps.iphone"
        case .docker: "cube.box.fill"
        case .aiData: "sparkles"
        case .databases: "cylinder.split.1x2.fill"
        case .devEnv: "stethoscope"
        }
    }

    public var blurb: String {
        switch self {
        case .overview: "How full the disk is, what macOS can purge by itself, and the snapshots that hold deleted files."
        case .caches: "Download caches kept by package managers. Safe to clear: tools download again what they need."
        case .projects: "Dependencies and build output inside your projects. Rebuilt with one install or build command."
        case .xcode: "Build products, archives, device support files, simulator devices and runtimes."
        case .android: "Emulators (AVDs), system images and SDK packages."
        case .docker: "Images, containers, volumes and build cache, as Docker reports them."
        case .aiData: "Claude Code transcripts, Cursor and VS Code workspace data, Hugging Face models. These are your data: only removed when you pick them."
        case .databases: "Postgres, MySQL and Redis servers on this Mac, and how big each database is."
        case .devEnv: "Installed runtimes, versions, and what is listening on your dev ports."
        }
    }

    /// Sections whose items are cleanable (shown with a reclaimable total).
    public var isCleanable: Bool { ![.overview, .databases, .devEnv].contains(self) }
}

public enum Risk: Int, Sendable, Codable, Comparable {
    /// Regenerated automatically (caches, build output).
    case safe
    /// Regenerable but costs time or bandwidth (simulator runtimes, system images).
    case moderate
    /// Your data (transcripts, archives, volumes, databases). Never pre-selected.
    case data
    public static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .safe: "Regenerates"
        case .moderate: "Re-download"
        case .data: "Your data"
        }
    }
}

public struct Badge: Hashable, Sendable {
    public enum Tone: Sendable { case neutral, info, good, warning, danger }
    public var text: String
    public var tone: Tone
    public init(_ text: String, _ tone: Tone = .neutral) { self.text = text; self.tone = tone }
}

public struct CommandSpec: Hashable, Sendable {
    public var tool: String
    public var arguments: [String]
    public var timeout: TimeInterval
    public init(_ tool: String, _ arguments: [String], timeout: TimeInterval = 600) {
        self.tool = tool; self.arguments = arguments; self.timeout = timeout
    }
    public var display: String {
        ([tool] + arguments.map { $0.contains(" ") ? "\"\($0)\"" : $0 }).joined(separator: " ")
    }
}

public struct DatabaseTarget: Hashable, Sendable {
    public enum Engine: String, Sendable { case postgres = "PostgreSQL", mysql = "MySQL", redis = "Redis" }
    public var engine: Engine
    public var database: String
    /// Data directory the running server must report before anything is dropped.
    public var dataDirectory: String
    public var port: Int
    public var socketDirectory: String?
    public var user: String?

    public init(engine: Engine, database: String, dataDirectory: String, port: Int, socketDirectory: String? = nil, user: String? = nil) {
        self.engine = engine; self.database = database; self.dataDirectory = dataDirectory; self.port = port; self.socketDirectory = socketDirectory; self.user = user
    }
}

public enum CleanAction: Hashable, Sendable {
    /// Move these paths to the Trash (recoverable).
    case trash([String])
    /// Run the tool's own clean command. `frees` lists paths whose size the command reclaims.
    case command(CommandSpec)
    /// DROP DATABASE after re-identifying the server. Always needs typed confirmation.
    case dropDatabase(DatabaseTarget)
    /// Send SIGTERM to a process the user owns.
    case stopProcess(pid: Int32)

    public var verb: String {
        switch self {
        case .trash: "Move to Trash"
        case .command(let c): "Run \(c.display)"
        case .dropDatabase(let t): "DROP DATABASE \(t.database)"
        case .stopProcess(let pid): "Stop process \(pid)"
        }
    }

    public var shortVerb: String {
        switch self {
        case .trash: "Trash"
        case .command: "Command"
        case .dropDatabase: "Drop"
        case .stopProcess: "Stop"
        }
    }
}

public struct CleanupItem: Identifiable, Hashable, Sendable {
    public var id: String
    public var section: SectionID
    public var title: String
    public var subtitle: String?
    public var path: String?
    public var bytes: Int64
    public var lastModified: Date?
    /// Grouping key (project, category). Items with the same group are shown together.
    public var group: String?
    public var groupDetail: String?
    public var groupDate: Date?
    public var symbol: String?
    public var badges: [Badge]
    public var risk: Risk
    public var action: CleanAction?
    /// Why the action is unavailable (e.g. "Booted", "In use").
    public var blockedReason: String?
    public var note: String?

    public init(id: String, section: SectionID, title: String, subtitle: String? = nil, path: String? = nil,
                bytes: Int64, lastModified: Date? = nil, group: String? = nil, groupDetail: String? = nil,
                groupDate: Date? = nil, symbol: String? = nil, badges: [Badge] = [], risk: Risk = .safe,
                action: CleanAction? = nil, blockedReason: String? = nil, note: String? = nil) {
        self.id = id; self.section = section; self.title = title; self.subtitle = subtitle; self.path = path
        self.bytes = bytes; self.lastModified = lastModified; self.group = group; self.groupDetail = groupDetail
        self.groupDate = groupDate; self.symbol = symbol; self.badges = badges; self.risk = risk
        self.action = action; self.blockedReason = blockedReason; self.note = note
    }

    public var isActionable: Bool { action != nil && blockedReason == nil }
}

public struct InfoRow: Hashable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var value: String
    public init(_ label: String, _ value: String) { self.label = label; self.value = value }
}

public struct SectionReport: Sendable {
    public var section: SectionID
    public var items: [CleanupItem] = []
    public var info: [InfoRow] = []
    public var notes: [String] = []
    public var tips: [String] = []
    public var scannedAt = Date()

    public init(section: SectionID) { self.section = section }

    public var reclaimableBytes: Int64 { items.filter { $0.action != nil }.reduce(0) { $0 + $1.bytes } }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// Progress callback: message plus optional fraction 0...1.
public typealias ProgressHandler = @Sendable (String, Double?) -> Void

public protocol SectionScanner: Sendable {
    var section: SectionID { get }
    func scan(progress: @escaping ProgressHandler) async throws -> SectionReport
}
