import Foundation

public struct XcodeScanner: SectionScanner {
    public let section = SectionID.xcode
    public init() {}

    var dev: String { NSHomeDirectory() + "/Library/Developer" }

    public func scan(progress: @escaping ProgressHandler) async throws -> SectionReport {
        var report = SectionReport(section: section)
        progress("Reading Xcode folders…", nil)

        // --- Folder-based groups ---
        let derived = FileSize.children("\(dev)/Xcode/DerivedData").filter { FileSize.isDirectory($0) && $0.lastPathComponent != "ModuleCache.noindex" }
        let moduleCache = "\(dev)/Xcode/DerivedData/ModuleCache.noindex"
        let archives = FileSize.children("\(dev)/Xcode/Archives").flatMap { day in
            FileSize.children(day).filter { $0.hasSuffix(".xcarchive") }
        }
        let supportDirs = ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport", "macOS DeviceSupport"]
        let deviceSupport = supportDirs.flatMap { d in FileSize.children("\(dev)/Xcode/\(d)").filter(FileSize.isDirectory).map { (d, $0) } }
        let extras = ["\(dev)/CoreSimulator/Caches", "\(dev)/Xcode/UserData/Previews", "\(dev)/Xcode/Products"].filter(FileSize.exists)

        var paths = derived + archives + deviceSupport.map(\.1) + extras
        if FileSize.exists(moduleCache) { paths.append(moduleCache) }
        let sizes = await FileSize.of(paths) { done, total in
            progress("Measuring Xcode folders (\(done)/\(total))", Double(done) / Double(max(total, 1)) * 0.7)
        }
        try Task.checkCancellation()

        for p in derived {
            let info = NSDictionary(contentsOfFile: p + "/info.plist")
            let workspace = info?["WorkspacePath"] as? String
            var badges: [Badge] = []
            if let w = workspace, !FileSize.exists(w) { badges.append(Badge("Project gone", .warning)) }
            let name = p.lastPathComponent.split(separator: "-").dropLast().joined(separator: "-")
            report.items.append(CleanupItem(
                id: p, section: section, title: name.isEmpty ? p.lastPathComponent : name,
                subtitle: workspace?.abbreviatingHome ?? p.abbreviatingHome, path: p, bytes: sizes[p] ?? 0,
                lastModified: FileSize.newestChildDate(p), group: "DerivedData",
                groupDetail: "Build products and indexes. Xcode rebuilds them.", symbol: "hammer", badges: badges,
                action: .trash([p])))
        }
        if FileSize.exists(moduleCache) {
            report.items.append(CleanupItem(
                id: moduleCache, section: section, title: "Module cache", subtitle: moduleCache.abbreviatingHome,
                path: moduleCache, bytes: sizes[moduleCache] ?? 0, lastModified: FileSize.modificationDate(moduleCache),
                group: "DerivedData", symbol: "square.stack.3d.up", action: .trash([moduleCache])))
        }
        for p in archives {
            let info = NSDictionary(contentsOfFile: p + "/Info.plist")
            let appName = (info?["Name"] as? String) ?? p.lastPathComponent.replacingOccurrences(of: ".xcarchive", with: "")
            let props = info?["ApplicationProperties"] as? [String: Any]
            let version = [props?["CFBundleShortVersionString"] as? String, (props?["CFBundleVersion"] as? String).map { "(\($0))" }]
                .compactMap { $0 }.joined(separator: " ")
            report.items.append(CleanupItem(
                id: p, section: section, title: appName, subtitle: version.isEmpty ? p.abbreviatingHome : "Version \(version)",
                path: p, bytes: sizes[p] ?? 0, lastModified: (info?["CreationDate"] as? Date) ?? FileSize.modificationDate(p),
                group: "Archives", groupDetail: "Each archive keeps the dSYMs needed to read crash reports for that build.",
                symbol: "archivebox", badges: [Badge("Keep shipped builds", .info)], risk: .data, action: .trash([p])))
        }
        for (kind, p) in deviceSupport {
            report.items.append(CleanupItem(
                id: p, section: section, title: p.lastPathComponent, subtitle: kind,
                path: p, bytes: sizes[p] ?? 0, lastModified: FileSize.modificationDate(p),
                group: "Device support", groupDetail: "Debug symbols copied from your devices. Xcode copies them again when you plug a device in.",
                symbol: "iphone.gen3", action: .trash([p])))
        }
        for p in extras {
            let title = p.hasSuffix("Caches") ? "Simulator caches" : p.hasSuffix("Previews") ? "SwiftUI previews" : "Xcode products"
            report.items.append(CleanupItem(
                id: p, section: section, title: title, subtitle: p.abbreviatingHome, path: p, bytes: sizes[p] ?? 0,
                lastModified: FileSize.modificationDate(p), group: "Caches", symbol: "tray.full", action: .trash([p])))
        }

        // --- Simulators via simctl ---
        progress("Asking simctl about simulators…", 0.75)
        if Shell.which("xcrun") != nil {
            await scanSimulators(into: &report)
        }
        try Task.checkCancellation()

        if let v = await Shell.output("xcodebuild", ["-version"]) {
            report.info.append(InfoRow("Xcode", v.replacingOccurrences(of: "\n", with: " · ")))
        }
        report.items.removeAll { $0.bytes <= 0 && $0.action != nil && !$0.id.hasPrefix("simctl.") }
        progress("Done", 1)
        return report
    }

