import AppKit
import IOKit
import Observation
import SwiftUI

// MARK: - Machine data (read once)

struct DisplayInfo: Identifiable {
    let id = UUID()
    let name: String
    let width: Int
    let height: Int
    let hz: Int
    let isMain: Bool
}

struct MacInfo {
    var modelName = "Mac"
    var modelID = ""
    var chip = ""
    var serial = ""
    var macOS = ""
    var physicalCores = 0
    var logicalCores = 0
    var memory = 0.0
    var gpuCores: Int?
    var displays: [DisplayInfo] = []
    var volumeName = "Macintosh HD"

    var symbol: String {
        let n = modelName.lowercased()
        if n.contains("mini") { return "macmini.fill" }
        if n.contains("macbook") { return "laptopcomputer" }
        if n.contains("studio") { return "macstudio.fill" }
        if n.contains("imac") { return "desktopcomputer" }
        if n.contains("pro") { return "macpro.gen3.fill" }
        return "desktopcomputer"
    }

    /// «Apple M6» → «M6»
    var chipShort: String { chip.replacingOccurrences(of: "Apple ", with: "") }
}

@MainActor
@Observable
final class MacInfoStore {
    private(set) var info = MacInfo()
    private(set) var loaded = false

    func load() async {
        guard !loaded else { return }
        var i = MacInfo()
        i.chip = Self.sysctlString("machdep.cpu.brand_string") ?? "Chip"
        i.modelID = Self.sysctlString("hw.model") ?? ""
        i.physicalCores = Self.sysctlInt("hw.physicalcpu") ?? 0
        i.logicalCores = Self.sysctlInt("hw.logicalcpu") ?? 0
        i.memory = Double(ProcessInfo.processInfo.physicalMemory)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        i.macOS = "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        i.serial = Self.registryString("IOPlatformExpertDevice", key: "IOPlatformSerialNumber") ?? ""
        i.gpuCores = Self.gpuCoreCount()
        if let name = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName { i.volumeName = name }
        i.displays = NSScreen.screens.enumerated().map { index, s in
            let scale = s.backingScaleFactor
            return DisplayInfo(name: s.localizedName, width: Int(s.frame.width * scale), height: Int(s.frame.height * scale),
                               hz: s.maximumFramesPerSecond, isMain: index == 0)
        }
        // The marketing name ("Mac mini") is only given by system_profiler
        let text = await runCommand("/usr/sbin/system_profiler", ["SPHardwareDataType"])
        if let line = text.split(separator: "\n").first(where: { $0.contains("Model Name:") }) {
            i.modelName = line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "Mac"
        }
        info = i
        loaded = true
    }

    private static func sysctlString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        return sysctlbyname(key, &buffer, &size, nil, 0) == 0 ? String(cString: buffer) : nil
    }
    private static func sysctlInt(_ key: String) -> Int? {
        var v: Int32 = 0; var size = MemoryLayout<Int32>.size
        return sysctlbyname(key, &v, &size, nil, 0) == 0 ? Int(v) : nil
    }
    private static func registryString(_ service: String, key: String) -> String? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(service))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }
    private static func gpuCoreCount() -> Int? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return (IORegistryEntryCreateCFProperty(entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
    }
}

// MARK: - Dashboard pieces

private struct DashCard<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
            }
            content
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card(padding: 14)
    }
}

private struct DetailRow: View {
    let label: String
    let value: String
    var tint: Color?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium).monospacedDigit().foregroundStyle(tint ?? Color.primary).multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

/// Live card on top: big number with its history below
private struct LiveCard: View {
    let title: String
    let value: String
    var caption: String?
    var detail: String?
    let tint: Color
    var series: [(values: [Double], color: Color)] = []
    var range: ClosedRange<Double> = 0...1          // what the chart's height spans
    var rangeNote: String?                          // small note on the chart, e.g. "max. 46 W"
    var symbol: String?                             // faint icon for cards that have no chart

