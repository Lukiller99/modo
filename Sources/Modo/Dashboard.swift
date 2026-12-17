import AppKit
import IOKit
import Observation
import SwiftUI

// MARK: - Datos del equipo (se leen una vez)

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
        // El nombre comercial («Mac mini») solo lo da system_profiler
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

// MARK: - Piezas del Dashboard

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

/// Tarjeta viva de arriba: número grande y su historial debajo
private struct LiveCard: View {
    let title: String
    let value: String
    var caption: String?
    let tint: Color
    var series: [(values: [Double], color: Color)] = []
    var maxValue: Double = 1

    private var hasChart: Bool { series.contains { $0.values.count > 1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(.secondary)
                Text(value).font(.system(size: 28, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                Text(caption ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, hasChart ? 6 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            if hasChart { Sparkline(series: series, maxValue: maxValue).frame(height: 34) }
        }
        .frame(height: 118, alignment: .top)
        .solidCard(radius: 14, wash: tint.opacity(0.09))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.2), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Barra de reparto (usuario / sistema / libre) con su leyenda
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
        // 3 columnas si hay sitio de sobra, 2 en una ventana normal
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

    /// El ícono real de este Mac, el mismo que ves en Finder (si macOS no lo da, un símbolo)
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
                Text(i.chip.isEmpty ? "Este Mac" : "\(i.modelName) (\(i.chipShort))").font(.system(size: 24, weight: .bold))
                Text("\(i.macOS) · encendido hace \(uptimeText())").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Chip(text: "\(formatBytes(i.memory, memory: true)) de memoria", tint: Theme.ram)
                Chip(text: "\(i.logicalCores) núcleos", tint: Theme.cpu)
            }
        }
    }

    // MARK: Tarjetas vivas

