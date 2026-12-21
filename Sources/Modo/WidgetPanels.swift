import AppKit
import ModoKit
import Observation
import SwiftUI

/// Which panels are open right now (to request processes only while they are being looked at)
@MainActor
@Observable
final class PopoverTracker {
    static let shared = PopoverTracker()
    private(set) var open: Set<WidgetKind> = []
    func set(_ kind: WidgetKind, open value: Bool) { if value { open.insert(kind) } else { open.remove(kind) } }
}

/// What is shown when a widget's icon in the menu bar is clicked
struct WidgetPopoverView: View {
    let kind: WidgetKind
    let store: ModoStore
    let stats: StatsStore

    var body: some View {
        Group {
            switch kind {
            case .modes: MenuView(store: store)
            case .cpu:   CPUPanel(stats: stats)
            case .ram:   RAMPanel(stats: stats)
            case .gpu:   GPUPanel(stats: stats)
            case .disk:  DiskPanel(store: store, stats: stats)
            case .temp:  TempPanel(stats: stats)
            case .network: NetworkPanel(stats: stats)
            case .power: PowerPanel(stats: stats)
            case .claude: ClaudePanel(stats: stats)
            }
        }
        .tint(Theme.accent)
        .id(AppSettings.shared.accent)      // when the color changes it is redrawn
    }
}

// MARK: - Formato

func formatBytes(_ value: Double, memory: Bool = false) -> String {
    if value < 1 { return "0 KB" }
    let f = ByteCountFormatter()
    f.countStyle = memory ? .memory : .file
    f.allowsNonnumericFormatting = false      // «0 KB», no «Zero KB»
    return f.string(fromByteCount: Int64(value))
}
func formatRate(_ value: Double) -> String { formatBytes(value) + "/s" }
func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
func degrees(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "—" }

func uptimeText() -> String {
    let s = Int(ProcessInfo.processInfo.systemUptime)
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    return d > 0 ? "\(d) d \(h) h" : h > 0 ? "\(h) h \(m) min" : "\(m) min"
}

/// A pill only appears when something needs attention; if everything is normal, there is nothing to say
func loadChip(_ fraction: Double) -> (String, Color)? {
    fraction > 0.9 ? (L("Alto"), Theme.bad) : nil
}

/// A concrete figure instead of a mood label: the highest it reached in the history
func peakNote(_ values: [Double]) -> String? { values.count > 3 ? L("pico ") + percent(values.max() ?? 0) : nil }

/// How long the charts' history spans (60 samples, one per refresh interval)
@MainActor
func historySpan() -> String {
    let seconds = 60 * AppSettings.shared.statsInterval
    return seconds < 90 ? L("Último minuto") : L("Últimos %@ minutos", Int((seconds / 60).rounded()))
}

// MARK: - Claude

/// How much of Claude's limits are used: the 5-hour session and the week.
/// It comes from the user's own sign-in to claude.ai (a window of its own: Modo never sees the password), or from a status
/// line Modo adds to Claude Code that only copies the numbers Claude Code already has.
private struct ClaudePanel: View {
    let stats: StatsStore
    private let web = ClaudeWeb.shared
    @State private var link: ClaudeUsage.Link = .unknown
    @State private var busy = false
    @State private var failed = false
    @State private var alertsOn = ClaudeAlerts.enabled

    private func paceLine(_ window: ClaudeUsage.Window, length: TimeInterval, noun: String) -> (text: String, color: Color)? {
        if window.expired { return nil }
        switch ClaudeUsage.pace(window, length: length) {
        case .reached: return (L("Límite alcanzado"), Theme.paceBad)
        case .fast(let seconds): return (L("Vas rápido: límite en %@", ClaudeUsage.remaining(seconds)), Theme.paceFast)
        case .onTrack: return (noun == "week" ? L("Ritmo normal: te sobra la semana") : L("Ritmo normal: te sobra la sesión"), Theme.paceGood)
        case .tooEarly: return (L("Aún es pronto para estimar el ritmo"), Color.secondary)
        }
    }

