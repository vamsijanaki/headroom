import SwiftUI
import HeadroomCore

extension SectionID {
    var tint: Color {
        switch self {
        case .overview: .blue
        case .caches: .orange
        case .projects: .indigo
        case .xcode: .cyan
        case .android: .green
        case .docker: .teal
        case .aiData: .purple
        case .databases: .pink
        case .devEnv: .mint
        }
    }
}

func formatBytes(_ b: Int64) -> String { ByteFormat.string(b) }

/// Rounded-square symbol tile, like System Settings.
struct SymbolTile: View {
    var symbol: String
    var tint: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .shadow(color: tint.opacity(0.25), radius: 1, y: 0.5)
    }
}

struct BadgeView: View {
    var badge: Badge
    var color: Color {
        switch badge.tone {
        case .neutral: .secondary
        case .info: .blue
        case .good: .green
        case .warning: .orange
        case .danger: .red
        }
    }
    var body: some View {
        Text(badge.text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct RiskBadge: View {
    var risk: Risk
    var body: some View {
        switch risk {
        case .safe: BadgeView(badge: Badge("Regenerates", .good))
        case .moderate: BadgeView(badge: Badge("Re-download", .neutral))
        case .data: BadgeView(badge: Badge("Your data", .warning))
        }
    }
}

/// Horizontal size bar relative to the biggest item in the list.
struct SizeBar: View {
    var fraction: Double
    var tint: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint.gradient)
                    .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 5)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
    }
}

struct AgeText: View {
    var date: Date?
    var inactiveDays: Int
    var body: some View {
        if let date {
            let days = Date().timeIntervalSince(date) / 86_400
            Text(date, format: .relative(presentation: .named))
                .font(.caption)
                .foregroundStyle(days > Double(inactiveDays) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .help(date.formatted(date: .long, time: .shortened))
        } else {
            Text("—").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// Header shown at the top of every section.
struct SectionHeader: View {
    @Environment(AppModel.self) private var model
    var section: SectionID
    var total: Int64?
    var totalLabel = "found"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                SymbolTile(symbol: section.symbol, tint: section.tint, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(section.title).font(.title2.weight(.semibold))
                    Text(section.blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 20)
                if let total, total > 0 {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(formatBytes(total)).font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
                            .contentTransition(.numericText())
                        Text(totalLabel).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ScanStatusBar(section: section)
        }
    }
}

struct ScanStatusBar: View {
    @Environment(AppModel.self) private var model
    var section: SectionID

    var body: some View {
        switch model.state(section) {
        case .scanning(let message, let fraction):
            HStack(spacing: 10) {
                if let fraction {
                    ProgressView(value: fraction).progressViewStyle(.linear).frame(maxWidth: 260)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Cancel") { model.cancel(section) }.controlSize(.small)
            }
            .transition(.opacity)
        case .failed(let error):
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
        case .done(let date):
            HStack {
                Text("Scanned \(date, format: .relative(presentation: .named))").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button { model.scan(section) } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .controlSize(.small).buttonStyle(.borderless)
            }
        case .idle:
            HStack {
                Text("Not scanned yet. Scanning only reads; nothing is changed.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.scan(section) } label: { Label("Scan", systemImage: "magnifyingglass") }
                    .controlSize(.small)
            }
        }
    }
}

struct EmptyStateView: View {
    var symbol: String
    var title: String
    var message: String
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }
}

struct NoteBanner: View {
    var text: String
    var symbol = "info.circle.fill"
    var tint: Color = .blue
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).font(.body)
            Text(LocalizedStringKey(text)).font(.callout).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.18), lineWidth: 0.5))
    }
}

func revealInFinder(_ path: String) {
    NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