    private var live: some View {
        let cpu = stats.reading.cpu ?? 0
        let ram = stats.reading.ram ?? 0
        let gpu = stats.reading.gpu ?? 0
        let ssd = stats.reading.ssd ?? 0
        let peak = max((stats.readHistory + stats.writeHistory).max() ?? 1, 1)
        let fan = stats.fans.first
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 176, maximum: 330), spacing: 10, alignment: .top)], spacing: 10) {
            LiveCard(title: "CPU", value: percent(cpu), caption: peakNote(stats.cpuHistory), tint: Theme.cpu, series: [(stats.cpuHistory, Theme.cpu)])
            LiveCard(title: "Memoria", value: percent(ram), caption: "\(formatBytes(stats.ram.app + stats.ram.wired + stats.ram.compressed, memory: true)) en uso", tint: Theme.ram, series: [(stats.ramHistory, Theme.ram)])
            LiveCard(title: "GPU", value: percent(gpu), caption: peakNote(stats.gpuHistory), tint: Theme.gpu, series: [(stats.gpuHistory, Theme.gpu)])
            LiveCard(title: "Disco", value: percent(ssd), caption: "\(formatBytes(stats.disk.free)) libres", tint: Theme.disk,
                     series: [(stats.writeHistory, Theme.temp), (stats.readHistory, Theme.cpu)], maxValue: peak)
            LiveCard(title: "Temperatura", value: degrees(stats.reading.cpuTemp), caption: "CPU \(degrees(stats.reading.coreTemp)) · GPU \(degrees(stats.reading.gpuTemp))", tint: Theme.temp)
            LiveCard(title: "Consumo", value: stats.reading.power.map { String(format: "%.1f W", $0) } ?? "—", caption: "Promedio \(String(format: "%.1f", stats.powerAvg)) W", tint: Theme.power,
                     series: [(stats.powerHistory, Theme.power)], maxValue: max(stats.powerHistory.max() ?? 10, 10))
            LiveCard(title: "Energía hoy", value: formatEnergy(stats.energyToday), caption: "≈ \(String(format: "%.1f", stats.powerAvg * 24 * 30 / 1000)) kWh al mes", tint: Theme.power)
            LiveCard(title: "Ventilador", value: fan.map { "\(Int($0.rpm.rounded()))" } ?? "—", caption: fan.map { $0.manual ? "RPM · manual" : "RPM · automático" } ?? "Sin ventilador", tint: Theme.cpu)
        }
    }

    // MARK: Rejilla de tarjetas

    /// Las tarjetas de detalle, en filas que comparten altura
    private func cardGrid(_ i: MacInfo, columns: Int) -> some View {
        let cards: [AnyView] = [
            AnyView(processor(i)), AnyView(memory(i)), AnyView(storage(i)), AnyView(graphics(i)),
            AnyView(sensors), AnyView(thisMac(i)),
            AnyView(DashCard(title: "Procesos · CPU", icon: "cpu", tint: Theme.cpu) { ProcessBars(rows: cpuRows, tint: Theme.cpu, closable: false) { String(format: "%.1f%%", $0) } }),
            AnyView(DashCard(title: "Procesos · Memoria", icon: "memorychip", tint: Theme.ram) { ProcessBars(rows: ramRows, tint: Theme.ram) { formatBytes($0, memory: true) } }),
        ]
        let rows = stride(from: 0, to: cards.count, by: columns).map { Array(cards[$0 ..< min($0 + columns, cards.count)]) }
        return Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(rows[r].indices, id: \.self) { c in rows[r][c].frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                    // Una última fila incompleta deja el hueco en blanco
                    if rows[r].count < columns { ForEach(0 ..< (columns - rows[r].count), id: \.self) { _ in Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) } }
                }
            }
        }
    }

    // MARK: Procesador y núcleos

    private func processor(_ i: MacInfo) -> some View {
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        let idle = max(0, 1 - stats.cpuUser - stats.cpuSystem)
        let kinds = stats.coreGroups.map { "\($0.count) \($0.title.lowercased())" }.joined(separator: " · ")
        return DashCard(title: "Procesador", icon: "cpu", tint: Theme.cpu) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "Chip", value: i.chip)
                DetailRow(label: "Núcleos", value: "\(i.physicalCores) físicos, \(i.logicalCores) hilos")
                if !kinds.isEmpty { DetailRow(label: "Tipos", value: kinds) }
                SplitBar(parts: [("Usuario", stats.cpuUser, Theme.cpu), ("Sistema", stats.cpuSystem, Theme.temp), ("Libre", idle, Color.secondary.opacity(0.45))])
                    .padding(.vertical, 2)
                DetailRow(label: "Carga 1 · 5 · 15 min", value: String(format: "%.2f · %.2f · %.2f", load[0], load[1], load[2]))
                DetailRow(label: "Temperatura", value: degrees(stats.reading.cpuTemp), tint: Theme.temp)
            }
        }
    }

    private var cores: some View {
        stats.cores.isEmpty ? AnyView(EmptyView()) : AnyView(DashCard(title: "Núcleos", icon: "square.grid.3x3.fill", tint: Theme.cpu) {
            CoreHeat(cores: stats.cores, groups: stats.coreGroups, framed: false)
        })
    }

    // MARK: Memoria y almacenamiento

    private func memory(_ i: MacInfo) -> some View {
        let r = stats.ram
        let pressure = r.pressure >= 4 ? "Crítica" : r.pressure >= 2 ? "Aviso" : "Normal"
        return DashCard(title: "Memoria", icon: "memorychip", tint: Theme.ram) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "Instalada", value: formatBytes(i.memory, memory: true))
                SplitBar(parts: [("Apps", r.total > 0 ? r.app / r.total : 0, Theme.cpu), ("Cableada", r.total > 0 ? r.wired / r.total : 0, Theme.temp),
                                 ("Comprimida", r.total > 0 ? r.compressed / r.total : 0, Theme.gpu)]).padding(.vertical, 2)
                DetailRow(label: "Libre", value: formatBytes(r.free, memory: true))
                DetailRow(label: "Presión", value: pressure, tint: r.pressure >= 2 ? Theme.warn : Theme.good)
                DetailRow(label: "Swap", value: formatBytes(r.swapUsed, memory: true))
            }
        }
    }

    private func storage(_ i: MacInfo) -> some View {
        let d = stats.disk
        let used = stats.reading.ssd ?? 0
        return DashCard(title: "Almacenamiento", icon: "internaldrive", tint: Theme.disk) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: i.volumeName, value: formatBytes(d.total))
                SplitBar(parts: [("Usado", used, Theme.disk), ("Libre", 1 - used, Color.secondary.opacity(0.45))]).padding(.vertical, 2)
                DetailRow(label: "Lectura ahora", value: formatRate(d.readRate))
                DetailRow(label: "Escritura ahora", value: formatRate(d.writeRate))
                DetailRow(label: "Total leído · escrito", value: "\(formatBytes(d.totalRead)) · \(formatBytes(d.totalWritten))")
                DetailRow(label: "Temperatura SSD", value: degrees(stats.reading.ssdTemp), tint: Theme.temp)
            }
        }
    }

    // MARK: Gráficos, pantalla y sensores

    private func graphics(_ i: MacInfo) -> some View {
        let g = stats.gpuDetail
        return DashCard(title: "Gráficos y pantalla", icon: "display", tint: Theme.gpu) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "GPU", value: i.gpuCores.map { "\(i.chip) · \($0) núcleos" } ?? i.chip)
                DetailRow(label: "Uso · renderizado", value: "\(percent(stats.reading.gpu ?? 0)) · \(percent(g.renderer))")
                DetailRow(label: "Memoria asignada", value: formatBytes(g.memory, memory: true))
                if !i.displays.isEmpty { Divider() }
                ForEach(i.displays) { d in
                    DetailRow(label: d.name + (d.isMain ? " (principal)" : ""), value: "\(d.width)×\(d.height) · \(d.hz) Hz")
                }
            }
        }
    }

    private var sensors: some View {
        let die = stats.sensors.filter { $0.name.contains("tdie") }.map(\.value)
        let fan = stats.fans.first
        return DashCard(title: "Sensores", icon: "thermometer.medium", tint: Theme.temp) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "Chip (media)", value: degrees(stats.reading.cpuTemp), tint: Theme.temp)
                DetailRow(label: "Chip, más caliente · más frío", value: "\(degrees(die.max())) · \(degrees(die.min()))")
                DetailRow(label: "SSD", value: degrees(stats.reading.ssdTemp))
                if let fan {
                    DetailRow(label: "Ventilador", value: "\(Int(fan.rpm.rounded())) RPM")
                    DetailRow(label: "Rango del ventilador", value: "\(Int(fan.minRPM))–\(Int(fan.maxRPM)) RPM")
                }
                DisclosureGroup("Todos los sensores (\(stats.sensors.count))") {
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

    // MARK: Este Mac

    private func thisMac(_ i: MacInfo) -> some View {
        DashCard(title: "Este Mac", icon: "info.circle", tint: Theme.accent) {
            VStack(alignment: .leading, spacing: 9) {
                DetailRow(label: "Modelo", value: i.modelName)
                DetailRow(label: "Identificador", value: i.modelID)
                DetailRow(label: "Chip", value: i.chip)
                DetailRow(label: "Sistema", value: i.macOS)
                HStack(alignment: .firstTextBaseline) {
                    Text("Número de serie").foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    // Oculto por defecto: es un dato que no conviene dejar a la vista
                    Text(showSerial || i.serial.count < 5 ? i.serial : String(repeating: "•", count: i.serial.count - 4) + i.serial.suffix(4))
                        .font(.callout.weight(.medium)).monospacedDigit()
                    Button(showSerial ? "Ocultar" : "Mostrar") { showSerial.toggle() }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent)
                }
                DetailRow(label: "Encendido desde hace", value: uptimeText())
            }
        }
    }
}