    /// One limit: its title and reset, the big number with the pace next to it, and the bar with a tick for the time that has passed
    private func section(_ title: String, _ window: ClaudeUsage.Window, length: TimeInterval, noun: String, big: CGFloat, showCurve: Bool) -> some View {
        let fraction = window.shown / 100
        let color = fraction > 0.9 ? Theme.paceBad : fraction > 0.78 ? Theme.paceFast : Theme.claudeInk
        let pace = paceLine(window, length: length, noun: noun)
        let passed = window.expired ? 0 : window.elapsedFraction(of: length)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
                Spacer()
                Text(window.expired ? L("Se reinició") : L("reinicia en %@", ClaudeUsage.remaining(window.resetsAt.timeIntervalSinceNow))).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(Int(window.shown.rounded()))%").font(.system(size: big, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(color)
                if let pace { Text(pace.text).font(.caption).foregroundStyle(pace.color).fixedSize(horizontal: false, vertical: true) }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.16))
                    Capsule().fill(color).frame(width: max(g.size.width * fraction, fraction > 0 ? 6 : 0))
                    if !window.expired { RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.85)).frame(width: 2, height: 15).offset(x: g.size.width * passed - 1) }
                }
            }.frame(height: 15)
            if showCurve {
                Text(L("La raya marca cuánto del periodo ya pasó (%@)", "\(Int((passed * 100).rounded()))\u{00A0}%")).font(.caption).foregroundStyle(.secondary)
                sessionCurve(window).padding(.top, 2)
            }
        }
    }

    /// The session's climb so far, from the first reading Modo took in this session to now (the dashed line is the 100 % limit)
    @ViewBuilder
    private func sessionCurve(_ window: ClaudeUsage.Window) -> some View {
        let start = window.resetsAt.timeIntervalSince1970 - ClaudeUsage.sessionLength
        let points = stats.claudeHistory.filter { $0.t >= start && $0.session != nil }
        if points.count >= 2, let first = points.first?.t, let last = points.last?.t, last > first {
            let color = window.shown > 90 ? Theme.paceBad : window.shown > 78 ? Theme.paceFast : Theme.claudeInk
            Canvas { ctx, size in
                let pad: CGFloat = 4
                func pt(_ p: ClaudeSample) -> CGPoint {
                    CGPoint(x: pad + (size.width - pad * 2) * (p.t - first) / (last - first),
                            y: pad + (size.height - pad * 2) * (1 - min(max((p.session ?? 0) / 100, 0), 1)))
                }
                var guide = Path(); guide.move(to: CGPoint(x: 0, y: pad)); guide.addLine(to: CGPoint(x: size.width, y: pad))
                ctx.stroke(guide, with: .color(.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                var line = Path()
                for (i, p) in points.enumerated() { i == 0 ? line.move(to: pt(p)) : line.addLine(to: pt(p)) }
                var area = line
                area.addLine(to: CGPoint(x: pt(points.last!).x, y: size.height)); area.addLine(to: CGPoint(x: pt(points[0]).x, y: size.height)); area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.3), color.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(color.opacity(0.95)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                let end = pt(points.last!)
                ctx.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(color))
            }.frame(height: 46)
        }
    }

    private func connectStatusLine() {
        busy = true; failed = false
        Task {
            let result = await runScript(path: ModoPaths.script, args: ["claude-usage", "on"])
            failed = result.status != 0
            link = ClaudeUsage.link()
            busy = false
        }
    }

    private func disconnectStatusLine() {
        Task {
            _ = await runScript(path: ModoPaths.script, args: ["claude-usage", "off"])
            link = ClaudeUsage.link()
            stats.refresh()
        }
    }

    private var menu: some View {
        Menu {
            Toggle(L("Avisar al 80 % y al 95 %"), isOn: Binding(get: { alertsOn }, set: { alertsOn = $0; ClaudeAlerts.enabled = $0 }))
            if web.state == .signedIn || { if case .failed = web.state { return true } else { return false } }() {
                Button(L("Actualizar ahora"), systemImage: "arrow.clockwise") { Task { await web.refresh(force: true); stats.refresh() } }
                Button(L("Cerrar sesión de Claude"), systemImage: "rectangle.portrait.and.arrow.right") { Task { await web.signOut(); stats.refresh() } }
            }
            if link == .connected { Button(L("Desconectar la línea de estado"), systemImage: "link.badge.minus") { disconnectStatusLine() } }
        } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "sparkle").font(.system(size: 22)).foregroundStyle(Theme.claude)
            switch web.state {
            case .signedIn:
                HStack(spacing: 8) { PixelLoader(columns: 4, rows: 3, size: 3, spacing: 1); Text(L("Leyendo tu uso en claude.ai…")).font(.callout.weight(.semibold)) }
            case .failed(let message):
                Text(L("No pude leer tu uso")).font(.callout.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { Task { await web.refresh(force: true); stats.refresh() } } label: { Label(L("Reintentar"), systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle(fill: true))
            case .signedOut:
                Text(L("Mira tu límite de Claude aquí")).font(.callout.weight(.semibold))
                Text(L("Inicia sesión en Claude en una ventana de Modo. La contraseña la escribes tú y Modo no la ve: solo lee cuánto llevas de tu sesión y de tu semana."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { web.signIn() } label: { Label(L("Iniciar sesión con Claude"), systemImage: "person.crop.circle") }.buttonStyle(PrimaryButtonStyle())
                switch link {
                case .connected:
                    Text(L("La línea de estado de Claude Code está conectada: los números también aparecen cuando usas Claude Code.")).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                case .notConnected:
                    Button { connectStatusLine() } label: { Text(L("o usar la línea de estado de Claude Code")).font(.caption) }.buttonStyle(.plain).foregroundStyle(Theme.accent).disabled(busy)
                    if failed { Label(L("No pude cambiar la configuración de Claude Code."), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.bad) }
                default: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }

    var body: some View {
        let usage = stats.claude
        PanelShell(title: "Claude", icon: "sparkle", tint: Theme.claude) {
            if usage.hasData {
                VStack(alignment: .leading, spacing: 0) {
                    if let w = usage.session { section(L("SESIÓN · 5 HORAS"), w, length: ClaudeUsage.sessionLength, noun: "session", big: 40, showCurve: true) }
                    if usage.session != nil, usage.week != nil { Divider().padding(.vertical, 12) }
                    if let w = usage.week { section(L("SEMANA · 7 DÍAS"), w, length: ClaudeUsage.weekLength, noun: "week", big: 30, showCurve: false) }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .solidCard(radius: 16, wash: Theme.claude.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.claudeInk.opacity(0.35), lineWidth: 1))
                HStack(spacing: 8) {
                    if case .failed = web.state { Label(L("No pude actualizar"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.bad) }
                    else {
                        let parts = [usage.updated.map { L("Actualizado %@", $0.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))) },
                                     alertsOn ? L("avisa al 80 % y al 95 %") : nil].compactMap { $0 }
                        Text(parts.joined(separator: "  ·  ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    menu
                }
            } else {
                emptyState
            }
        }
        .task { link = ClaudeUsage.link(); await web.refresh(force: false) }
    }
}

// MARK: - Piezas

private struct PanelShell<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    var width: CGFloat = 340
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Button { PanelController.shared.show(.widgets) } label: { Image(systemName: "gearshape.fill").font(.system(size: 12)).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help(L("Ajustes de este widget"))
            }
            content
        }
        .padding(16)
        .frame(width: width)
    }
}

/// History chart (Dashboard cards and widget panels): a smooth curve (no overshoot), a soft fill, a faint guide at half height
/// and a dot on the latest value. The newest sample is at the right edge.
/// `range` is the usual scale. A one-off spike above it isn't cut flat: it is squeezed into a band of extra headroom above the
/// scale's top line (where `note` is written), so it still reads as a spike without flattening everything else.
struct HistoryChart: View {
    let series: [(values: [Double], color: Color)]
    var range: ClosedRange<Double> = 0...1
    var note: String?

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = 5                                            // room so the line and the dot aren't cut off
            let band: CGFloat = note == nil ? 0 : 13                        // own strip for the note: the curve never goes behind it
            let step = (size.width - pad) / CGFloat(StatsStore.historyLength - 1)
            let span = max(range.upperBound - range.lowerBound, 0.0001)
            let peak = series.flatMap(\.values).max() ?? range.upperBound
            let over = (peak - range.lowerBound) / span > 1.0001
            let head = over ? 0.22 : 0.0                                    // extra height reserved for spikes above the scale
            let usable = size.height - pad * 2 - band
            func y(_ v: Double) -> CGFloat {
                let x = (v - range.lowerBound) / span
                let f = x <= 1 ? max(x, 0) : 1 + head * (1 - 1 / x)         // above the scale: compressed, never above 1 + head
                return pad + band + usable * (1 - CGFloat(f / (1 + head)))
            }
            let top = y(range.upperBound)

            func dashed(_ at: CGFloat, _ opacity: Double) {
                var p = Path(); p.move(to: CGPoint(x: 0, y: at)); p.addLine(to: CGPoint(x: size.width, y: at))
                ctx.stroke(p, with: .color(.primary.opacity(opacity)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
            }
            dashed(y(range.lowerBound + span / 2), 0.08)
            if over { dashed(top, 0.16) }
            if let note { ctx.draw(Text(note).font(.system(size: 9)).monospacedDigit().foregroundColor(.secondary.opacity(0.75)), at: CGPoint(x: size.width - 10, y: 2), anchor: .topTrailing) }

            for s in series where s.values.count > 1 {
                let n = s.values.count
                let pts: [CGPoint] = s.values.enumerated().map { i, v in CGPoint(x: size.width - pad - CGFloat(n - 1 - i) * step, y: y(v)) }
                var line = Path()
                line.move(to: pts[0])
                for k in 0..<(n - 1) {
                    let p0 = pts[max(k - 1, 0)], p1 = pts[k], p2 = pts[k + 1], p3 = pts[min(k + 2, n - 1)]
                    let lo = min(p1.y, p2.y), hi = max(p1.y, p2.y)         // keeping the handles between the two heights avoids overshoot
                    let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: min(max(p1.y + (p2.y - p0.y) / 6, lo), hi))
                    let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: min(max(p2.y - (p3.y - p1.y) / 6, lo), hi))
                    line.addCurve(to: p2, control1: c1, control2: c2)
                }
                var area = line
                area.addLine(to: CGPoint(x: pts[n - 1].x, y: size.height)); area.addLine(to: CGPoint(x: pts[0].x, y: size.height)); area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [s.color.opacity(0.32), s.color.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(s.color.opacity(0.95)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                let last = pts[n - 1]
                ctx.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(s.color))
            }
        }
    }
}

/// Top of the axis for a rate or power chart: it follows the usual peaks (so one spike doesn't flatten everything else),
/// is a round number, and never ends below the latest value.
func chartCeiling(_ values: [Double], floor: Double) -> Double {
    guard !values.isEmpty else { return floor }
    let sorted = values.sorted()
    let p90 = sorted[Int(Double(sorted.count - 1) * 0.9)]
    let want = max(p90 * 1.3, (values.last ?? 0) * 1.1, floor)
    let magnitude = pow(10, (log10(want)).rounded(.down))
    for m in [1.0, 2.0, 2.5, 5.0, 10.0] where m * magnitude >= want { return m * magnitude }
    return want
}

/// Axis for a fraction that barely moves (memory): a few points around what happened, at least 12 points tall, within 0–100 %
func fractionRange(_ values: [Double]) -> ClosedRange<Double> {
    guard let lo = values.min(), let hi = values.max() else { return 0...1 }
    let mid = (lo + hi) / 2, half = max((hi - lo) / 2 + 0.02, 0.06)
    let low = max(mid - half, 0), high = min(max(mid + half, low + 0.12), 1)
    return (low * 100).rounded(.down) / 100...(high * 100).rounded(.up) / 100
}

/// Axis for temperatures: a few degrees around what happened, at least 12° tall
func temperatureRange(_ values: [Double]) -> ClosedRange<Double> {
    guard let lo = values.min(), let hi = values.max() else { return 30...80 }
    let mid = (lo + hi) / 2, half = max((hi - lo) / 2 + 2, 6)
    return (mid - half).rounded(.down)...(mid + half).rounded(.up)
}

/// Main card: small title, big number and status on top; the chart goes below, in its own strip
private struct HeroCard: View {
    let title: String
    let value: String
    var detail: String?
    let tint: Color
    var chip: (String, Color)?
    var note: String?                  // quiet data, on the right, when there is nothing to warn about
    let series: [(values: [Double], color: Color)]
    var range: ClosedRange<Double> = 0...1          // what the chart's height spans
    var rangeNote: String?                          // small note on the chart, e.g. "max. 46 W"

    private var hasChart: Bool { series.contains { $0.values.count > 1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.softText)
                    Spacer()
                    if let chip { Chip(text: chip.0, tint: chip.1) }
                    else if let note { Text(note).font(.caption).monospacedDigit().foregroundStyle(Theme.softText) }
                }
                Text(value).font(.system(size: 46, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(tint)
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.softText) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, hasChart ? 8 : 14)
            if hasChart {
                HistoryChart(series: series, range: range, note: rangeNote).frame(height: 104)
            }
        }
        .solidCard(radius: 16, wash: tint.opacity(0.09))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Tile with one piece of data
struct Tile: View {
    let icon: String
    let value: String
    let caption: String
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.legible(tint)).frame(width: 14)
                Text(caption).font(.system(size: 12)).foregroundStyle(Theme.softText).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .card(padding: 10)
    }
}

struct TileGrid<Content: View>: View {
    var columns = 2                     // 3 when the labels are short (they share the width with the icon)
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) { content }
    }
}

