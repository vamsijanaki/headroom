import Foundation

public struct AndroidScanner: SectionScanner {
    public let section = SectionID.android
    public init() {}

    /// Every Android SDK on this Mac (Android Studio's, Homebrew's command-line tools, $ANDROID_HOME).
    static var sdkRoots: [String] {
        let env = ProcessInfo.processInfo.environment
        let candidates = [NSHomeDirectory() + "/Library/Android/sdk", env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"],
                          "/opt/homebrew/share/android-commandlinetools", "/usr/local/share/android-commandlinetools"].compactMap { $0 }
        var seen = Set<String>(), out: [String] = []
        for c in candidates where FileSize.isDirectory(c) {
            let r = (c as NSString).resolvingSymlinksInPath
            if seen.insert(r).inserted && (FileSize.exists(c + "/platforms") || FileSize.exists(c + "/system-images") || FileSize.exists(c + "/platform-tools")) { out.append(c) }
        }
        return out
    }
    static var sdkRoot: String? { sdkRoots.first }

    public func scan(progress: @escaping ProgressHandler) async throws -> SectionReport {
        var report = SectionReport(section: section)
        let avdDir = NSHomeDirectory() + "/.android/avd"
        let roots = Self.sdkRoots
        if roots.isEmpty && !FileSize.exists(avdDir) {
            report.notes.append("No Android SDK or emulators found.")
            return report
        }
        progress("Reading emulators and SDK packages…", nil)

        // Running emulators: qemu processes carry "-avd NAME".
        var running = Set<String>()
        if let ps = await Shell.output("/bin/ps", ["-axo", "command="]) {
            for line in ps.split(separator: "\n") where line.contains("qemu-system") || line.contains("emulator") {
                let parts = line.split(separator: " ")
                if let i = parts.firstIndex(of: "-avd"), i + 1 < parts.count { running.insert(String(parts[i + 1])) }
            }
        }

        // AVDs
        struct AVD { var name: String; var ini: String; var dir: String; var image: String? }
        var avds: [AVD] = []
        for ini in FileSize.children(avdDir) where ini.hasSuffix(".ini") {
            let name = ini.lastPathComponent.replacingOccurrences(of: ".ini", with: "")
            let iniText = (try? String(contentsOfFile: ini, encoding: .utf8)) ?? ""
            let dir = Self.value("path", in: iniText) ?? "\(avdDir)/\(name).avd"
            let config = (try? String(contentsOfFile: dir + "/config.ini", encoding: .utf8)) ?? ""
            avds.append(AVD(name: name, ini: ini, dir: dir, image: Self.value("image.sysdir.1", in: config)))
        }

        // SDK packages worth listing individually
        struct Pkg { var id: String; var title: String; var path: String; var group: String; var risk: Risk; var sdk: String }
        var pkgs: [Pkg] = []
        for sdk in roots {
            for api in FileSize.children(sdk + "/system-images") {
                for tag in FileSize.children(api) {
                    for abi in FileSize.children(tag) where FileSize.isDirectory(abi) {
                        let id = "system-images;\(api.lastPathComponent);\(tag.lastPathComponent);\(abi.lastPathComponent)"
                        pkgs.append(Pkg(id: id, title: "\(api.lastPathComponent) · \(tag.lastPathComponent) · \(abi.lastPathComponent)",
                                        path: abi, group: "System images", risk: .moderate, sdk: sdk))
                    }
                }
            }
            for v in FileSize.children(sdk + "/ndk") where FileSize.isDirectory(v) {
                pkgs.append(Pkg(id: "ndk;\(v.lastPathComponent)", title: "NDK \(v.lastPathComponent)", path: v, group: "SDK packages", risk: .moderate, sdk: sdk))
            }
            for v in FileSize.children(sdk + "/build-tools") where FileSize.isDirectory(v) {
                pkgs.append(Pkg(id: "build-tools;\(v.lastPathComponent)", title: "Build tools \(v.lastPathComponent)", path: v, group: "SDK packages", risk: .moderate, sdk: sdk))
            }
            for v in FileSize.children(sdk + "/platforms") where FileSize.isDirectory(v) {
                pkgs.append(Pkg(id: "platforms;\(v.lastPathComponent)", title: "Platform \(v.lastPathComponent)", path: v, group: "SDK packages", risk: .moderate, sdk: sdk))
            }
        }

        let paths = avds.map(\.dir) + pkgs.map(\.path) + roots
        let sizes = await FileSize.of(paths) { d, t in progress("Measuring (\(d)/\(t))", Double(d) / Double(max(t, 1))) }
        try Task.checkCancellation()

        let usedImages = Set(avds.compactMap { $0.image?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) })
        for a in avds {
            var badges: [Badge] = []
            let isRunning = running.contains(a.name)
            if isRunning { badges.append(Badge("Running", .good)) }
            if let img = a.image, !roots.contains(where: { FileSize.exists($0 + "/" + img) }) { badges.append(Badge("System image missing", .warning)) }
            report.items.append(CleanupItem(
                id: a.dir, section: section, title: a.name.replacingOccurrences(of: "_", with: " "),
                subtitle: a.image.map { "Image: \($0)" } ?? a.dir.abbreviatingHome, path: a.dir,
                bytes: sizes[a.dir] ?? 0, lastModified: FileSize.newestChildDate(a.dir),
                group: "Emulators (AVDs)", groupDetail: "Each emulator keeps its own disk image, apps and snapshots.",
                symbol: "smartphone", badges: badges, risk: .data,
                action: .trash([a.dir, a.ini]), blockedReason: isRunning ? "Close the emulator first" : nil))
        }
        let sdkmanager = Shell.which("sdkmanager")
        var idCounts: [String: Int] = [:]
        for p in pkgs { idCounts[p.id, default: 0] += 1 }
        for p in pkgs {
            var badges: [Badge] = []
            if (idCounts[p.id] ?? 0) > 1 { badges.append(Badge("Also in another SDK", .warning)) }
            if p.group == "System images" {
                let rel = p.path.replacingOccurrences(of: p.sdk + "/", with: "")
                badges.append(usedImages.contains(rel) ? Badge("Used by an emulator", .info) : Badge("No emulator uses it", .neutral))
            }
            let action: CleanAction = sdkmanager != nil
                ? .command(CommandSpec("sdkmanager", ["--sdk_root=\(p.sdk)", "--uninstall", p.id]))
                : .trash([p.path])
            report.items.append(CleanupItem(
                id: p.path, section: section, title: p.title, subtitle: roots.count > 1 ? "\(p.id) · \(p.sdk.abbreviatingHome)" : p.id, path: p.path, bytes: sizes[p.path] ?? 0,
                lastModified: FileSize.modificationDate(p.path), group: p.group,
                groupDetail: "Re-installable from Android Studio's SDK Manager.", symbol: "square.stack.3d.down.right",
                badges: badges, risk: p.risk, action: action))
        }
        for sdk in roots {
            report.info.append(InfoRow("SDK \(sdk.abbreviatingHome)", ByteFormat.string(sizes[sdk] ?? 0)))
        }
        report.info.append(InfoRow("Emulators", "\(avds.count)"))
        report.items.sort { ($0.group ?? "", -$0.bytes) < ($1.group ?? "", -$1.bytes) }
        progress("Done", 1)
        return report
    }

    static func value(_ key: String, in ini: String) -> String? {
        for line in ini.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == key {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}