    private var hasChart: Bool { series.contains { $0.values.count > 1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(.secondary)
                Text(value).font(.system(size: 28, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                Text(caption ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(detail ?? " ").font(.caption2).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, hasChart ? 4 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            if hasChart {
                DashChart(series: series, range: range)
                    .frame(height: 52)
                    .overlay(alignment: .topTrailing) {
                        if let rangeNote { Text(rangeNote).font(.system(size: 9)).monospacedDigit().foregroundStyle(.tertiary).padding(.trailing, 10).padding(.top, 1) }
                    }
            }
        }
        .frame(height: 152, alignment: .top)
        .overlay(alignment: .bottomTrailing) {
            if let symbol, !hasChart { Image(systemName: symbol).font(.system(size: 40, weight: .light)).foregroundStyle(tint.opacity(0.16)).padding(14) }
        }
        .solidCard(radius: 14, wash: tint.opacity(0.09))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.2), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Dashboard history chart: a smooth curve (no overshoot), a soft fill, a faint guide at half height and a dot on the latest value.
/// The newest sample is at the right edge; `range` is what the full height stands for (values outside it touch the edge).
private struct DashChart: View {
    let series: [(values: [Double], color: Color)]
    var range: ClosedRange<Double> = 0...1

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = 5                                            // room so the line and the dot aren't cut off
            let step = (size.width - pad) / CGFloat(StatsStore.historyLength - 1)
            let span = max(range.upperBound - range.lowerBound, 0.0001)

            var guide = Path()
            guide.move(to: CGPoint(x: 0, y: size.height / 2)); guide.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            ctx.stroke(guide, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))

            for s in series where s.values.count > 1 {
                let n = s.values.count
                let pts: [CGPoint] = s.values.enumerated().map { i, v in
                    let f = CGFloat(min(max((v - range.lowerBound) / span, 0), 1))
                    return CGPoint(x: size.width - pad - CGFloat(n - 1 - i) * step, y: pad + (size.height - pad * 2) * (1 - f))
                }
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
private func chartCeiling(_ values: [Double], floor: Double) -> Double {
    guard !values.isEmpty else { return floor }
    let sorted = values.sorted()
    let p90 = sorted[Int(Double(sorted.count - 1) * 0.9)]
    let want = max(p90 * 1.3, (values.last ?? 0) * 1.1, floor)
    let magnitude = pow(10, (log10(want)).rounded(.down))
    for m in [1.0, 2.0, 2.5, 5.0, 10.0] where m * magnitude >= want { return m * magnitude }
    return want
}

/// Axis for temperatures: a few degrees around what happened, at least 12° tall
private func temperatureRange(_ values: [Double]) -> ClosedRange<Double> {
    guard let lo = values.min(), let hi = values.max() else { return 30...80 }
    let mid = (lo + hi) / 2, half = max((hi - lo) / 2 + 2, 6)
    return (mid - half).rounded(.down)...(mid + half).rounded(.up)
}

/// Split bar (user / system / free) with its legend
private struct SplitBar: View {
    let parts: [(label: String, value: Double, color: Color)]     // fracciones 0…1
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 3).fill(parts[i].color.opacity(0.9)).frame(width: max(0, g.size.width * parts[i].value - 2))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 10)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
            HStack(spacing: 14) {
                ForEach(parts.indices, id: \.self) { i in
                    HStack(spacing: 5) {
                        Circle().fill(parts[i].color).frame(width: 7, height: 7)
                        Text("\(parts[i].label) \(percent(parts[i].value))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
        }
    }
}

// MARK: - Dashboard

struct DashboardPane: View {
    let stats: StatsStore
    @State private var mac = MacInfoStore()
    @State private var cpuRows: [ProcessRow] = []
    @State private var ramRows: [ProcessRow] = []
    @State private var showSerial = false
    @State private var contentWidth: CGFloat = 900
    private let visibility = PanelVisibility.shared

    var body: some View {
        let i = mac.info
        // 3 columns if there is plenty of room, 2 in a normal window
        let columns = contentWidth >= 1000 ? 3 : 2
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(i)
                live
                cores
                cardGrid(i, columns: columns)
            }
            .frame(maxWidth: 1240, alignment: .leading)
            .padding(.vertical, 24).padding(.horizontal, 32)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        .task { await mac.load() }
        .task(id: visibility.windowOpen) {
            while visibility.windowOpen, !Task.isCancelled {
                cpuRows = await stats.topProcessesByCPU()
                ramRows = await stats.topProcessesByMemory()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: Cabecera

    /// This Mac's real icon, the same one you see in Finder (if macOS doesn't provide it, a symbol)
    @ViewBuilder
    private func macIcon(_ i: MacInfo) -> some View {
        if let icon = NSImage(named: NSImage.computerName) {
            Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().frame(width: 76, height: 76)
        } else {
            IconBadge(symbol: i.symbol, tint: Theme.accent, size: 58)
        }
    }

    private func header(_ i: MacInfo) -> some View {
        HStack(spacing: 16) {
            macIcon(i)
            VStack(alignment: .leading, spacing: 4) {
                Text(i.chip.isEmpty ? L("Este Mac") : "\(i.modelName) (\(i.chipShort))").font(.system(size: 24, weight: .bold))
                Text(L("%@ · encendido hace %@", i.macOS, uptimeText())).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Chip(text: L("%@ de memoria", formatBytes(i.memory, memory: true)), tint: Theme.ram)
                Chip(text: L("%@ núcleos", i.logicalCores), tint: Theme.cpu)
            }
        }
    }

    // MARK: Tarjetas vivas

    private var live: some View {
        let cpu = stats.reading.cpu ?? 0
        let ram = stats.reading.ram ?? 0
        let gpu = stats.reading.gpu ?? 0
        let ssd = stats.reading.ssd ?? 0
        let fan = stats.fans.first
        // Axes: percentages always 0–100 %; rates and power follow their usual peaks (a round number, not the one-off spike)
        let cpuTop = min(chartCeiling(stats.cpuHistory, floor: 0.2), 1)
        let gpuTop = min(chartCeiling(stats.gpuHistory, floor: 0.2), 1)
        let diskTop = chartCeiling(stats.readHistory + stats.writeHistory, floor: 1_000_000)
        let netTop = chartCeiling(stats.downHistory + stats.upHistory, floor: 100_000)
        let powerTop = chartCeiling(stats.powerHistory, floor: 10)
        let tempRange = temperatureRange(stats.tempHistory)
        let fanLow = fan?.minRPM ?? 0
        let fanRange = fanLow...max(fan?.maxRPM ?? 1, fanLow + 1)
        // Full rows, grouped by theme: processing · heat and power · storage and network (2 columns in a narrow window)
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: contentWidth >= 640 ? 3 : 2)
        let die = stats.sensors.filter { $0.name.contains("tdie") }.map(\.value)
        return LazyVGrid(columns: cols, spacing: 10) {
            // Processing
            LiveCard(title: "CPU", value: percent(cpu), caption: peakNote(stats.cpuHistory), detail: L("Usuario %@ · Sistema %@", percent(stats.cpuUser), percent(stats.cpuSystem)), tint: Theme.cpu,
                     series: [(stats.cpuHistory, Theme.cpu)], range: 0...cpuTop, rangeNote: L("máx. %@", percent(cpuTop)))
            LiveCard(title: L("Memoria"), value: percent(ram), caption: L("%@ en uso", formatBytes(stats.ram.app + stats.ram.wired + stats.ram.compressed, memory: true)), detail: L("Swap %@ · Presión %@", formatBytes(stats.ram.swapUsed, memory: true), stats.ram.pressure >= 4 ? L("Crítica") : stats.ram.pressure >= 2 ? L("Aviso") : L("Normal")), tint: Theme.ram, series: [(stats.ramHistory, Theme.ram)])
            LiveCard(title: "GPU", value: percent(gpu), caption: peakNote(stats.gpuHistory), detail: L("Render %@ · %@", percent(stats.gpuDetail.renderer), formatBytes(stats.gpuDetail.memory, memory: true)), tint: Theme.gpu,
                     series: [(stats.gpuHistory, Theme.gpu)], range: 0...gpuTop, rangeNote: L("máx. %@", percent(gpuTop)))
            // Heat and power
            LiveCard(title: L("Temperatura"), value: degrees(stats.reading.cpuTemp), caption: "CPU \(degrees(stats.reading.coreTemp)) · GPU \(degrees(stats.reading.gpuTemp))", detail: L("SSD %@ · Máx. %@", degrees(stats.reading.ssdTemp), degrees(die.max())), tint: Theme.temp,
                     series: [(stats.tempHistory, Theme.temp)], range: tempRange, rangeNote: "\(Int(tempRange.lowerBound))°–\(Int(tempRange.upperBound))°")
            LiveCard(title: L("Ventilador"), value: fan.map { "\(Int($0.rpm.rounded()))" } ?? "—", caption: fan.map { $0.manual ? L("RPM · manual") : L("RPM · automático") } ?? L("Sin ventilador"), detail: fan.map { L("Rango %@–%@", String(Int($0.minRPM)), String(Int($0.maxRPM))) }, tint: Theme.cpu,
                     series: [(stats.fanHistory, Theme.cpu)], range: fanRange)
            LiveCard(title: L("Consumo"), value: stats.reading.power.map { String(format: "%.1f W", $0) } ?? "—", caption: L("Promedio %@ W", String(format: "%.1f", stats.powerAvg)), detail: L("Pico %@ W", String(format: "%.1f", stats.powerPeak)), tint: Theme.power,
                     series: [(stats.powerHistory, Theme.power)], range: 0...powerTop, rangeNote: L("máx. %@", String(format: "%.0f W", powerTop)))
            // Storage and network
            LiveCard(title: L("Disco"), value: percent(ssd), caption: L("%@ libres", formatBytes(stats.disk.free)), detail: "↓ \(formatRate(stats.disk.readRate)) · ↑ \(formatRate(stats.disk.writeRate))", tint: Theme.disk,
                     series: [(stats.writeHistory, Theme.temp), (stats.readHistory, Theme.cpu)], range: 0...diskTop, rangeNote: L("máx. %@", formatRate(diskTop)))
            LiveCard(title: L("Red"), value: "↓ \(formatRate(stats.net.downRate))", caption: "↑ \(formatRate(stats.net.upRate))",
                     detail: L("Sesión ↓ %@ · ↑ %@", formatBytes(stats.net.sessionDown), formatBytes(stats.net.sessionUp)), tint: Theme.accent,
                     series: [(stats.downHistory, Theme.accent), (stats.upHistory, Theme.temp)], range: 0...netTop, rangeNote: L("máx. %@", formatRate(netTop)))
            LiveCard(title: L("Energía hoy"), value: formatEnergy(stats.energyToday), caption: L("≈ %@ kWh al mes", String(format: "%.1f", stats.powerAvg * 24 * 30 / 1000)), detail: L("Esta sesión %@", formatEnergy(stats.energySession)), tint: Theme.power, symbol: "bolt.fill")
        }
    }

    // MARK: Card grid

    /// The detail cards, in rows that share a height
    private func cardGrid(_ i: MacInfo, columns: Int) -> some View {
        let cards: [AnyView] = [
            AnyView(processor(i)), AnyView(memory(i)), AnyView(storage(i)), AnyView(graphics(i)),
            AnyView(sensors), AnyView(thisMac(i)),
            AnyView(DashCard(title: L("Procesos · CPU"), icon: "cpu", tint: Theme.cpu) { ProcessBars(rows: cpuRows, tint: Theme.cpu, closable: false) { String(format: "%.1f%%", $0) } }),
            AnyView(DashCard(title: L("Procesos · Memoria"), icon: "memorychip", tint: Theme.ram) { ProcessBars(rows: ramRows, tint: Theme.ram) { formatBytes($0, memory: true) } }),
        ]
        let rows = stride(from: 0, to: cards.count, by: columns).map { Array(cards[$0 ..< min($0 + columns, cards.count)]) }
        return Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(rows[r].indices, id: \.self) { c in rows[r][c].frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                    // A last, incomplete row leaves the gap blank
                    if rows[r].count < columns { ForEach(0 ..< (columns - rows[r].count), id: \.self) { _ in Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) } }
                }
            }
        }
    }

    // MARK: Processor and cores

    private func processor(_ i: MacInfo) -> some View {
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        let idle = max(0, 1 - stats.cpuUser - stats.cpuSystem)
        let kinds = stats.coreGroups.map { "\($0.count) \($0.title.lowercased())" }.joined(separator: " · ")
        return DashCard(title: L("Procesador"), icon: "cpu", tint: Theme.cpu) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "Chip", value: i.chip)
                DetailRow(label: L("Núcleos"), value: L("%@ físicos, %@ hilos", i.physicalCores, i.logicalCores))
                if !kinds.isEmpty { DetailRow(label: L("Tipos"), value: kinds) }
                SplitBar(parts: [(L("Usuario"), stats.cpuUser, Theme.cpu), (L("Sistema"), stats.cpuSystem, Theme.temp), (L("Libre"), idle, Color.secondary.opacity(0.45))])
                    .padding(.vertical, 2)
                DetailRow(label: L("Carga 1 · 5 · 15 min"), value: String(format: "%.2f · %.2f · %.2f", load[0], load[1], load[2]))
                DetailRow(label: L("Temperatura"), value: degrees(stats.reading.cpuTemp), tint: Theme.temp)
            }
        }
    }