/// Bar split into segments, with its legend below
struct SegmentBar: View {
    let parts: [(label: String, value: Double, color: Color)]
    let total: Double
    var memory = true              // true: memory units (binary GB); false: disk units

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 3).fill(parts[i].color.opacity(0.9))
                            .frame(width: max(0, g.size.width * parts[i].value / max(total, 1) - 2))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 10)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
            VStack(spacing: 6) {
                ForEach(parts.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Circle().fill(parts[i].color).frame(width: 8, height: 8)
                        Text(parts[i].label).font(.callout)
                        Spacer()
                        Text(formatBytes(parts[i].value, memory: memory)).font(.callout.weight(.medium)).monospacedDigit()
                    }
                }
            }
        }
        .card()
    }
}

struct OptionalCard: ViewModifier {
    let framed: Bool
    func body(content: Content) -> some View { if framed { content.card(padding: 14) } else { content } }
}

/// Processor cores as an equalizer: one bar per core, taller the harder it works.
/// They go in groups by type (efficiency, performance, super), each in its own color, with its average below.
struct CoreHeat: View {
    let cores: [Double]
    let groups: [CoreGroup]
    var framed = true

    private struct Part { let group: CoreGroup; let values: [Double] }

    private var split: [Part] {
        var result: [Part] = []
        var start = 0
        for g in groups {
            let end = min(start + g.count, cores.count)
            if start < end { result.append(Part(group: g, values: Array(cores[start..<end]))) }
            start = end
        }
        if start < cores.count || result.isEmpty { result.append(Part(group: CoreGroup(name: L("Núcleos"), count: cores.count - start), values: Array(cores[start...]))) }
        return result
    }

