import Foundation

public struct DockerScanner: SectionScanner {
    public let section = SectionID.docker
    public init() {}

    struct DFRow: Decodable {
        var `Type`: String
        var TotalCount: String
        var Active: String
        var Size: String
        var Reclaimable: String
    }

    public func scan(progress: @escaping ProgressHandler) async throws -> SectionReport {
        var report = SectionReport(section: section)
        guard Shell.which("docker") != nil else {
            report.notes.append("Docker isn't installed (no docker, OrbStack or Colima CLI found).")
            return report
        }
        progress("Asking Docker for disk usage…", nil)
        let r = try? await Shell.run("docker", ["system", "df", "--format", "{{json .}}"], timeout: 30)
        guard let r, r.succeeded else {
            report.notes.append("Docker is installed but its engine isn't running. Start Docker Desktop, OrbStack or Colima to see its usage.")
            return report
        }
        for line in r.stdout.split(separator: "\n") {
            guard let row = try? JSONDecoder().decode(DFRow.self, from: Data(line.utf8)) else { continue }
            let size = ByteFormat.parse(row.Size)
            let reclaim = ByteFormat.parse(row.Reclaimable)
            report.info.append(InfoRow(row.Type, "\(row.TotalCount) total · \(row.Active) active · \(row.Size)"))
            let (title, cmd, risk, symbol): (String, CommandSpec, Risk, String)
            switch row.Type {
            case "Images": (title, cmd, risk, symbol) = ("Unused images", CommandSpec("docker", ["image", "prune", "-a", "-f"]), .moderate, "square.stack.3d.up")
            case "Containers": (title, cmd, risk, symbol) = ("Stopped containers", CommandSpec("docker", ["container", "prune", "-f"]), .data, "shippingbox")
            case "Local Volumes": (title, cmd, risk, symbol) = ("Unused volumes", CommandSpec("docker", ["volume", "prune", "-a", "-f"]), .data, "externaldrive")
            case "Build Cache": (title, cmd, risk, symbol) = ("Build cache", CommandSpec("docker", ["builder", "prune", "-a", "-f"]), .safe, "hammer")
            default: continue
            }
            report.items.append(CleanupItem(
                id: "docker.\(row.Type)", section: section, title: title,
                subtitle: "\(row.TotalCount) total, \(row.Active) active, \(ByteFormat.string(size)) in all",
                bytes: reclaim, symbol: symbol,
                badges: risk == .data ? [Badge("May hold data", .warning)] : [], risk: risk, action: .command(cmd),
                note: risk == .data ? "Volumes and stopped containers can hold database files. Check before pruning." : nil))
        }
        progress("Done", 1)
        return report
    }
}