    private var cores: some View {
        stats.cores.isEmpty ? AnyView(EmptyView()) : AnyView(DashCard(title: L("Núcleos"), icon: "square.grid.3x3.fill", tint: Theme.cpu) {
            CoreHeat(cores: stats.cores, groups: stats.coreGroups, framed: false)
        })
    }

    // MARK: Memory and storage

    private func memory(_ i: MacInfo) -> some View {
        let r = stats.ram
        let pressure = r.pressure >= 4 ? L("Crítica") : r.pressure >= 2 ? L("Aviso") : L("Normal")
        return DashCard(title: L("Memoria"), icon: "memorychip", tint: Theme.ram) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: L("Instalada"), value: formatBytes(i.memory, memory: true))
                SplitBar(parts: [(L("Apps"), r.total > 0 ? r.app / r.total : 0, Theme.cpu), (L("Cableada"), r.total > 0 ? r.wired / r.total : 0, Theme.temp),
                                 (L("Comprimida"), r.total > 0 ? r.compressed / r.total : 0, Theme.gpu)]).padding(.vertical, 2)
                DetailRow(label: L("Libre"), value: formatBytes(r.free, memory: true))
                DetailRow(label: L("Presión"), value: pressure, tint: r.pressure >= 2 ? Theme.warn : Theme.good)
                DetailRow(label: L("Swap"), value: formatBytes(r.swapUsed, memory: true))
            }
        }
    }

    private func storage(_ i: MacInfo) -> some View {
        let d = stats.disk
        let used = stats.reading.ssd ?? 0
        return DashCard(title: L("Almacenamiento"), icon: "internaldrive", tint: Theme.disk) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: i.volumeName, value: formatBytes(d.total))
                SplitBar(parts: [(L("Usado"), used, Theme.disk), (L("Libre"), 1 - used, Color.secondary.opacity(0.45))]).padding(.vertical, 2)
                DetailRow(label: L("Lectura ahora"), value: formatRate(d.readRate))
                DetailRow(label: L("Escritura ahora"), value: formatRate(d.writeRate))
                DetailRow(label: L("Total leído · escrito"), value: "\(formatBytes(d.totalRead)) · \(formatBytes(d.totalWritten))")
                DetailRow(label: L("Temperatura SSD"), value: degrees(stats.reading.ssdTemp), tint: Theme.temp)
            }
        }
    }

    // MARK: Graphics, display and sensors

    private func graphics(_ i: MacInfo) -> some View {
        let g = stats.gpuDetail
        return DashCard(title: L("Gráficos y pantalla"), icon: "display", tint: Theme.gpu) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "GPU", value: i.gpuCores.map { L("%@ · %@ núcleos", i.chip, $0) } ?? i.chip)
                DetailRow(label: L("Uso · renderizado"), value: "\(percent(stats.reading.gpu ?? 0)) · \(percent(g.renderer))")
                DetailRow(label: L("Memoria asignada"), value: formatBytes(g.memory, memory: true))
                if !i.displays.isEmpty { Divider() }
                ForEach(i.displays) { d in
                    DetailRow(label: (d.name.isEmpty ? L("Pantalla") : d.name) + (d.isMain ? L(" (principal)") : ""), value: "\(d.width)×\(d.height) · \(d.hz) Hz")
                }
            }
        }
    }

    private var sensors: some View {
        let die = stats.sensors.filter { $0.name.contains("tdie") }.map(\.value)
        let fan = stats.fans.first
        return DashCard(title: L("Sensores"), icon: "thermometer.medium", tint: Theme.temp) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: L("Chip (media)"), value: degrees(stats.reading.cpuTemp), tint: Theme.temp)
                DetailRow(label: L("Chip, más caliente · más frío"), value: "\(degrees(die.max())) · \(degrees(die.min()))")
                DetailRow(label: "SSD", value: degrees(stats.reading.ssdTemp))
                if let fan {
                    DetailRow(label: L("Ventilador"), value: "\(Int(fan.rpm.rounded())) RPM")
                    DetailRow(label: L("Rango del ventilador"), value: "\(Int(fan.minRPM))–\(Int(fan.maxRPM)) RPM")
                }
                DisclosureGroup(L("Todos los sensores (%@)", stats.sensors.count)) {
                    VStack(spacing: 5) {
                        ForEach(stats.sensors.sorted { $0.value > $1.value }, id: \.name) { s in
                            HStack {
                                Text(s.name).font(.caption).lineLimit(1)
                                Spacer()
                                Text(degrees(s.value)).font(.caption.weight(.medium)).monospacedDigit()
                            }.foregroundStyle(.secondary)
                        }
                    }.padding(.top, 6)
                }
                .font(.callout)
            }
        }
    }

    // MARK: This Mac

    private func thisMac(_ i: MacInfo) -> some View {
        DashCard(title: L("Este Mac"), icon: "info.circle", tint: Theme.accent) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: L("Modelo"), value: i.modelName)
                DetailRow(label: L("Identificador"), value: i.modelID)
                DetailRow(label: "Chip", value: i.chip)
                DetailRow(label: L("Sistema"), value: i.macOS)
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Número de serie")).foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    // Hidden by default: it's a piece of data that shouldn't be left in view
                    Text(showSerial || i.serial.count < 5 ? i.serial : String(repeating: "•", count: i.serial.count - 4) + i.serial.suffix(4))
                        .font(.callout.weight(.medium)).monospacedDigit()
                    Button(showSerial ? L("Ocultar") : L("Mostrar")) { showSerial.toggle() }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent)
                }
                DetailRow(label: L("Encendido desde hace"), value: uptimeText())
            }
        }
    }
}