    private func color(_ g: CoreGroup) -> Color {
        switch g.name { case "Efficiency": Theme.ram; case "Performance": Theme.cpu; case "Super": Theme.gpu; default: Theme.cpu }
    }
    private func icon(_ g: CoreGroup) -> String {
        switch g.name { case "Efficiency": "leaf.fill"; case "Performance": "bolt.fill"; case "Super": "flame.fill"; default: "cpu" }
    }
    private func average(_ p: Part) -> Double { p.values.isEmpty ? 0 : p.values.reduce(0, +) / Double(p.values.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                let gap: CGFloat = 14
                let usable = geo.size.width - gap * CGFloat(max(split.count - 1, 0))
                let total = CGFloat(max(split.reduce(0) { $0 + $1.values.count }, 1))
                HStack(alignment: .top, spacing: gap) {
                    ForEach(split.indices, id: \.self) { i in
                        let part = split[i]
                        let tint = color(part.group)
                        VStack(spacing: 7) {
                            HStack(alignment: .bottom, spacing: 3) {
                                ForEach(part.values.indices, id: \.self) { j in
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint.opacity(0.14))
                                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint.gradient)
                                            .frame(height: max(4, 64 * part.values[j]))
                                    }
                                    .frame(height: 64)
                                    .help("\(part.group.title): \(Int((part.values[j] * 100).rounded()))%")
                                }
                            }
                            VStack(spacing: 1) {
                                HStack(spacing: 3) {
                                    Image(systemName: icon(part.group)).font(.system(size: 9, weight: .semibold))
                                    Text(part.group.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                }.foregroundStyle(tint)
                                Text(percent(average(part))).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: usable * CGFloat(part.values.count) / total)
                    }
                }
            }
            .frame(height: 100)
        }
        .modifier(OptionalCard(framed: framed))
    }
}

/// Processes with a proportional bar behind the name. Tapping one opens the "Cerrar" / "Forzar" bar below it.
struct ProcessBars: View {
    let rows: [ProcessRow]
    let tint: Color
    var closable = true                   // false: view only (the CPU list doesn't allow closing processes)
    var preselect: String? = nil          // only for the test screenshots
    let format: (Double) -> String
    @State private var selected: String?
    @State private var target: ProcessTarget?
    @State private var message: String?

