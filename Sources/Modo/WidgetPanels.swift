import AppKit
import ModoKit
import Observation
import SwiftUI

/// Qué paneles están abiertos ahora (para pedir procesos solo mientras se miran)
@MainActor
@Observable
final class PopoverTracker {
    static let shared = PopoverTracker()
    private(set) var open: Set<WidgetKind> = []
    func set(_ kind: WidgetKind, open value: Bool) { if value { open.insert(kind) } else { open.remove(kind) } }
}

/// Lo que se ve al pulsar el ícono de un widget en la barra de menú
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
            }
        }
        .tint(Theme.accent)
        .id(AppSettings.shared.accent)      // al cambiar el color se redibuja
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

/// Una píldora solo aparece cuando algo pide atención; si todo va normal, no hay nada que decir
func loadChip(_ fraction: Double) -> (String, Color)? {
    fraction > 0.9 ? (L("Alto"), Theme.bad) : nil
}

/// Dato concreto en lugar de una etiqueta de ánimo: lo más alto que llegó en el historial
func peakNote(_ values: [Double]) -> String? { values.count > 3 ? L("pico ") + percent(values.max() ?? 0) : nil }

/// Cuánto tiempo abarca el historial de las gráficas (60 muestras, una por intervalo de actualización)
@MainActor
func historySpan() -> String {
    let seconds = 60 * AppSettings.shared.statsInterval
    return seconds < 90 ? L("Último minuto") : L("Últimos %@ minutos", Int((seconds / 60).rounded()))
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

/// Historial: línea suave con relleno. Se alinea a la derecha (lo más reciente).
struct Sparkline: View {
    let series: [(values: [Double], color: Color)]
    var maxValue: Double = 1

    var body: some View {
        Canvas { ctx, size in
            let step = size.width / CGFloat(StatsStore.historyLength - 1)
            for s in series where s.values.count > 1 {
                var line = Path()
                for (i, v) in s.values.enumerated() {
                    let x = size.width - CGFloat(s.values.count - 1 - i) * step
                    let y = size.height * (1 - CGFloat(min(max(v / max(maxValue, 0.0001), 0), 1)))
                    if i == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                }
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: size.height))
                area.addLine(to: CGPoint(x: size.width - CGFloat(s.values.count - 1) * step, y: size.height))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [s.color.opacity(0.35), s.color.opacity(0.0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(s.color.opacity(0.9)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Tarjeta principal: título pequeño, número grande y estado arriba; la gráfica va debajo, en su propia franja
private struct HeroCard: View {
    let title: String
    let value: String
    var detail: String?
    let tint: Color
    var chip: (String, Color)?
    var note: String?                  // dato callado, a la derecha, cuando no hay nada que avisar
    let series: [(values: [Double], color: Color)]
    var maxValue: Double = 1

    private var hasChart: Bool { series.contains { $0.values.count > 1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
                    Spacer()
                    if let chip { Chip(text: chip.0, tint: chip.1) }
                    else if let note { Text(note).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
                Text(value).font(.system(size: 46, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(tint)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, hasChart ? 8 : 14)
            if hasChart {
                Sparkline(series: series, maxValue: maxValue).frame(height: 54)
            }
        }
        .solidCard(radius: 16, wash: tint.opacity(0.09))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Mosaico con un dato
struct Tile: View {
    let icon: String
    let value: String
    let caption: String
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .card(padding: 11)
    }
}

struct TileGrid<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) { content }
    }
}

/// Barra partida en tramos, con su leyenda debajo
struct SegmentBar: View {
    let parts: [(label: String, value: Double, color: Color)]
    let total: Double
    var memory = true              // true: unidades de memoria (GB binarios); false: de disco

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

/// Núcleos del procesador como un ecualizador: una barra por núcleo, más alta cuanto más trabaja.
/// Van en grupos por tipo (ahorradores, potentes, super), cada uno de su color, con su promedio debajo.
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

/// Procesos con una barra proporcional detrás del nombre. Al tocar uno se abre debajo la barra de «Cerrar» / «Forzar».
struct ProcessBars: View {
    let rows: [ProcessRow]
    let tint: Color
    var closable = true                   // false: solo se mira (la lista de CPU no deja cerrar procesos)
    var preselect: String? = nil          // solo para las capturas de prueba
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
            HeroCard(title: L("Uso del procesador"), value: percent(cpu), detail: historySpan(), tint: Theme.cpu, chip: loadChip(cpu), note: peakNote(stats.cpuHistory), series: [(stats.cpuHistory, Theme.cpu)])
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
        PanelShell(title: "RAM", icon: "memorychip", tint: Theme.ram) {
            HeroCard(title: L("Memoria en uso"), value: percent(fraction), detail: L("%@ de %@", formatBytes(used, memory: true), formatBytes(r.total, memory: true)), tint: Theme.ram,
                     chip: r.pressure >= 2 ? (L("Presión alta"), Theme.warn) : nil, note: L("libre %@", formatBytes(r.free, memory: true)), series: [(stats.ramHistory, Theme.ram)])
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
            HeroCard(title: L("Uso de la gráfica"), value: percent(gpu), detail: historySpan(), tint: Theme.gpu, chip: loadChip(gpu), note: peakNote(stats.gpuHistory), series: [(stats.gpuHistory, Theme.gpu)])
            TileGrid {
                Tile(icon: "paintbrush", value: percent(g.renderer), caption: L("Renderizado"), tint: Theme.gpu)
                Tile(icon: "square.grid.2x2", value: percent(g.tiler), caption: L("Tiler"), tint: Theme.gpu)
                Tile(icon: "memorychip", value: formatBytes(g.memory, memory: true), caption: L("Memoria asignada"), tint: .secondary)
            }
        }
    }
}

// MARK: - Disco (aquí vive «Limpiar disco»)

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

    /// En qué se va el espacio, como la barra de la RAM: se calcula al abrir el panel
    @ViewBuilder
    private func breakdown(total: Double, free: Double) -> some View {
        let b = stats.breakdown
        let parts = b.parts(total: total, free: free)
        VStack(alignment: .leading, spacing: 6) {
            if parts.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("Calculando en qué se va el espacio…")).font(.callout).foregroundStyle(.secondary) }.card()
            } else {
                SegmentBar(parts: parts, total: total, memory: false)
            }
            HStack(spacing: 6) {
                if b.scanning && !parts.isEmpty { ProgressView().controlSize(.mini); Text(L("Calculando…")).font(.caption).foregroundStyle(.secondary) }
                else if b.scannedAt != nil { Button(L("Recalcular")) { b.scanIfNeeded(force: true) }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent) }
                Spacer()
            }
        }
        .onAppear { b.scanIfNeeded() }
    }

    private var overview: some View {
        let d = stats.disk
        let used = stats.reading.ssd ?? 0
        let peak = max((stats.readHistory + stats.writeHistory).max() ?? 1, 1)
        return PanelShell(title: L("Disco"), icon: "internaldrive", tint: Theme.disk, width: 360) {
            HeroCard(title: L("Espacio usado"), value: percent(used), detail: L("%@ libres de %@", formatBytes(d.free), formatBytes(d.total)), tint: Theme.disk,
                     chip: used >= 0.9 ? (L("Casi lleno"), Theme.bad) : nil, note: L("SSD %@", degrees(stats.reading.ssdTemp)), series: [(stats.writeHistory, Theme.temp), (stats.readHistory, Theme.cpu)], maxValue: peak)
            breakdown(total: d.total, free: d.free)
            // Limpiar disco: vive aquí, junto al espacio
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

/// Medidor de velocidad del ventilador: segmentos planos de 0 al máximo, con el mínimo marcado y, si lo hay, el objetivo de la curva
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
                // Marca del mínimo: la velocidad más baja a la que gira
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

/// Lleva la cuenta del giro de la hélice. Suma lo que gira en cada fotograma (calcular el ángulo desde la hora daba un salto
/// cada vez que cambiaban las RPM, o sea cada segundo) y acelera o frena poco a poco. Vive fuera de la vista para que el giro
/// no se reinicie cuando la pantalla se vuelve a dibujar.
@MainActor
private final class FanSpin {
    static let shared = FanSpin()
    private var turns = 0.0              // vueltas acumuladas (solo importa la parte decimal)
    private var speed = 0.15             // vueltas por segundo ahora mismo
    private var last: Date?

    func angle(at date: Date, target: Double) -> Double {
        if let last, date > last {
            let dt = min(date.timeIntervalSince(last), 0.1)             // si estuvo oculta un rato, no se da un salto
            speed += (target - speed) * min(1, dt * 2.5)                // el cambio de velocidad es gradual
            turns = (turns + speed * dt).truncatingRemainder(dividingBy: 1)
        }
        if last.map({ date > $0 }) ?? true { last = date }
        return turns * 360
    }
}

/// Hélice que gira más rápido cuanto más rápido va el ventilador (a escala: a 1 000 RPM reales no se vería nada)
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

/// Gráfica de la curva: temperatura en horizontal, velocidad en vertical. Los cinco puntos se arrastran con el ratón.
private struct FanCurveEditor: View {
    let fan: FanInfo
    let temp: Double
    let profiles: FanProfiles
    @Binding var selected: Int?

    @State private var dragging: Int?
    private let leftInset: CGFloat = 42, rightInset: CGFloat = 8, topInset: CGFloat = 8, bottomInset: CGFloat = 20
    /// Líneas de velocidad: del mínimo al máximo del ventilador, cada cuarto del rango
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
                // Fondo: líneas de velocidad (mínimo, mitad, máximo) y zona de seguridad
                Rectangle().fill(Theme.bad.opacity(0.10))
                    .frame(width: plot.maxX - x(FanProfiles.safetyTemp), height: plot.height)
                    .position(x: (x(FanProfiles.safetyTemp) + plot.maxX) / 2, y: plot.midY)
                ForEach(Self.levels, id: \.self) { l in
                    Path { p in p.move(to: CGPoint(x: plot.minX, y: y(l))); p.addLine(to: CGPoint(x: plot.maxX, y: y(l))) }
                        .stroke(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: l == 0 || l == 1 ? [] : [3, 3]))
                    // Las RPM de cada línea (las de en medio, redondeadas a 100)
                    Text(verbatim: "\(rpmLabel(l))").font(.caption2).foregroundStyle(.secondary).fixedSize().position(x: leftInset / 2 - 2, y: y(l))
                }
                ForEach(Array(stride(from: 40.0, through: 90.0, by: 10.0)), id: \.self) { t in
                    Text("\(Int(t))°").font(.caption2).foregroundStyle(.secondary).fixedSize().position(x: x(t), y: plot.maxY + 11)
                }

                // Área y línea de la curva (plana a los lados)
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

                // Dónde está el chip ahora
                if temp >= FanCurve.minTemp {
                    let t = min(temp, FanCurve.maxTemp)
                    Path { p in p.move(to: CGPoint(x: x(t), y: plot.minY)); p.addLine(to: CGPoint(x: x(t), y: plot.maxY)) }
                        .stroke(Theme.warn.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Circle().fill(Theme.warn).frame(width: 7, height: 7).position(x: x(t), y: y(curve.level(at: t)))
                }

                // Los cinco puntos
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
                        // Se agarra el punto más cercano al lugar donde se empezó a arrastrar
                        dragging = curve.points.indices.min { a, b in
                            hypot(x(curve.points[a].temp) - v.startLocation.x, y(curve.points[a].level) - v.startLocation.y) <
                            hypot(x(curve.points[b].temp) - v.startLocation.x, y(curve.points[b].level) - v.startLocation.y)
                        }
                        selected = dragging
                    }
                    guard let i = dragging else { return }
                    let t = FanCurve.minTemp + Double((v.location.x - plot.minX) / plot.width) * (FanCurve.maxTemp - FanCurve.minTemp)
                    let l = Double((plot.maxY - v.location.y) / plot.height)
                    // La velocidad se ajusta de 100 en 100 RPM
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
    /// Temperatura del punto más caliente del chip (la que usa la curva)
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
            // Dos modos: lo decide el Mac, o lo decides tú con una curva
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
        // Qué dice el punto elegido, o qué hay ahora mismo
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
        Text(L("Arrastra los puntos para elegir cuántas RPM quieres a cada temperatura. Por seguridad, a %@° el ventilador va al máximo pase lo que pase (zona roja).", Int(FanProfiles.safetyTemp)))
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

/// Wh → «123 Wh» o «1,23 kWh»
func formatEnergy(_ wh: Double) -> String {
    wh >= 1000 ? String(format: "%.2f kWh", wh / 1000) : String(format: "%.0f Wh", wh)
}

private struct PowerPanel: View {
    let stats: StatsStore

    var body: some View {
        let watts = stats.reading.power ?? 0
        // A este ritmo medio, cuánta energía gastaría en un mes encendido
        let perMonth = stats.powerAvg * 24 * 30 / 1000
        PanelShell(title: L("Consumo"), icon: "powerplug.fill", tint: Theme.power) {
            HeroCard(title: L("Potencia del Mac"), value: String(format: "%.1f W", watts), detail: L("Lo que gasta todo el equipo ahora mismo"), tint: Theme.power, note: stats.powerHistory.count > 3 ? String(format: "pico %.1f W", stats.powerHistory.max() ?? 0) : nil,
                     series: [(stats.powerHistory, Theme.power)], maxValue: max(stats.powerHistory.max() ?? 10, 10))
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
        PanelShell(title: L("Red"), icon: "arrow.up.arrow.down", tint: Theme.accent) {
            HeroCard(title: L("Bajada"), value: formatRate(n.downRate), detail: "↑ \(formatRate(n.upRate))", tint: Theme.accent,
                     note: stats.downHistory.count > 3 ? L("pico %@", formatRate(peakDown)) : nil,
                     series: [(stats.downHistory, Theme.accent), (stats.upHistory, Theme.temp)],
                     maxValue: max(peakDown, peakUp, 1))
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
        PanelShell(title: L("Temperaturas"), icon: "thermometer.medium", tint: Theme.temp) {
            HeroCard(title: L("Chip (media)"), value: degrees(stats.reading.cpuTemp),
                     detail: L("Más caliente %@ · más frío %@", degrees(die.max()), degrees(die.min())), tint: Theme.temp,
                     chip: cpu > 85 ? (L("Caliente"), Theme.bad) : nil, series: [])
            // Las tres temperaturas, juntas y a la vista
            HStack(spacing: 8) {
                Tile(icon: "cpu", value: degrees(stats.reading.coreTemp), caption: "CPU", tint: Theme.cpu)
                Tile(icon: "display", value: degrees(stats.reading.gpuTemp), caption: "GPU", tint: Theme.gpu)
                Tile(icon: "internaldrive", value: degrees(stats.reading.ssdTemp), caption: "SSD", tint: Theme.disk)
                if let battery { Tile(icon: "battery.75percent", value: degrees(battery), caption: L("Batería"), tint: Theme.ram) }
            }
            ForEach(stats.fans) { fan in
                FanCard(fan: fan, chipTemp: FanProfiles.hotspot(stats) ?? stats.reading.cpuTemp ?? 0) { stats.refresh() }
            }
        }
    }
}