    struct SimDevice: Decodable {
        var udid: String
        var name: String
        var state: String
        var isAvailable: Bool?
        var deviceTypeIdentifier: String?
        var dataPath: String?
        var dataPathSize: Int64?
        var lastBootedAt: String?
        var lastUsedAt: String?
        var availabilityError: String?
    }
    struct DeviceList: Decodable { var devices: [String: [SimDevice]] }
    struct DeviceTypes: Decodable { var devicetypes: [DeviceType] }
    struct DeviceType: Decodable { var identifier: String; var name: String }
    struct Runtime: Decodable {
        var identifier: String
        var runtimeIdentifier: String?
        var version: String?
        var build: String?
        var sizeBytes: Int64?
        var deletable: Bool?
        var lastUsedAt: String?
        var state: String?
        var platformIdentifier: String?
    }

    func scanSimulators(into report: inout SectionReport) async {
        async let devicesJSON = Shell.output("xcrun", ["simctl", "list", "devices", "-j"], timeout: 30)
        async let typesJSON = Shell.output("xcrun", ["simctl", "list", "devicetypes", "-j"], timeout: 30)
        async let runtimesJSON = Shell.output("xcrun", ["simctl", "runtime", "list", "-j"], timeout: 30)
        let iso = ISO8601DateFormatter()

        var typeNames: [String: String] = [:]
        if let t = await typesJSON, let types = try? JSONDecoder().decode(DeviceTypes.self, from: Data(t.utf8)) {
            for d in types.devicetypes { typeNames[d.identifier] = d.name }
        }

        var devicesPerRuntime: [String: Int] = [:]
        var unavailableBytes: Int64 = 0
        var unavailableCount = 0
        if let d = await devicesJSON, let list = try? JSONDecoder().decode(DeviceList.self, from: Data(d.utf8)) {
            for (runtimeKey, devices) in list.devices {
                let runtimeName = Self.runtimeDisplayName(runtimeKey)
                for dev in devices {
                    devicesPerRuntime[runtimeKey, default: 0] += 1
                    let bytes = dev.dataPathSize ?? 0
                    if dev.isAvailable == false { unavailableBytes += bytes; unavailableCount += 1 }
                    let stock = dev.deviceTypeIdentifier.flatMap { typeNames[$0] }
                    let custom = stock != nil && dev.name != stock
                    var badges: [Badge] = []
                    let booted = dev.state == "Booted"
                    if booted { badges.append(Badge("Booted", .good)) }
                    if custom { badges.append(Badge("Custom name · probably in use", .info)) }
                    if dev.isAvailable == false { badges.append(Badge("Unavailable", .danger)) }
                    let last = (dev.lastUsedAt ?? dev.lastBootedAt).flatMap { iso.date(from: $0) }
                    report.items.append(CleanupItem(
                        id: "simctl.device.\(dev.udid)", section: section, title: dev.name,
                        subtitle: [runtimeName, stock != nil && custom ? stock : nil, String(dev.udid.prefix(8))].compactMap { $0 }.joined(separator: " · "),
                        path: dev.dataPath.map { $0.deletingLastPathComponent }, bytes: bytes, lastModified: last,
                        group: "Simulator devices", groupDetail: "Each device keeps its own apps and data. Custom-named devices are usually set up for a project.",
                        symbol: Self.deviceSymbol(dev.deviceTypeIdentifier ?? ""), badges: badges,
                        risk: custom ? .data : .moderate,
                        action: .command(CommandSpec("xcrun", ["simctl", "delete", dev.udid])),
                        blockedReason: booted ? "Shut the simulator down first" : nil))
                }
            }
        }
        if unavailableCount > 0 {
            report.items.append(CleanupItem(
                id: "simctl.unavailable", section: section, title: "Unavailable simulators (\(unavailableCount))",
                subtitle: "Devices whose runtime is no longer installed", bytes: unavailableBytes,
                group: "Simulator devices", symbol: "xmark.octagon",
                action: .command(CommandSpec("xcrun", ["simctl", "delete", "unavailable"]))))
        }

        if let r = await runtimesJSON, let map = try? JSONDecoder().decode([String: Runtime].self, from: Data(r.utf8)) {
            for rt in map.values {
                let key = rt.runtimeIdentifier ?? ""
                let count = devicesPerRuntime[key] ?? 0
                var badges: [Badge] = []
                if count > 0 { badges.append(Badge("\(count) device\(count == 1 ? "" : "s")", .neutral)) }
                if rt.state != nil && rt.state != "Ready" { badges.append(Badge(rt.state!, .warning)) }
                report.items.append(CleanupItem(
                    id: "simctl.runtime.\(rt.identifier)", section: section,
                    title: Self.runtimeDisplayName(key).isEmpty ? (rt.version ?? rt.identifier) : Self.runtimeDisplayName(key),
                    subtitle: "Build \(rt.build ?? "?")" + (count > 0 ? " · its devices are deleted with it" : ""),
                    bytes: rt.sizeBytes ?? 0, lastModified: rt.lastUsedAt.flatMap { iso.date(from: $0) },
                    group: "Simulator runtimes", groupDetail: "Runtimes are re-downloadable from Xcode › Settings › Components.",
                    symbol: "cpu", badges: badges, risk: .moderate,
                    action: .command(CommandSpec("xcrun", ["simctl", "runtime", "delete", rt.identifier])),
                    blockedReason: rt.deletable == false ? "macOS manages this runtime" : nil))
            }
        }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-5" → "iOS 26.5"
    public static func runtimeDisplayName(_ key: String) -> String {
        guard let last = key.split(separator: ".").last else { return key }
        let parts = last.split(separator: "-")
        guard let os = parts.first else { return key }
        return parts.count > 1 ? "\(os) \(parts.dropFirst().joined(separator: "."))" : String(os)
    }

    static func deviceSymbol(_ type: String) -> String {
        if type.contains("iPad") { return "ipad" }
        if type.contains("Watch") { return "applewatch" }
        if type.contains("TV") { return "appletv" }
        if type.contains("Vision") { return "visionpro" }
        return "iphone"
    }
}
