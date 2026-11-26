import Foundation
import HeadroomCore

/// Made-up data for screenshots (`Headroom --demo`), so README images never show real project or client names.
/// Every action in demo mode is blocked.
enum DemoData {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("--demo") }

    static let h = "/Users/alex"
    static func ago(_ days: Double) -> Date { Date().addingTimeInterval(-days * 86_400) }
    static let gb: Int64 = 1_000_000_000
    static let mb: Int64 = 1_000_000

    @MainActor static func load(into model: AppModel) {
        model.disk = DiskStatus(volumeName: "Macintosh HD", total: 994 * gb, available: 61 * gb, availableForImportant: 74 * gb,
                                trashBytes: 3_400 * mb,
                                snapshots: [
                                    LocalSnapshot(name: "com.apple.os.update-5F1C0E4A9B2D7781C3A6E0F59D24B8A1C7E3F0965D1B2A48E7C3F06B9D5A2E1F", kind: .osUpdate, purgeable: false),
                                    LocalSnapshot(name: "com.apple.os.update-MSUPrepareUpdate", kind: .osUpdate, purgeable: false),
                                    LocalSnapshot(name: "com.apple.TimeMachine.2026-11-25-091500.local", kind: .timeMachine, purgeable: true, date: ago(1)),
                                ])
        model.quickFree = 74 * gb; model.quickTotal = 994 * gb

        func item(_ s: SectionID, _ title: String, _ sub: String?, _ bytes: Int64, _ days: Double?, group: String? = nil, gdetail: String? = nil,
                  gdate: Date? = nil, symbol: String, badges: [Badge] = [], risk: Risk = .safe, action: CleanAction, blocked: String? = nil,
                  note: String? = nil) -> CleanupItem {
            var action = action
            if case .trash(let p) = action, p == ["x"] {
                let path: String
                if let g = group, s == .projects { path = g + "/" + title }
                else if let sub, sub.hasPrefix("~/") { path = h + sub.dropFirst() }
                else { path = h + "/Library/Developer/Xcode/" + (group ?? "") + "/" + title }
                action = .trash([path])
            }
            return CleanupItem(id: s.rawValue + title + (group ?? "") + (sub ?? ""), section: s, title: title, subtitle: sub, path: nil, bytes: bytes,
                        lastModified: days.map(ago), group: group, groupDetail: gdetail, groupDate: gdate, symbol: symbol,
                        badges: badges, risk: risk, action: action, blockedReason: blocked, note: note)
        }

        var caches = SectionReport(section: .caches)
        caches.items = [
            item(.caches, "Homebrew", "~/Library/Caches/Homebrew", 9_800 * mb, 2, symbol: "mug", badges: [Badge("Own command", .info)], action: .command(CommandSpec("brew", ["cleanup", "--prune=all"])), note: "Also removes old versions of installed formulae."),
            item(.caches, "npm", "~/.npm/_cacache", 7_350 * mb, 0.3, symbol: "shippingbox", badges: [Badge("Own command", .info)], action: .command(CommandSpec("npm", ["cache", "clean", "--force"]))),
            item(.caches, "pnpm store", "~/Library/pnpm/store/v10", 6_120 * mb, 0.5, symbol: "shippingbox", badges: [Badge("Own command", .info)], action: .command(CommandSpec("pnpm", ["store", "prune"]))),
            item(.caches, "Gradle", "~/.gradle/caches, ~/.gradle/wrapper/dists", 5_600 * mb, 12, symbol: "gearshape.2", action: .trash(["\(h)/.gradle/caches"])),
            item(.caches, "CocoaPods", "~/Library/Caches/CocoaPods", 3_900 * mb, 20, symbol: "leaf", badges: [Badge("Own command", .info)], action: .command(CommandSpec("pod", ["cache", "clean", "--all"]))),
            item(.caches, "Yarn", "~/Library/Caches/Yarn/v6", 2_700 * mb, 41, symbol: "shippingbox", badges: [Badge("Own command", .info)], action: .command(CommandSpec("yarn", ["cache", "clean"]))),
            item(.caches, "uv", "~/.cache/uv", 1_900 * mb, 3, symbol: "chevron.left.forwardslash.chevron.right", badges: [Badge("Own command", .info)], action: .command(CommandSpec("uv", ["cache", "clean"]))),
            item(.caches, "Go modules", "~/go/pkg/mod", 1_200 * mb, 9, symbol: "g.circle", badges: [Badge("Own command", .info)], action: .command(CommandSpec("go", ["clean", "-modcache"]))),
            item(.caches, "Playwright browsers", "~/Library/Caches/ms-playwright", 880 * mb, 60, symbol: "theatermasks", risk: .moderate, action: .trash(["x"])),
        ]
        caches.info = [InfoRow("Caches found", "9")]
        model.reports[.caches] = caches

        var projects = SectionReport(section: .projects)
        let projs: [(String, String, Double, [(String, String, String, Int64)])] = [
            ("acme-web", "pnpm", 2, [(".next", ".next cache · rebuild with next build", "bolt", 14_200 * mb), ("node_modules", "node_modules · rebuild with pnpm install", "shippingbox", 1_900 * mb)]),
            ("fieldnotes-mobile", "npm", 210, [("node_modules", "node_modules · rebuild with npm install", "shippingbox", 3_400 * mb), ("ios/Pods", "CocoaPods · rebuild with pod install", "leaf", 2_100 * mb), ("ios/build", "Xcode build output", "hammer", 4_800 * mb), ("android/app/build", "Gradle build output", "gearshape.2", 3_900 * mb), ("android/.gradle", "Gradle project cache", "gearshape.2", 620 * mb)]),
            ("billing-api", "npm", 95, [("node_modules", "node_modules · rebuild with npm install", "shippingbox", 1_300 * mb), ("dist", "dist (build output)", "archivebox", 140 * mb)]),
            ("rust-indexer", "", 400, [("target", "Rust target · rebuild with cargo build", "gearshape", 6_700 * mb)]),
            ("marketing-site", "Yarn", 330, [("node_modules", "node_modules · rebuild with yarn install", "shippingbox", 980 * mb), (".turbo", ".turbo cache", "bolt", 410 * mb)]),
            ("design-system", "pnpm", 14, [("node_modules", "node_modules · rebuild with pnpm install", "shippingbox", 720 * mb), ("storybook-static", "dist (build output)", "archivebox", 90 * mb)]),
            ("ml-playground", "", 160, [(".venv", "Python virtualenv · rebuild with uv sync", "chevron.left.forwardslash.chevron.right", 2_300 * mb)]),
        ]
        for (name, pm, days, folders) in projs {
            let path = "~/Projects/\(name)"
            for (rel, sub, sym, bytes) in folders {
                var badges: [Badge] = []
                if days > 180 { badges.append(Badge("Inactive \(Int(days / 30)) mo", .warning)) }
                else if days > 60 { badges.append(Badge("Quiet \(Int(days / 30)) mo", .neutral)) }
                projects.items.append(item(.projects, rel, sub, bytes, days, group: "\(h)/Projects/\(name)",
                                           gdetail: pm.isEmpty ? path : "\(path) · \(pm)", gdate: ago(days), symbol: sym, badges: badges,
                                           risk: rel == ".venv" ? .moderate : .safe, action: .trash(["x"])))
            }
        }
        projects.info = [InfoRow("Projects", "7"), InfoRow("Folders", "\(projects.items.count)"), InfoRow("Scanned", "~/Projects")]
        projects.tips = ["3 projects use npm or Yarn and hold 5.68 GB of node_modules. pnpm keeps one copy of each package on disk and hard-links it into every project, which usually cuts this by more than half. To convert a project: `corepack enable pnpm && pnpm import && rm -rf node_modules && pnpm install`."]
        model.reports[.projects] = projects

        var xcode = SectionReport(section: .xcode)
        let simGroup = "Simulator devices", simDetail = "Each device keeps its own apps and data. Custom-named devices are usually set up for a project."
        xcode.items = [
            item(.xcode, "iPhone 17 Pro", "iOS 26.5 · 3F2A91C0", 6_100 * mb, 0.1, group: simGroup, gdetail: simDetail, symbol: "iphone", badges: [Badge("Booted", .good)], risk: .moderate, action: .command(CommandSpec("xcrun", ["simctl", "delete", "28759F66-010D-4659-8418-C64E409A39C0"])), blocked: "Shut the simulator down first"),
            item(.xcode, "Fieldnotes App Store 6.9", "iOS 26.5 · iPhone 17 Pro Max · 9C04B7E2", 3_700 * mb, 6, group: simGroup, gdetail: simDetail, symbol: "iphone", badges: [Badge("Custom name · probably in use", .info)], risk: .data, action: .command(CommandSpec("xcrun", ["simctl", "delete", "E39EBCAD-8CA1-464A-9299-5CA4C2E9CF8D"]))),
            item(.xcode, "iPad Pro 13-inch (M5)", "iOS 26.0 · 51D7AA03", 2_900 * mb, 140, group: simGroup, gdetail: simDetail, symbol: "ipad", risk: .moderate, action: .command(CommandSpec("xcrun", ["simctl", "delete", "4BBCE68E-1F7C-4BEB-AC19-74170F83C109"]))),
            item(.xcode, "iPhone 16e", "iOS 18.6 · 0B8E44F1", 2_400 * mb, 260, group: simGroup, gdetail: simDetail, symbol: "iphone", risk: .moderate, action: .command(CommandSpec("xcrun", ["simctl", "delete", "06A68851-8457-4415-AFFB-F3C8BD841CDE"]))),
            item(.xcode, "Unavailable simulators (4)", "Devices whose runtime is no longer installed", 5_200 * mb, nil, group: simGroup, gdetail: simDetail, symbol: "xmark.octagon", action: .command(CommandSpec("xcrun", ["simctl", "delete", "unavailable"]))),
            item(.xcode, "iOS 18.6", "Build 22G86 · its devices are deleted with it", 8_400 * mb, 260, group: "Simulator runtimes", gdetail: "Runtimes are re-downloadable from Xcode › Settings › Components.", symbol: "cpu", badges: [Badge("1 device")], risk: .moderate, action: .command(CommandSpec("xcrun", ["simctl", "runtime", "delete", "C71FBDF4-C636-4A0E-8F16-EBD23C92E9CA"]))),
            item(.xcode, "iOS 26.0", "Build 23A339", 8_100 * mb, 140, group: "Simulator runtimes", gdetail: "Runtimes are re-downloadable from Xcode › Settings › Components.", symbol: "cpu", badges: [Badge("1 device")], risk: .moderate, action: .command(CommandSpec("xcrun", ["simctl", "runtime", "delete", "0E71010D-F9B0-432E-8AEB-9EE2B267BB35"]))),
            item(.xcode, "FieldnotesMobile", "~/Projects/fieldnotes-mobile/ios/FieldnotesMobile.xcworkspace", 7_900 * mb, 210, group: "DerivedData", gdetail: "Build products and indexes. Xcode rebuilds them.", symbol: "hammer", action: .trash(["x"])),
            item(.xcode, "AcmeKit", "~/Projects/old/AcmeKit.xcodeproj", 2_200 * mb, 380, group: "DerivedData", gdetail: "Build products and indexes. Xcode rebuilds them.", symbol: "hammer", badges: [Badge("Project gone", .warning)], action: .trash(["x"])),
            item(.xcode, "iPhone18,1 26.4 (23E244)", "iOS DeviceSupport", 5_900 * mb, 95, group: "Device support", gdetail: "Debug symbols copied from your devices. Xcode copies them again when you plug a device in.", symbol: "iphone.gen3", action: .trash(["x"])),
            item(.xcode, "Fieldnotes", "Version 2.4 (118)", 640 * mb, 70, group: "Archives", gdetail: "Each archive keeps the dSYMs needed to read crash reports for that build.", symbol: "archivebox", badges: [Badge("Keep shipped builds", .info)], risk: .data, action: .trash(["x"])),
        ]
        xcode.info = [InfoRow("Xcode", "Xcode 27.2 · Build version 27B52")]
        model.reports[.xcode] = xcode

        var android = SectionReport(section: .android)
        android.items = [
            item(.android, "Pixel 9 Pro", "Image: system-images/android-36/google_apis/arm64-v8a/", 14_800 * mb, 30, group: "Emulators (AVDs)", gdetail: "Each emulator keeps its own disk image, apps and snapshots.", symbol: "smartphone", risk: .data, action: .trash(["x"])),
            item(.android, "Pixel 6 API 33", "Image: system-images/android-33/google_apis/arm64-v8a/", 6_200 * mb, 300, group: "Emulators (AVDs)", gdetail: "Each emulator keeps its own disk image, apps and snapshots.", symbol: "smartphone", badges: [Badge("System image missing", .warning)], risk: .data, action: .trash(["x"])),
            item(.android, "android-36 · google_apis · arm64-v8a", "system-images;android-36;google_apis;arm64-v8a", 4_600 * mb, 30, group: "System images", gdetail: "Re-installable from Android Studio's SDK Manager.", symbol: "square.stack.3d.down.right", badges: [Badge("Used by an emulator", .info)], risk: .moderate, action: .command(CommandSpec("sdkmanager", ["--sdk_root=/Users/alex/Library/Android/sdk", "--uninstall", "system-images;android-36;google_apis;arm64-v8a"]))),
            item(.android, "android-34 · google_apis_playstore · arm64-v8a", "system-images;android-34;google_apis_playstore;arm64-v8a", 7_300 * mb, 400, group: "System images", gdetail: "Re-installable from Android Studio's SDK Manager.", symbol: "square.stack.3d.down.right", badges: [Badge("No emulator uses it")], risk: .moderate, action: .command(CommandSpec("sdkmanager", ["--sdk_root=/Users/alex/Library/Android/sdk", "--uninstall", "system-images;android-34;google_apis_playstore;arm64-v8a"]))),
            item(.android, "NDK 26.1.10909125", "ndk;26.1.10909125", 2_600 * mb, 380, group: "SDK packages", gdetail: "Re-installable from Android Studio's SDK Manager.", symbol: "square.stack.3d.down.right", badges: [Badge("Also in another SDK", .warning)], risk: .moderate, action: .command(CommandSpec("sdkmanager", ["--sdk_root=/Users/alex/Library/Android/sdk", "--uninstall", "ndk;26.1.10909125"]))),
        ]
        android.info = [InfoRow("SDK ~/Library/Android/sdk", "21.4 GB"), InfoRow("Emulators", "2")]
        model.reports[.android] = android

        var docker = SectionReport(section: .docker)
        docker.items = [
            item(.docker, "Build cache", "212 total, 0 active, 9.8GB in all", 9_800 * mb, nil, symbol: "hammer", action: .command(CommandSpec("docker", ["builder", "prune", "-a", "-f"]))),
            item(.docker, "Unused images", "31 total, 6 active, 18.2GB in all", 11_400 * mb, nil, symbol: "square.stack.3d.up", risk: .moderate, action: .command(CommandSpec("docker", ["image", "prune", "-a", "-f"]))),
            item(.docker, "Unused volumes", "14 total, 5 active, 4.1GB in all", 2_900 * mb, nil, symbol: "externaldrive", badges: [Badge("May hold data", .warning)], risk: .data, action: .command(CommandSpec("docker", ["volume", "prune", "-a", "-f"]))),
        ]
        docker.info = [InfoRow("Images", "31 total · 6 active · 18.2GB"), InfoRow("Local Volumes", "14 total · 5 active · 4.1GB")]
        model.reports[.docker] = docker

        var ai = SectionReport(section: .aiData)
        let cc = "Claude Code transcripts", ccd = "Your chat history per project, used by --resume and the desktop app."
        ai.items = [
            item(.aiData, "~/Projects/acme-web", "~/.claude/projects/-Users-alex-Projects-acme-web", 6_400 * mb, 0.2, group: cc, gdetail: ccd, symbol: "text.bubble", badges: [Badge("42 sessions")], risk: .data, action: .trash(["x"])),
            item(.aiData, "~/Projects/fieldnotes-mobile", "~/.claude/projects/-Users-alex-Projects-fieldnotes-mobile", 3_100 * mb, 200, group: cc, gdetail: ccd, symbol: "text.bubble", badges: [Badge("17 sessions")], risk: .data, action: .trash(["x"])),
            item(.aiData, "~/Projects/old-prototype", "~/.claude/projects/-Users-alex-Projects-old-prototype", 900 * mb, 320, group: cc, gdetail: ccd, symbol: "text.bubble", badges: [Badge("6 sessions"), Badge("Folder gone", .warning)], risk: .data, action: .trash(["x"])),
            item(.aiData, "~/Projects/acme-web", "Cursor workspace · 0a91c2fe", 2_700 * mb, 1, group: "Cursor workspace storage", gdetail: "Per-folder state: chat history, indexes, open editors.", symbol: "macwindow", risk: .data, action: .trash(["x"])),
            item(.aiData, "meta-llama/Llama-3.2-3B-Instruct", "Model", 6_400 * mb, 90, group: "Hugging Face cache", gdetail: "Downloaded again on next use.", symbol: "brain", risk: .moderate, action: .trash(["x"])),
            item(.aiData, "Cursor · CachedData", "~/Library/Application Support/Cursor/CachedData", 1_100 * mb, 5, group: "Editor caches", gdetail: "Safe to clear while the editor is closed.", symbol: "tray.full", action: .trash(["x"])),
        ]
        ai.notes = ["Nothing here is selected for you. These folders hold your history; pick only what you no longer need."]
        model.reports[.aiData] = ai

        func target(_ name: String) -> DatabaseTarget { DatabaseTarget(engine: .postgres, database: name, dataDirectory: "/opt/homebrew/var/postgresql@17", port: 5432, socketDirectory: "/tmp", user: "alex") }
        model.servers = [
            DatabaseServer(engine: .postgres, name: "postgresql@17", source: "Homebrew", version: "17", dataDirectory: "/opt/homebrew/var/postgresql@17", port: 5432, isRunning: true, pid: 812, identified: true, statusNote: "Running on port 5432 · verified", dataBytes: 31_400 * mb, databases: [
                DatabaseInfo(name: "acme_test_run_118", oid: "1", bytes: 9_800 * mb, lastModified: ago(41), isSystem: false, dropTarget: target("acme_test_run_118")),
                DatabaseInfo(name: "acme_test_run_117", oid: "2", bytes: 9_600 * mb, lastModified: ago(43), isSystem: false, dropTarget: target("acme_test_run_117")),
                DatabaseInfo(name: "acme_dev", oid: "3", bytes: 6_200 * mb, lastModified: ago(0.1), isSystem: false, dropTarget: target("acme_dev")),
                DatabaseInfo(name: "billing_dev", oid: "4", bytes: 1_900 * mb, lastModified: ago(96), isSystem: false, dropTarget: target("billing_dev")),
                DatabaseInfo(name: "postgres", oid: "5", bytes: 7_600_000, lastModified: ago(2), isSystem: true, dropTarget: nil),
            ]),
            DatabaseServer(engine: .postgres, name: "legacy-pg16", source: "DBngin", version: "16.4", dataDirectory: "\(h)/Library/Application Support/com.tinyapp.DBngin/Engines/postgresql/8A41…", port: 5432, isRunning: false, pid: nil, identified: false, statusNote: "Stopped (left a stale postmaster.pid)", dataBytes: 3_900 * mb, databases: [
                DatabaseInfo(name: "Database OID 16384", oid: "16384", bytes: 3_700 * mb, lastModified: ago(150), isSystem: false, dropTarget: nil),
            ]),
            DatabaseServer(engine: .redis, name: "redis :6379", source: "Homebrew", version: nil, dataDirectory: "/opt/homebrew/var/db/redis", port: 6379, isRunning: true, pid: 815, identified: false, statusNote: "Running on port 6379. Redis has no per-database drop here.", dataBytes: 24 * mb, databases: []),
        ]

        model.devEnv = DevEnvReport(
            runtimes: [
                RuntimeInfo(name: "Node.js", symbol: "hexagon", version: "v24.16.0", path: nil, manager: "nvm", versions: ["v24.16.0", "v22.11.0", "v20.18.1", "v18.20.4"], note: "pnpm 10.4.1"),
                RuntimeInfo(name: "Python", symbol: "chevron.left.forwardslash.chevron.right", version: "Python 3.13.5", path: nil, manager: "uv", versions: ["cpython-3.13.5", "cpython-3.12.9"], note: nil),
                RuntimeInfo(name: "Ruby", symbol: "diamond", version: "ruby 3.3.6", path: nil, manager: "rbenv", versions: ["3.3.6", "3.2.2"], note: nil),
                RuntimeInfo(name: "Java", symbol: "cup.and.saucer", version: "openjdk version \"17.0.19\"", path: nil, manager: nil, versions: [], note: nil),
                RuntimeInfo(name: "Xcode", symbol: "hammer", version: "Xcode 27.2 · Build version 27B52", path: nil, manager: nil, versions: [], note: nil),
                RuntimeInfo(name: "Android SDK", symbol: "apps.iphone", version: "android-36", path: nil, manager: nil, versions: ["android-35", "android-36"], note: "Build tools 35.0.0, 36.0.0"),
                RuntimeInfo(name: "Go", symbol: "g.circle", version: "go1.27.3 darwin/arm64", path: nil, manager: nil, versions: [], note: nil),
                RuntimeInfo(name: "Rust", symbol: "gearshape", version: "rustc 1.100.0", path: nil, manager: nil, versions: [], note: nil),
                RuntimeInfo(name: "Docker", symbol: "cube.box", version: "Docker version 29.1.0", path: nil, manager: nil, versions: [], note: nil),
            ],
            ports: [
                ListeningPort(port: 3000, address: "*", pid: 41210, process: "node", command: "node next dev", cwd: "\(h)/Projects/acme-web", uptime: "02:14:09", uptimeSeconds: 8049, kind: .devServer),
                ListeningPort(port: 5173, address: "127.0.0.1", pid: 39001, process: "node", command: "node vite", cwd: "\(h)/Projects/design-system", uptime: "3-04:11:52", uptimeSeconds: 274_312, kind: .devServer),
                ListeningPort(port: 8000, address: "127.0.0.1", pid: 40011, process: "python3.13", command: "uvicorn app:main --reload", cwd: "\(h)/Projects/ml-playground", uptime: "1-01:02:00", uptimeSeconds: 90_120, kind: .devServer),
                ListeningPort(port: 8081, address: "*", pid: 40990, process: "node", command: "node metro", cwd: "\(h)/Projects/fieldnotes-mobile", uptime: "45:10", uptimeSeconds: 2710, kind: .devServer),
                ListeningPort(port: 5432, address: "127.0.0.1", pid: 812, process: "postgres", command: "/opt/homebrew/opt/postgresql@17/bin/postgres -D /opt/homebrew/var/postgresql@17", cwd: "/opt/homebrew/var/postgresql@17", uptime: "6-02:00:00", uptimeSeconds: 525_600, kind: .database),
                ListeningPort(port: 6379, address: "127.0.0.1", pid: 815, process: "redis-server", command: "redis-server 127.0.0.1:6379", cwd: nil, uptime: "6-02:00:00", uptimeSeconds: 525_600, kind: .database),
            ],
            oldNodeVersions: [
                item(.devEnv, "Node v24.16.0", "~/.nvm/versions/node/v24.16.0", 210 * mb, 20, group: "nvm Node versions", symbol: "hexagon", badges: [Badge("Current", .good)], risk: .moderate, action: .trash(["x"]), blocked: "This is your current or default Node"),
                item(.devEnv, "Node v20.18.1", "~/.nvm/versions/node/v20.18.1", 640 * mb, 300, group: "nvm Node versions", symbol: "hexagon", risk: .moderate, action: .trash(["x"])),
                item(.devEnv, "Node v18.20.4", "~/.nvm/versions/node/v18.20.4", 590 * mb, 420, group: "nvm Node versions", symbol: "hexagon", risk: .moderate, action: .trash(["x"])),
            ])

        let done = ScanState.done(Date().addingTimeInterval(-90))
        for s in SectionID.allCases { model.states[s] = done }
    }
}