    var body: some View {
        let peak = max(rows.map(\.value).max() ?? 1, 0.0001)
        VStack(spacing: 5) {
            if rows.isEmpty { Text(L("Leyendo…")).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(rows) { row in
                let isSelected = selected == row.name
                Button { toggle(row) } label: {
                    ZStack(alignment: .leading) {
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.opacity(isSelected ? 0.3 : 0.16))
                                .frame(width: max(6, g.size.width * row.value / peak))
                        }
                        HStack(spacing: 8) {
                            Text(row.name).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 6)
                            Text(format(row.value)).font(.callout.weight(.semibold)).monospacedDigit()
                        }.padding(.horizontal, 8)
                    }
                    .frame(height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isSelected ? tint.opacity(0.7) : Color.clear, lineWidth: 1.2))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(closable)
                if isSelected, let target { actionBar(target) }
            }
        }
        .onAppear { if let p = preselect, selected == nil, let row = rows.first(where: { $0.name == p }) { toggle(row) } }
        .onChange(of: rows.map(\.name)) { _, names in
            if let selected, !names.contains(selected), message == nil { self.selected = nil; target = nil }
        }
    }

    private func toggle(_ row: ProcessRow) {
        message = nil
        if selected == row.name { selected = nil; target = nil; return }
        selected = row.name
        target = ProcessKiller.resolve(row)
    }

    @ViewBuilder
    private func actionBar(_ t: ProcessTarget) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let why = t.blockedReason {
                Label(why, systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(t.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { run(t, force: false) } label: { Text(t.label).lineLimit(1) }.buttonStyle(PrimaryButtonStyle())
                    Button { run(t, force: true) } label: { Text(L("Forzar")) }.buttonStyle(SoftButtonStyle(tint: Theme.bad))
                        .help(L("Cierra al instante. Se pierde lo que no esté guardado."))
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func run(_ t: ProcessTarget, force: Bool) {
        ProcessKiller.close(t, force: force)
        message = force ? L("Forzando el cierre…") : L("Pidiendo que se cierre…")
        Task {
            try? await Task.sleep(for: .seconds(force ? 1 : 2.5))
            if ProcessKiller.isAlive(t) {
                message = force ? L("Sigue abierto: macOS no lo dejó cerrar.") : L("Sigue abierto (quizá te pregunta si guardar). Si no responde, pulsa Forzar.")
                try? await Task.sleep(for: .seconds(3)); if !ProcessKiller.isAlive(t) { finish() } else { message = nil }
            } else { finish() }
        }
    }
    private func finish() { message = L("Cerrado."); Task { try? await Task.sleep(for: .seconds(1.2)); selected = nil; target = nil; message = nil } }
}

// MARK: - CPU

private struct CPUPanel: View {
    let stats: StatsStore
    @State private var rows: [ProcessRow] = []
    private let tracker = PopoverTracker.shared

    var body: some View {
        let cpu = stats.reading.cpu ?? 0
        PanelShell(title: "CPU", icon: "cpu", tint: Theme.cpu) {
            let top = min(chartCeiling(stats.cpuHistory, floor: 0.2), 1)
            HeroCard(title: L("Uso del procesador"), value: percent(cpu), detail: historySpan(), tint: Theme.cpu, chip: loadChip(cpu), note: peakNote(stats.cpuHistory),
                     series: [(stats.cpuHistory, Theme.cpu)], range: 0...top, rangeNote: L("máx. %@", percent(top)))
            TileGrid {
                Tile(icon: "gearshape.2", value: percent(stats.cpuSystem), caption: L("Sistema"), tint: Theme.cpu)
                Tile(icon: "person", value: percent(stats.cpuUser), caption: L("Usuario"), tint: Theme.cpu)
                Tile(icon: "thermometer.medium", value: degrees(stats.reading.cpuTemp), caption: L("Temperatura"), tint: Theme.temp)
                Tile(icon: "clock", value: uptimeText(), caption: L("Encendido"), tint: .secondary)
            }
            if !stats.cores.isEmpty {
                SectionLabel(L("Qué está haciendo cada núcleo"))
                CoreHeat(cores: stats.cores, groups: stats.coreGroups)
            }
            SectionLabel(L("Procesos que más usan"))
            ProcessBars(rows: rows, tint: Theme.cpu, closable: false) { String(format: "%.1f%%", $0) }
        }
        .task(id: tracker.open.contains(.cpu)) {
            while tracker.open.contains(.cpu), !Task.isCancelled { rows = await stats.topProcessesByCPU(); try? await Task.sleep(for: .seconds(3)) }
        }
    }
}

// MARK: - RAM

private struct RAMPanel: View {
    let stats: StatsStore
    @State private var rows: [ProcessRow] = []
    private let tracker = PopoverTracker.shared

    private var pressureText: String { stats.ram.pressure >= 4 ? L("Crítica") : stats.ram.pressure >= 2 ? L("Aviso") : L("Normal") }

    var body: some View {
        let r = stats.ram
        let used = r.app + r.wired + r.compressed
        let fraction = stats.reading.ram ?? 0
        let ramRange = fractionRange(stats.ramHistory)
        PanelShell(title: "RAM", icon: "memorychip", tint: Theme.ram) {
            HeroCard(title: L("Memoria en uso"), value: percent(fraction), detail: L("%@ de %@", formatBytes(used, memory: true), formatBytes(r.total, memory: true)), tint: Theme.ram,
                     chip: r.pressure >= 2 ? (L("Presión alta"), Theme.warn) : nil, note: L("libre %@", formatBytes(r.free, memory: true)),
                     series: [(stats.ramHistory, Theme.ram)], range: ramRange, rangeNote: "\(percent(ramRange.lowerBound))–\(percent(ramRange.upperBound))")
            SegmentBar(parts: [(L("Apps"), r.app, Theme.cpu), (L("Cableada"), r.wired, Theme.temp), (L("Comprimida"), r.compressed, Theme.gpu), (L("Libre"), r.free, Color.secondary.opacity(0.5))], total: r.total)
            TileGrid {
                Tile(icon: "waveform.path.ecg", value: pressureText, caption: L("Presión de memoria"), tint: r.pressure >= 2 ? Theme.warn : Theme.good)
                Tile(icon: "arrow.left.arrow.right", value: formatBytes(r.swapUsed, memory: true), caption: L("Swap"), tint: .secondary)
            }
            SectionLabel(L("Procesos que más usan"))
            ProcessBars(rows: rows, tint: Theme.ram) { formatBytes($0, memory: true) }
        }
        .task(id: tracker.open.contains(.ram)) {
            while tracker.open.contains(.ram), !Task.isCancelled { rows = await stats.topProcessesByMemory(); try? await Task.sleep(for: .seconds(3)) }
        }
    }
}

// MARK: - GPU

private struct GPUPanel: View {
    let stats: StatsStore
    var body: some View {
        let g = stats.gpuDetail
        let gpu = stats.reading.gpu ?? 0
        PanelShell(title: "GPU", icon: "display", tint: Theme.gpu) {
            let top = min(chartCeiling(stats.gpuHistory, floor: 0.2), 1)
            HeroCard(title: L("Uso de la gráfica"), value: percent(gpu), detail: historySpan(), tint: Theme.gpu, chip: loadChip(gpu), note: peakNote(stats.gpuHistory),
                     series: [(stats.gpuHistory, Theme.gpu)], range: 0...top, rangeNote: L("máx. %@", percent(top)))
            TileGrid(columns: 3) {
                Tile(icon: "paintbrush", value: percent(g.renderer), caption: L("Render"), tint: Theme.gpu)
                Tile(icon: "square.grid.2x2", value: percent(g.tiler), caption: L("Tiler"), tint: Theme.gpu)
                Tile(icon: "memorychip", value: formatBytes(g.memory, memory: true), caption: L("Memoria"), tint: .secondary)
            }
        }
    }
}

// MARK: - Disk ("Limpiar disco" lives here)

private struct DiskPanel: View {
    let store: ModoStore
    let stats: StatsStore

    var body: some View {
        if store.cleanPhase != nil {
            CleanView(store: store).padding(16).frame(width: 400)
        } else {
            overview
        }
    }

    /// Where the space goes, like the RAM bar: computed when the panel is opened
    @ViewBuilder
    private func breakdown(total: Double, free: Double) -> some View {
        let b = stats.breakdown
        let parts = b.parts(total: total, free: free)
        VStack(alignment: .leading, spacing: 6) {
            if parts.isEmpty {
                HStack(spacing: 10) { PixelLoader(); Text(L("Calculando en qué se va el espacio…")).font(.callout).foregroundStyle(.secondary) }.card()
            } else {
                SegmentBar(parts: parts, total: total, memory: false)
            }
            HStack(spacing: 6) {
                if b.scanning && !parts.isEmpty { PixelLoader(columns: 4, rows: 2, size: 3, spacing: 1); Text(L("Calculando…")).font(.caption).foregroundStyle(.secondary) }
                else if b.scannedAt != nil { Button(L("Recalcular")) { b.scanIfNeeded(force: true) }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent) }
                Spacer()
            }
        }
        .onAppear { b.scanIfNeeded() }
    }

    private var overview: some View {
        let d = stats.disk
        let used = stats.reading.ssd ?? 0
        let top = chartCeiling(stats.readHistory + stats.writeHistory, floor: 1_000_000)
        return PanelShell(title: L("Disco"), icon: "internaldrive", tint: Theme.disk, width: 360) {
            HeroCard(title: L("Espacio usado"), value: percent(used), detail: L("%@ libres de %@", formatBytes(d.free), formatBytes(d.total)), tint: Theme.disk,
                     chip: used >= 0.9 ? (L("Casi lleno"), Theme.bad) : nil, note: L("SSD %@", degrees(stats.reading.ssdTemp)), series: [(stats.writeHistory, Theme.temp), (stats.readHistory, Theme.cpu)], range: 0...top, rangeNote: L("máx. %@", formatRate(top)))
            breakdown(total: d.total, free: d.free)
            // Clean disk: lives here, next to the space
            HStack(spacing: 12) {
                IconBadge(symbol: "sparkles", tint: Theme.accent, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Limpiar disco")).font(.callout.weight(.semibold))
                    Text(L("Cachés y residuos de apps borradas.")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Button(L("Revisar")) { Task { await store.startCleanAudit() } }.buttonStyle(SoftButtonStyle(tint: Theme.accent))
            }.card(padding: 10, highlighted: true)
            TileGrid {
                Tile(icon: "arrow.down", value: formatRate(d.readRate), caption: L("Lectura"), tint: Theme.cpu)
                Tile(icon: "arrow.up", value: formatRate(d.writeRate), caption: L("Escritura"), tint: Theme.temp)
                Tile(icon: "book", value: formatBytes(d.totalRead), caption: L("Total leído"), tint: .secondary)
                Tile(icon: "pencil", value: formatBytes(d.totalWritten), caption: L("Total escrito"), tint: .secondary)
            }
        }
    }
}

// MARK: - Ventilador

/// Fan speed gauge: flat segments from 0 to the maximum, with the minimum marked and, if there is one, the curve's target
private struct FanSpeedBar: View {
    let fan: FanInfo
    var target: Int?

    private let count = 30
    private let gap: CGFloat = 2.5

    var body: some View {
        let maxRPM = max(fan.maxRPM, 1)
        VStack(spacing: 5) {
            GeometryReader { g in
                let w = g.size.width
                let segment = (w - gap * CGFloat(count - 1)) / CGFloat(count)
                let targetIndex = target.map { min(count - 1, max(0, Int(Double($0) / maxRPM * Double(count)))) }
                HStack(spacing: gap) {
                    ForEach(0..<count, id: \.self) { i in
                        let filled = (Double(i) + 0.5) / Double(count) <= fan.fraction
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(filled ? Theme.cpu : Color.primary.opacity(0.10))
                            .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(Theme.cpu, lineWidth: targetIndex == i && !filled ? 1.5 : 0))
                            .frame(width: segment)
                    }
                }
                // Minimum mark: the lowest speed it spins at
                Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 1.5, height: 18)
                    .offset(x: w * fan.minRPM / maxRPM - 0.75, y: -2)
            }
            .frame(height: 14)
            GeometryReader { g in
                let x = g.size.width * fan.minRPM / maxRPM
                Text(L("mín. %@", Int(fan.minRPM))).font(.caption2).foregroundStyle(.secondary).fixedSize()
                    .position(x: min(max(x, 30), g.size.width - 90), y: 7)
                Text(L("máx. %@", Int(fan.maxRPM))).font(.caption2).foregroundStyle(.secondary).fixedSize()
                    .position(x: g.size.width - 28, y: 7)
            }
            .frame(height: 14)
        }
    }
}

/// Keeps count of the propeller's rotation. It adds up what it turns on each frame (computing the angle from the time made it jump
/// every time the RPM changed, i.e. every second) and speeds up or slows down gradually. It lives outside the view so the rotation
/// doesn't restart when the screen is redrawn.
@MainActor
private final class FanSpin {
    static let shared = FanSpin()
    private var turns = 0.0              // accumulated turns (only the fractional part matters)
    private var speed = 0.15             // turns per second right now
    private var last: Date?

    func angle(at date: Date, target: Double) -> Double {
        if let last, date > last {
            let dt = min(date.timeIntervalSince(last), 0.1)             // if it was hidden for a while, there is no jump
            speed += (target - speed) * min(1, dt * 2.5)                // the speed change is gradual
            turns = (turns + speed * dt).truncatingRemainder(dividingBy: 1)
        }
        if last.map({ date > $0 }) ?? true { last = date }
        return turns * 360
    }
}

/// Propeller that spins faster the faster the fan goes (to scale: at a real 1,000 RPM nothing would be visible)
struct SpinningFan: View {
    let rpm: Double
    let tint: Color
    var body: some View {
        TimelineView(.animation) { context in
            let angle = FanSpin.shared.angle(at: context.date, target: max(0.15, rpm / 1500))
            Image(systemName: "fan.fill").font(.system(size: 20)).foregroundStyle(tint).rotationEffect(.degrees(angle))
        }
        .frame(width: 40, height: 40)
        .background(Circle().fill(tint.opacity(0.14)))
    }
}

/// Curve chart: temperature horizontal, speed vertical. The five points are dragged with the mouse.
private struct FanCurveEditor: View {
    let fan: FanInfo
    let temp: Double
    let profiles: FanProfiles
    @Binding var selected: Int?

    @State private var dragging: Int?
    private let leftInset: CGFloat = 42, rightInset: CGFloat = 8, topInset: CGFloat = 8, bottomInset: CGFloat = 20
    /// Speed lines: from the fan's minimum to its maximum, every quarter of the range
    private static let levels = [0.0, 0.25, 0.5, 0.75, 1.0]

    private func rpmLabel(_ level: Double) -> Int {
        if level <= 0 { return Int(fan.minRPM) }
        if level >= 1 { return Int(fan.maxRPM) }
        return Int(((fan.minRPM + level * (fan.maxRPM - fan.minRPM)) / 100).rounded()) * 100
    }

    var body: some View {
        let curve = profiles.curve
        GeometryReader { g in
            let plot = CGRect(x: leftInset, y: topInset, width: g.size.width - leftInset - rightInset, height: g.size.height - topInset - bottomInset)
            let x: (Double) -> CGFloat = { plot.minX + CGFloat(($0 - FanCurve.minTemp) / (FanCurve.maxTemp - FanCurve.minTemp)) * plot.width }
            let y: (Double) -> CGFloat = { plot.maxY - CGFloat($0) * plot.height }
            ZStack(alignment: .topLeading) {
                // Background: speed lines (minimum, quarters and maximum)
                ForEach(Self.levels, id: \.self) { l in
                    Path { p in p.move(to: CGPoint(x: plot.minX, y: y(l))); p.addLine(to: CGPoint(x: plot.maxX, y: y(l))) }
                        .stroke(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: l == 0 || l == 1 ? [] : [3, 3]))
                    // The RPM of each line (the middle ones, rounded to 100)
                    Text(verbatim: "\(rpmLabel(l))").font(.caption2).foregroundStyle(.secondary).fixedSize().position(x: leftInset / 2 - 2, y: y(l))
                }
                ForEach(Array(stride(from: 40.0, through: 90.0, by: 10.0)), id: \.self) { t in
                    Text("\(Int(t))°").font(.caption2).foregroundStyle(.secondary).fixedSize().position(x: x(t), y: plot.maxY + 11)
                }

                // Area and line of the curve (flat at the sides)
                let line = Path { p in
                    p.move(to: CGPoint(x: plot.minX, y: y(curve.points[0].level)))
                    for pt in curve.points { p.addLine(to: CGPoint(x: x(pt.temp), y: y(pt.level))) }
                    p.addLine(to: CGPoint(x: plot.maxX, y: y(curve.points[curve.points.count - 1].level)))
                }
                Path { p in
                    p.addPath(line)
                    p.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY)); p.addLine(to: CGPoint(x: plot.minX, y: plot.maxY)); p.closeSubpath()
                }
                .fill(LinearGradient(colors: [Theme.cpu.opacity(0.28), Theme.cpu.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                line.stroke(Theme.cpu, style: StrokeStyle(lineWidth: 2, lineJoin: .round))

                // Where the chip is now
                if temp >= FanCurve.minTemp {
                    let t = min(temp, FanCurve.maxTemp)
                    Path { p in p.move(to: CGPoint(x: x(t), y: plot.minY)); p.addLine(to: CGPoint(x: x(t), y: plot.maxY)) }
                        .stroke(Theme.warn.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Circle().fill(Theme.warn).frame(width: 7, height: 7).position(x: x(t), y: y(curve.level(at: t)))
                }

                // The five points
                ForEach(curve.points.indices, id: \.self) { i in
                    let on = dragging == i || selected == i
                    Circle().fill(Color(nsColor: .windowBackgroundColor)).frame(width: on ? 16 : 13, height: on ? 16 : 13)
                        .overlay(Circle().strokeBorder(Theme.cpu, lineWidth: on ? 3 : 2.5))
                        .position(x: x(curve.points[i].temp), y: y(curve.points[i].level))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if dragging == nil {
                        // The point closest to where the drag started is grabbed
                        dragging = curve.points.indices.min { a, b in
                            hypot(x(curve.points[a].temp) - v.startLocation.x, y(curve.points[a].level) - v.startLocation.y) <
                            hypot(x(curve.points[b].temp) - v.startLocation.x, y(curve.points[b].level) - v.startLocation.y)
                        }
                        selected = dragging
                    }
                    guard let i = dragging else { return }
                    let t = FanCurve.minTemp + Double((v.location.x - plot.minX) / plot.width) * (FanCurve.maxTemp - FanCurve.minTemp)
                    let l = Double((plot.maxY - v.location.y) / plot.height)
                    // The speed snaps in steps of 100 RPM
                    let span = max(fan.maxRPM - fan.minRPM, 1)
                    let rpm = ((fan.minRPM + min(max(l, 0), 1) * span) / 100).rounded() * 100
                    profiles.movePoint(i, temp: t.rounded(), level: (min(max(rpm, fan.minRPM), fan.maxRPM) - fan.minRPM) / span)
                }
                .onEnded { _ in dragging = nil })
        }
        .frame(height: 158)
    }
}

private struct FanCard: View {
    let fan: FanInfo
    /// Average chip temperature (the one the curve uses and the panel shows)
    let chipTemp: Double
    let refresh: @MainActor @Sendable () -> Void
    private let controller = FanController.shared
    private let profiles = FanProfiles.shared
    @State private var selected: Int?

    private var curveOn: Bool { profiles.active == .curva }

    private func rpm(for level: Double) -> Int { Int(((fan.minRPM + level * (fan.maxRPM - fan.minRPM)) / 100).rounded()) * 100 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SpinningFan(rpm: fan.rpm, tint: Theme.cpu)
                VStack(alignment: .leading, spacing: 1) {
                    Text("VENTILADOR").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
                    Text("\(Int(fan.rpm.rounded())) RPM").font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1).fixedSize()
                }
                Spacer(minLength: 8)
                Chip(text: curveOn ? L("Curva") : fan.manual ? L("Manual") : L("Automático"), tint: curveOn ? Theme.cpu : fan.manual ? Theme.warn : Theme.good)
            }
            FanSpeedBar(fan: fan, target: curveOn ? profiles.targetRPM : nil)
            Divider()
            // Two modes: the Mac decides, or you decide with a curve
            HStack(spacing: 8) {
                modeButton(title: L("Automático"), subtitle: L("Lo decide el Mac"), systemImage: "wand.and.stars", tint: Theme.good, active: !curveOn) {
                    profiles.deactivate()
                    controller.setAutomatic(fan: fan.index, done: refresh)
                }
                modeButton(title: curveOn ? L("Curva activa") : L("Curva"),
                           subtitle: curveOn ? (!profiles.engaged ? L("En espera") : "\(profiles.targetRPM ?? Int(fan.rpm)) RPM\(profiles.safety ? L(" · seguridad") : "")") : L("Tú decides la velocidad"),
                           systemImage: "chart.xyaxis.line", tint: Theme.cpu, active: curveOn) {
                    if !curveOn { profiles.activate() }
                }
            }
            if curveOn {
                curveSection
            }
            if controller.busy {
                Label(L("Esperando tu contraseña…"), systemImage: "lock").font(.caption).foregroundStyle(.secondary)
            } else if let message = profiles.notice ?? controller.message {
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            } else if !curveOn && !controller.passwordless {
                Text(L("La curva necesita el acceso sin contraseña: actívalo en Panel de control → Permisos."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 14)
    }

    @ViewBuilder private var curveSection: some View {
        HStack(spacing: 6) {
            Text(L("Preajustes")).font(.caption).foregroundStyle(.secondary)
            presetButton(L("Silencioso"), FanCurve.silent)
            presetButton(L("Equilibrado"), FanCurve.balanced)
            presetButton(L("Frío"), FanCurve.cold)
            Spacer(minLength: 0)
        }
        FanCurveEditor(fan: fan, temp: chipTemp, profiles: profiles, selected: $selected)
        // What the chosen point says, or what is happening right now
        Group {
            if let i = selected, profiles.curve.points.indices.contains(i) {
                let p = profiles.curve.points[i]
                Label(L("Punto %@: a %@° → %@ RPM", i + 1, Int(p.temp), rpm(for: p.level)), systemImage: "circle.fill")
            } else {
                Label(L("Ahora: chip %@° → la curva pide %@ RPM", Int(chipTemp.rounded()), rpm(for: profiles.safety ? 1 : profiles.curve.level(at: chipTemp))), systemImage: "thermometer.medium")
            }
        }
        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        Toggle(isOn: Binding(get: { profiles.autoBelow }, set: { profiles.setAutoBelow($0) })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Automático por debajo del primer punto")).font(.callout.weight(.medium))
                Text(L("Mientras el chip esté por debajo de %@°, lo lleva el Mac; la curva actúa al pasarlos.", Int(profiles.curve.points[0].temp)))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch).controlSize(.small)
        Text(L("Arrastra los puntos para elegir cuántas RPM quieres a cada temperatura. Por seguridad, si el punto más caliente del chip llega a %@°, el ventilador va al máximo pase lo que pase.", Int(FanProfiles.safetyTemp)))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func presetButton(_ title: String, _ preset: FanCurve) -> some View {
        let on = profiles.curve == preset
        return Button(title) { selected = nil; profiles.applyPreset(preset) }
            .buttonStyle(.plain)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(on ? Color.white : Theme.cpu)
            .background(Capsule().fill(on ? Theme.cpu.opacity(0.85) : Theme.cpu.opacity(0.12)))
    }

    private func modeButton(title: String, subtitle: String, systemImage: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage).font(.system(size: 16, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(subtitle).font(.caption).opacity(0.85).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(active ? Color.white : tint)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? tint.opacity(0.85) : tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .disabled(controller.busy)
    }
}

// MARK: - Consumo

/// Wh → "123 Wh" or "1.23 kWh"
func formatEnergy(_ wh: Double) -> String {
    wh >= 1000 ? String(format: "%.2f kWh", wh / 1000) : String(format: "%.0f Wh", wh)
}

private struct PowerPanel: View {
    let stats: StatsStore

    var body: some View {
        let watts = stats.reading.power ?? 0
        let powerTop = chartCeiling(stats.powerHistory, floor: 10)
        // At this average rate, how much energy it would use in a month switched on
        let perMonth = stats.powerAvg * 24 * 30 / 1000
        PanelShell(title: L("Consumo"), icon: "powerplug.fill", tint: Theme.power) {
            HeroCard(title: L("Potencia del Mac"), value: String(format: "%.1f W", watts), detail: L("Lo que gasta todo el equipo ahora mismo"), tint: Theme.power, note: stats.powerHistory.count > 3 ? String(format: "pico %.1f W", stats.powerHistory.max() ?? 0) : nil,
                     series: [(stats.powerHistory, Theme.power)], range: 0...powerTop, rangeNote: L("máx. %@", String(format: "%.0f W", powerTop)))
            TileGrid {
                Tile(icon: "chart.line.flattrend.xyaxis", value: String(format: "%.1f W", stats.powerAvg), caption: L("Promedio"), tint: Theme.power)
                Tile(icon: "arrow.up.to.line", value: String(format: "%.1f W", stats.powerPeak), caption: L("Máximo"), tint: Theme.temp)
                Tile(icon: "sun.max", value: formatEnergy(stats.energyToday), caption: L("Hoy"), tint: Theme.power)
                Tile(icon: "calendar", value: String(format: "≈ %.1f kWh", perMonth), caption: L("Al mes, a este ritmo"), tint: .secondary)
            }
        }
    }
}

// MARK: - Red

private struct NetworkPanel: View {
    let stats: StatsStore

    var body: some View {
        let n = stats.net
        let peakDown = stats.downHistory.max() ?? 0, peakUp = stats.upHistory.max() ?? 0
        let netTop = chartCeiling(stats.downHistory + stats.upHistory, floor: 100_000)
        PanelShell(title: L("Red"), icon: "arrow.up.arrow.down", tint: Theme.accent) {
            HeroCard(title: L("Bajada"), value: formatRate(n.downRate), detail: "↑ \(formatRate(n.upRate))", tint: Theme.accent,
                     note: stats.downHistory.count > 3 ? L("pico %@", formatRate(peakDown)) : nil,
                     series: [(stats.downHistory, Theme.accent), (stats.upHistory, Theme.temp)],
                     range: 0...netTop, rangeNote: L("máx. %@", formatRate(netTop)))
            TileGrid {
                Tile(icon: "arrow.down.circle", value: formatBytes(n.sessionDown), caption: L("Bajado en esta sesión"), tint: Theme.accent)
                Tile(icon: "arrow.up.circle", value: formatBytes(n.sessionUp), caption: L("Subido en esta sesión"), tint: Theme.temp)
                Tile(icon: "arrow.down.to.line", value: formatRate(peakDown), caption: L("Pico de bajada"), tint: .secondary)
                Tile(icon: "arrow.up.to.line", value: formatRate(peakUp), caption: L("Pico de subida"), tint: .secondary)
            }
        }
    }
}

// MARK: - Temperaturas

private struct TempPanel: View {
    let stats: StatsStore

    var body: some View {
        let die = stats.sensors.filter { $0.name.contains("tdie") }.map(\.value)
        let battery = stats.sensors.first { $0.name.lowercased().contains("battery") }?.value
        let cpu = stats.reading.cpuTemp ?? 0
        let tempRange = temperatureRange(stats.tempHistory)
        PanelShell(title: L("Temperaturas"), icon: "thermometer.medium", tint: Theme.temp) {
            HeroCard(title: L("Chip (media)"), value: degrees(stats.reading.cpuTemp),
                     detail: L("Más caliente %@ · más frío %@", degrees(die.max()), degrees(die.min())), tint: Theme.temp,
                     chip: cpu > 85 ? (L("Caliente"), Theme.bad) : nil,
                     series: [(stats.tempHistory, Theme.temp)], range: tempRange, rangeNote: "\(Int(tempRange.lowerBound))°–\(Int(tempRange.upperBound))°")
            // The three temperatures, together and in view
            HStack(spacing: 8) {
                Tile(icon: "cpu", value: degrees(stats.reading.coreTemp), caption: "CPU", tint: Theme.cpu)
                Tile(icon: "display", value: degrees(stats.reading.gpuTemp), caption: "GPU", tint: Theme.gpu)
                Tile(icon: "internaldrive", value: degrees(stats.reading.ssdTemp), caption: "SSD", tint: Theme.disk)
                if let battery { Tile(icon: "battery.75percent", value: degrees(battery), caption: L("Batería"), tint: Theme.ram) }
            }
            ForEach(stats.fans) { fan in
                FanCard(fan: fan, chipTemp: FanProfiles.average(stats) ?? 0) { stats.refresh() }
            }
        }
    }
}
