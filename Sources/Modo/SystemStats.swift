import AppKit
import IOKit
import ModoKit
import Observation
import SwiftUI

// MARK: - Widgets

/// Cada widget tiene su ícono en la barra de menú y su panel. Se pueden activar, quitar y ordenar.
enum WidgetKind: String, CaseIterable, Identifiable {
    case temp, gpu, cpu, ram, disk, network, power, modes
    var id: String { rawValue }

    var title: String {
        switch self {
        case .temp: L("Temperaturas")
        case .gpu: "GPU"
        case .cpu: "CPU"
        case .ram: "RAM"
        case .disk: L("Disco")
        case .network: L("Red")
        case .power: L("Consumo")
        case .modes: L("Modos")
        }
    }
    var summary: String {
        switch self {
        case .temp: L("Temperatura media del chip, en un número.")
        case .gpu: L("Uso de la tarjeta gráfica.")
        case .cpu: L("Uso del procesador, núcleos y procesos.")
        case .ram: L("Memoria en uso, presión y procesos.")
        case .disk: L("Espacio, lectura y escritura. Aquí está «Limpiar disco».")
        case .network: L("Velocidad de bajada y subida, y lo que llevas en esta sesión.")
        case .power: L("Vatios que gasta el Mac, historial y energía acumulada.")
        case .modes: L("Cambiar de modo (Game, Code, Normal…).")
        }
    }
    var icon: String {
        switch self {
        case .temp: "thermometer.medium"
        case .gpu: "display"
        case .cpu: "cpu"
        case .ram: "memorychip"
        case .disk: "internaldrive"
        case .network: "arrow.up.arrow.down"
        case .power: "powerplug.fill"
        case .modes: "bolt.fill"
        }
    }
    static let defaultOrder: [WidgetKind] = [.temp, .gpu, .cpu, .ram, .disk, .network, .power, .modes]   // de izquierda a derecha
}

struct ProcessRow: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let value: Double      // CPU: % · RAM: bytes
    var pids: [pid_t] = []     // todos los procesos con este nombre (la lista los suma)
    var uid: uid_t = 0         // de quién son
}

struct RAMDetail: Equatable {
    var app = 0.0, wired = 0.0, compressed = 0.0, free = 0.0, total = 0.0     // bytes
    var swapUsed = 0.0
    var pressure = 1                                                           // 1 normal · 2 aviso · 4 crítica
}

struct DiskDetail: Equatable {
    var total = 0.0, free = 0.0                       // bytes
    var readRate = 0.0, writeRate = 0.0               // bytes/s
    var totalRead = 0.0, totalWritten = 0.0           // bytes desde que se fabricó el disco
}

struct NetDetail: Equatable {
    var downRate = 0.0, upRate = 0.0                  // bytes/s
    var sessionDown = 0.0, sessionUp = 0.0            // bytes desde que se abrió el panel
}

struct GPUDetail: Equatable {
    var renderer = 0.0, tiler = 0.0                   // 0…1
    var memory = 0.0                                  // bytes asignados
}

/// Lecturas del sistema (sin permisos de administrador), historial y ajustes de los widgets.
/// CPU: ticks de Mach · GPU/disco: IOKit · RAM: host_statistics64 · Temperaturas: sensores HID.
@MainActor
@Observable
final class StatsStore {
    struct Reading: Equatable {
        var cpu: Double?        // 0…1
        var gpu: Double?
        var ram: Double?
        var ssd: Double?
        var cpuTemp: Double?    // °C
        var ssdTemp: Double?
        var coreTemp: Double?   // CPU: media de los sensores de núcleos (SMC: Tp*, Te*)
        var gpuTemp: Double?    // GPU: media de sus sensores (SMC: Tg*)
        var power: Double?      // vatios, consumo total del sistema
        var netDown: Double?    // bytes/s
        var netUp: Double?
    }

    static let historyLength = 60

    private(set) var reading = Reading()
    private(set) var cpuHistory: [Double] = []
    private(set) var gpuHistory: [Double] = []
    private(set) var ramHistory: [Double] = []
    private(set) var net = NetDetail()
    private(set) var downHistory: [Double] = []
    private(set) var upHistory: [Double] = []
    @ObservationIgnored private var lastNet: [String: (down: UInt32, up: UInt32)] = [:]
    @ObservationIgnored private var lastNetAt: Date?
    private(set) var readHistory: [Double] = []
    private(set) var writeHistory: [Double] = []
    private(set) var cores: [Double] = []
    private(set) var cpuUser = 0.0
    private(set) var cpuSystem = 0.0
    private(set) var ram = RAMDetail()
    private(set) var disk = DiskDetail()
    private(set) var gpuDetail = GPUDetail()
    private(set) var sensors: [SensorReading] = []
    private(set) var fans: [FanInfo] = []
    private(set) var powerHistory: [Double] = []
    let breakdown = DiskBreakdown()
    @ObservationIgnored private var tempBusy = false          // hay una lectura de temperaturas en curso
    private(set) var powerAvg = 0.0          // vatios, desde que se abrió Modo
    private(set) var powerPeak = 0.0
    private(set) var energyToday = 0.0       // Wh (solo cuenta el tiempo que Modo estuvo abierto)
    private(set) var energySession = 0.0
    @ObservationIgnored private var powerSum = 0.0
    @ObservationIgnored private var powerCount = 0
    @ObservationIgnored private var lastPowerAt: Date?
    @ObservationIgnored private var lastEnergySave = Date.distantPast
    @ObservationIgnored private var energyDay = StatsStore.dayKey()

    private(set) var enabled: Set<WidgetKind>
    private(set) var order: [WidgetKind]
    /// La app lo usa para crear o quitar los íconos de la barra cuando cambian los ajustes
    @ObservationIgnored var onSettingsChange: (() -> Void)?

    @ObservationIgnored private var lastCores: [[UInt64]] = []   // por núcleo: user, system, idle, nice
    @ObservationIgnored private var lastIO: (read: Double, write: Double, at: Date)?
    @ObservationIgnored private let tempWorker = TempWorker()
    @ObservationIgnored private let smc = SMC()
    let coreGroups = CoreGroup.read()

    init() {
        let d = UserDefaults.standard
        if let raw = d.array(forKey: "widgets.enabled") as? [String] { enabled = Set(raw.compactMap(WidgetKind.init(rawValue:))) } else { enabled = Set(WidgetKind.allCases) }
        var saved = (d.array(forKey: "widgets.order") as? [String] ?? []).compactMap(WidgetKind.init(rawValue:))
        for kind in WidgetKind.defaultOrder where !saved.contains(kind) {
            // El widget nuevo de Red va junto al de Disco; los demás, al final
            if kind == .network, let i = saved.firstIndex(of: .disk) { saved.insert(kind, at: i + 1) } else { saved.append(kind) }
        }
        order = saved
        energyToday = d.double(forKey: "power.wh." + energyDay)
        // El widget de Consumo es nuevo: se enciende una sola vez; si luego lo quitas, se respeta
        if !d.bool(forKey: "widgets.power.added") {
            d.set(true, forKey: "widgets.power.added")
            if d.array(forKey: "widgets.enabled") != nil { enabled.insert(.power); d.set(enabled.map(\.rawValue), forKey: "widgets.enabled") }
        }
        // Igual con el de Red
        if !d.bool(forKey: "widgets.network.added") {
            d.set(true, forKey: "widgets.network.added")
            if d.array(forKey: "widgets.enabled") != nil { enabled.insert(.network); d.set(enabled.map(\.rawValue), forKey: "widgets.enabled") }
        }
    }

    private static func dayKey() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }

    // MARK: Ajustes

    func isEnabled(_ kind: WidgetKind) -> Bool { enabled.contains(kind) }
    /// Los widgets activos, de izquierda a derecha
    var active: [WidgetKind] { order.filter(enabled.contains) }

    func setEnabled(_ kind: WidgetKind, _ value: Bool) {
        if value { enabled.insert(kind) } else { enabled.remove(kind) }
        UserDefaults.standard.set(enabled.map(\.rawValue), forKey: "widgets.enabled")
        onSettingsChange?()
        refresh()
    }

    func move(_ kind: WidgetKind, by step: Int) {
        guard let i = order.firstIndex(of: kind), order.indices.contains(i + step) else { return }
        order.swapAt(i, i + step)
        UserDefaults.standard.set(order.map(\.rawValue), forKey: "widgets.order")
        onSettingsChange?()
    }

    // MARK: Lectura

    /// Se lee lo que tiene widget activo, o todo si el Dashboard está abierto
    private func wants(_ kind: WidgetKind) -> Bool { enabled.contains(kind) || PanelVisibility.shared.windowOpen }

    func refresh() {
        var r = Reading()
        if wants(.cpu) { r.cpu = readCPU() }
        if wants(.gpu) { r.gpu = readGPU() }
        if wants(.ram) { r.ram = readMemoryUsage()?.fraction; ram = readRAM() }
        if wants(.disk) { r.ssd = readDisk() }
        if wants(.temp) || wants(.cpu) || wants(.disk) || FanProfiles.shared.active == .curva { readTemperatures(&r) }
        if wants(.power) { readPower(&r) }
        if wants(.network) { readNetwork(); r.netDown = net.downRate; r.netUp = net.upRate } else { lastNet = [:]; lastNetAt = nil }
        if r != reading { reading = r }
        if let v = r.cpu { push(&cpuHistory, v) }
        if let v = r.gpu { push(&gpuHistory, v) }
        if let v = r.ram { push(&ramHistory, v) }
        if let v = r.power { push(&powerHistory, v) }
    }

    /// Consumo total del sistema (clave PSTR del SMC, en vatios): sin permisos. Se integra en el tiempo para sacar Wh.
    private func readPower(_ r: inout Reading) {
        guard let smc, let watts = smc.readFloat("PSTR"), watts >= 0, watts < 1000 else { return }
        r.power = watts
        let now = Date()
        let today = Self.dayKey()
        if today != energyDay { energyDay = today; energyToday = 0 }
        if let last = lastPowerAt {
            let wh = watts * min(now.timeIntervalSince(last), 30) / 3600      // un hueco largo (suspensión) no cuenta
            energyToday += wh; energySession += wh
        }
        lastPowerAt = now
        powerSum += watts; powerCount += 1
        powerAvg = powerSum / Double(powerCount)
        powerPeak = max(powerPeak, watts)
        if now.timeIntervalSince(lastEnergySave) > 30 {
            UserDefaults.standard.set(energyToday, forKey: "power.wh." + energyDay)
            lastEnergySave = now
        }
    }

    /// Solo para las capturas del README: una escena de ejemplo tranquila y coherente. Rellena un minuto de historial con curvas
    /// suaves y pone en las tarjetas las mismas cifras con las que terminan esas curvas (el Mac real puede estar bajo carga
    /// justo al hacer la captura, y las líneas saldrían planas). No toca nada del Mac ni se guarda.
    func seedDemoHistory() {
        let n = Self.historyLength
        func wave(_ end: Double, amp: Double, phase: Double, spiky: Bool = false, range: ClosedRange<Double>) -> [Double] {
            var out: [Double] = (0..<n).map { i in
                let t = Double(i)
                var w = 0.6 * sin(t / 6.5 + phase) + 0.3 * sin(t / 2.4 + phase * 2) + 0.1 * sin(t * 1.3 + phase * 3)
                if spiky { w = max(w, -0.2) * 1.4 }
                return end + amp * w
            }
            let gap = end - out[n - 1]                                           // el final cae justo en `end`
            for k in 0..<10 { out[n - 1 - k] += gap * (1 - Double(k) / 10) }
            return out.map { min(max($0, range.lowerBound), range.upperBound) }
        }
        cpuHistory = wave(0.27, amp: 0.16, phase: 0.4, range: 0.02...0.95)
        gpuHistory = wave(0.22, amp: 0.14, phase: 2.1, range: 0.01...0.95)
        ramHistory = wave(reading.ram ?? 0.62, amp: 0.012, phase: 1.2, range: 0.05...0.99)
        powerHistory = wave(15.2, amp: 4.5, phase: 3.3, range: 5...60)
        readHistory = wave(6_000_000, amp: 5_000_000, phase: 0.9, spiky: true, range: 50_000...60_000_000)
        writeHistory = wave(3_000_000, amp: 2_500_000, phase: 4.2, spiky: true, range: 50_000...60_000_000)
        downHistory = wave(1_800_000, amp: 1_500_000, phase: 5.0, spiky: true, range: 20_000...20_000_000)
        upHistory = wave(160_000, amp: 120_000, phase: 2.7, spiky: true, range: 5_000...2_000_000)
        // Cifras de las tarjetas = el último punto de cada curva
        reading.cpu = cpuHistory[n - 1]; reading.gpu = gpuHistory[n - 1]; reading.power = powerHistory[n - 1]
        reading.cpuTemp = 54; reading.coreTemp = 55; reading.gpuTemp = 52; reading.ssdTemp = 47
        cpuUser = reading.cpu! * 0.72; cpuSystem = reading.cpu! * 0.28
        gpuDetail.renderer = reading.gpu!; gpuDetail.tiler = reading.gpu! * 0.4
        disk.readRate = readHistory[n - 1]; disk.writeRate = writeHistory[n - 1]
        net.downRate = downHistory[n - 1]; net.upRate = upHistory[n - 1]
        net.sessionDown = downHistory.reduce(0, +); net.sessionUp = upHistory.reduce(0, +)
        powerAvg = powerHistory.reduce(0, +) / Double(n); powerPeak = powerHistory.max() ?? 0
        energyToday = 184; energySession = 6
        fans = fans.map { var f = $0; f.rpm = 1180; f.manual = false; return f }
        sensors = sensors.map { $0.name.contains("tdie") ? SensorReading(name: $0.name, value: min($0.value, 61)) : $0 }
        cores = cores.enumerated().map { i, _ in [0.38, 0.30, 0.18, 0.12, 0.10, 0.08, 0.34, 0.27, 0.05, 0.04, 0.12, 0.09][i % 12] }
    }

    private func push(_ array: inout [Double], _ value: Double) {
        array.append(value)
        if array.count > Self.historyLength { array.removeFirst(array.count - Self.historyLength) }
    }

    private func readCPU() -> Double? {
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        var cpus: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpus, &info, &count) == KERN_SUCCESS, let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        let states = Int(CPU_STATE_MAX)
        var now: [[UInt64]] = []
        for i in 0..<Int(cpus) {
            now.append([UInt64(info[i * states + Int(CPU_STATE_USER)]), UInt64(info[i * states + Int(CPU_STATE_SYSTEM)]),
                        UInt64(info[i * states + Int(CPU_STATE_IDLE)]), UInt64(info[i * states + Int(CPU_STATE_NICE)])])
        }
        defer { lastCores = now }
        guard lastCores.count == now.count else { return nil }
        var perCore: [Double] = []
        var user = 0.0, system = 0.0, idle = 0.0
        for i in now.indices {
            let d = zip(now[i], lastCores[i]).map { Double($0 &- $1) }   // user, system, idle, nice
            let total = d.reduce(0, +)
            guard total > 0 else { perCore.append(0); continue }
            perCore.append((d[0] + d[1] + d[3]) / total)
            user += d[0] + d[3]; system += d[1]; idle += d[2]
        }
        let all = user + system + idle
        guard all > 0 else { return nil }
        cores = perCore; cpuUser = user / all; cpuSystem = system / all
        return (user + system) / all
    }

    private func readGPU() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let perf = dict["PerformanceStatistics"] as? [String: Any],
               let util = (perf["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, util / 100)
                gpuDetail = GPUDetail(renderer: ((perf["Renderer Utilization %"] as? NSNumber)?.doubleValue ?? 0) / 100,
                                      tiler: ((perf["Tiler Utilization %"] as? NSNumber)?.doubleValue ?? 0) / 100,
                                      memory: (perf["Alloc system memory"] as? NSNumber)?.doubleValue ?? 0)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return best
    }

    /// RAM como la cuenta Modo: app + cableada + comprimida
    private func readRAM() -> RAMDetail {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        var detail = RAMDetail()
        detail.total = Double(ProcessInfo.processInfo.physicalMemory)
        if result == KERN_SUCCESS {
            let page = Double(sysconf(_SC_PAGESIZE))
            detail.app = Double(stats.internal_page_count &- min(stats.internal_page_count, stats.purgeable_count)) * page
            detail.wired = Double(stats.wire_count) * page
            detail.compressed = Double(stats.compressor_page_count) * page
            detail.free = max(0, detail.total - detail.app - detail.wired - detail.compressed)
        }
        var swap = xsw_usage(); var size = MemoryLayout<xsw_usage>.stride
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { detail.swapUsed = Double(swap.xsu_used) }
        var level: Int32 = 1; var lsize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &lsize, nil, 0) == 0 { detail.pressure = Int(level) }
        return detail
    }

    /// Espacio usado como lo cuenta Finder (lo «purgable» cuenta como libre) y lectura/escritura del disco
    private func readDisk() -> Double? {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity, total > 0, let free = v.volumeAvailableCapacityForImportantUsage else { return nil }
        var d = disk
        d.total = Double(total); d.free = Double(free)
        if let io = readIO() {
            d.totalRead = io.read; d.totalWritten = io.write
            if let last = lastIO, io.at.timeIntervalSince(last.at) > 0.2 {
                let dt = io.at.timeIntervalSince(last.at)
                d.readRate = max(0, (io.read - last.read) / dt); d.writeRate = max(0, (io.write - last.write) / dt)
                push(&readHistory, d.readRate); push(&writeHistory, d.writeRate)
            }
            lastIO = (io.read, io.write, io.at)
        }
        disk = d
        return 1 - Double(free) / Double(total)
    }

    /// Red: contadores de las interfaces físicas (Wi-Fi y Ethernet, «en*»). Son de 32 bits: se suman las diferencias, que aguantan el desbordamiento.
    private func readNetwork() {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return }
        defer { freeifaddrs(ifap) }
        var now: [String: (down: UInt32, up: UInt32)] = [:]
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let addr = i.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let raw = i.pointee.ifa_data else { continue }
            let name = String(cString: i.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let d = raw.assumingMemoryBound(to: if_data.self).pointee
            now[name] = (d.ifi_ibytes, d.ifi_obytes)
        }
        let at = Date()
        if let lastAt = lastNetAt, at.timeIntervalSince(lastAt) > 0.2 {
            var down = 0.0, up = 0.0
            for (name, v) in now { if let o = lastNet[name] { down += Double(v.down &- o.down); up += Double(v.up &- o.up) } }
            let dt = at.timeIntervalSince(lastAt)
            var n = net
            n.downRate = down / dt; n.upRate = up / dt
            n.sessionDown += down; n.sessionUp += up
            net = n
            push(&downHistory, n.downRate); push(&upHistory, n.upRate)
        }
        lastNet = now; lastNetAt = at
    }

    /// Bytes leídos y escritos por el disco interno (el controlador que más ha movido)
    private func readIO() -> (read: Double, write: Double, at: Date)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: (Double, Double)?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any], let st = dict["Statistics"] as? [String: Any] {
                let r = (st["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0, w = (st["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
                if r + w > (best.map { $0.0 + $0.1 } ?? 0) { best = (r, w) }
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return best.map { ($0.0, $0.1, Date()) }
    }

    /// Las temperaturas tardan ~20 ms en leerse (sensores del sistema, uno por uno): en el hilo principal, que también dibuja
    /// la pantalla, cada lectura era un tirón en la hélice. Se leen en un hilo aparte y se aplican cuando llegan, así que los
    /// números pueden ir un segundo por detrás. El ventilador (rápido) sí se lee aquí.
    private func readTemperatures(_ r: inout Reading) {
        if let smc { let now = FanReader.read(smc); if now != fans { fans = now } }
        r.cpuTemp = reading.cpuTemp; r.ssdTemp = reading.ssdTemp; r.coreTemp = reading.coreTemp; r.gpuTemp = reading.gpuTemp   // lo último que llegó
        guard !tempBusy else { return }                       // si la lectura anterior no ha vuelto, no se pide otra
        tempBusy = true
        let all = PanelVisibility.shared.windowOpen, worker = tempWorker
        Task.detached(priority: .utility) { [weak self] in
            let snapshot = worker.read(all: all)
            await self?.applyTemperatures(snapshot)
        }
    }

    private func applyTemperatures(_ t: TempSnapshot) {
        tempBusy = false
        if t.sensors != sensors { sensors = t.sensors }
        var r = reading
        r.cpuTemp = t.cpuTemp; r.ssdTemp = t.ssdTemp; r.coreTemp = t.coreTemp; r.gpuTemp = t.gpuTemp
        if r != reading { reading = r }
    }

    // MARK: Procesos (se piden solo cuando un panel está abierto)

    func topProcessesByCPU() async -> [ProcessRow] {
        Self.parse(await runCommand("/bin/ps", ["-Aceo", "pid,uid,pcpu,comm", "-r"]), limit: 6, sum: false)
    }

    func topProcessesByMemory() async -> [ProcessRow] {
        Self.parse(await runCommand("/bin/ps", ["-Aceo", "pid,uid,rss,comm", "-m"]), limit: 7, sum: true, scale: 1024)
    }

    private static func parse(_ text: String, limit: Int, sum: Bool, scale: Double = 1) -> [ProcessRow] {
        var totals: [String: Double] = [:], order: [String] = [], pids: [String: [pid_t]] = [:], owners: [String: uid_t] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = pid_t(parts[0]), let uid = uid_t(parts[1]), let value = Double(parts[2]) else { continue }
            let name = String(parts[3]).trimmingCharacters(in: .whitespaces)
            if totals[name] == nil { order.append(name); owners[name] = uid }
            totals[name, default: 0] += value * scale
            pids[name, default: []].append(pid)
        }
        let rows = order.map { ProcessRow(name: $0, value: totals[$0] ?? 0, pids: pids[$0] ?? [], uid: owners[$0] ?? 0) }
        return Array((sum ? rows.sorted { $0.value > $1.value } : rows).prefix(limit))
    }
}

/// Un tipo de núcleo del chip (Apple Silicon mezcla varios) y cuántos hay
struct CoreGroup: Equatable {
    let name: String        // Efficiency, Performance, Super…
    let count: Int

    var title: String {
        switch name {
        case "Efficiency": L("Eficiencia")
        case "Performance": L("Rendimiento")
        case "Super": "Super"
        default: name
        }
    }
    var hint: String {
        switch name {
        case "Efficiency": L("tareas de fondo, gastan poco")
        case "Performance": L("tareas pesadas")
        case "Super": L("lo más exigente")
        default: ""
        }
    }

    /// Los grupos en el orden en que el sistema numera los núcleos: de los más ahorradores a los más potentes
    static func read() -> [CoreGroup] {
        func int(_ key: String) -> Int? { var v: Int32 = 0; var size = MemoryLayout<Int32>.size; return sysctlbyname(key, &v, &size, nil, 0) == 0 ? Int(v) : nil }
        func text(_ key: String) -> String? {
            var size = 0
            guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            return sysctlbyname(key, &buffer, &size, nil, 0) == 0 ? String(cString: buffer) : nil
        }
        guard let levels = int("hw.nperflevels"), levels > 0 else { return [] }
        return (0..<levels).reversed().compactMap { i in
            guard let name = text("hw.perflevel\(i).name"), let count = int("hw.perflevel\(i).logicalcpu") else { return nil }
            return CoreGroup(name: name, count: count)
        }
    }
}

struct SensorReading: Equatable {
    let name: String
    let value: Double
}

/// Ejecuta un programa y devuelve lo que imprime (fuera del hilo principal)
func runCommand(_ path: String, _ args: [String]) async -> String {
    await Task.detached {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }.value
}

/// Temperaturas del chip y del SSD. Usa los sensores HID que Apple no documenta, cargados en tiempo de ejecución:
/// si en alguna versión de macOS desaparecen, simplemente devuelve una lista vacía y los números se muestran como «—».
final class TemperatureReader {
    private typealias CreateF = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchF = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias CopyServicesF = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropF = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventF = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias FloatF = @convention(c) (CFTypeRef, Int32) -> Double

    private let client: CFTypeRef?
    private let copyServices: CopyServicesF?
    private let copyProp: CopyPropF?
    private let copyEvent: CopyEventF?
    private let getFloat: FloatF?

    init() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let c = dlsym(handle, "IOHIDEventSystemClientCreate"), let m = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let s = dlsym(handle, "IOHIDEventSystemClientCopyServices"), let p = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let e = dlsym(handle, "IOHIDServiceClientCopyEvent"), let f = dlsym(handle, "IOHIDEventGetFloatValue"),
              let created = unsafeBitCast(c, to: CreateF.self)(kCFAllocatorDefault)?.takeRetainedValue() else {
            client = nil; copyServices = nil; copyProp = nil; copyEvent = nil; getFloat = nil; return
        }
        unsafeBitCast(m, to: SetMatchF.self)(created, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        client = created
        copyServices = unsafeBitCast(s, to: CopyServicesF.self)
        copyProp = unsafeBitCast(p, to: CopyPropF.self)
        copyEvent = unsafeBitCast(e, to: CopyEventF.self)
        getFloat = unsafeBitCast(f, to: FloatF.self)
    }

    /// Los sensores que responden y su nombre. La lista no cambia mientras el Mac está encendido, así que se pide una vez
    /// (y se renueva de vez en cuando): pedirla y leer el nombre de cada sensor en cada lectura costaba ~40 ms en el hilo principal.
    private var cached: [(service: AnyObject, name: String)] = []
    private var cachedAt = Date.distantPast

    private func rebuild() {
        guard let client, let copyServices, let copyProp, let copyEvent,
              let services = copyServices(client)?.takeRetainedValue() as [AnyObject]? else { return }
        cached = services.compactMap { service in
            let name = (copyProp(service, "Product" as CFString)?.takeRetainedValue() as? String) ?? ""
            guard !name.isEmpty, copyEvent(service, 15, 0, 0) != nil else { return nil }
            return (service, name)
        }
        cachedAt = Date()
    }

    /// Los únicos sensores que usa la app fuera del Dashboard: núcleo del chip («tdie»), SSD («NAND») y batería.
    /// Leer los ~60 sensores cada segundo bloqueaba ~40 ms el hilo que dibuja la pantalla (la hélice daba un tirón).
    private static func isUsed(_ name: String) -> Bool {
        name.contains("tdie") || name.contains("NAND") || name.localizedCaseInsensitiveContains("battery")
    }

    /// Temperaturas (nombre, °C). `all` = todos los sensores (solo el Dashboard enseña la lista completa); si no, solo los que se usan.
    func readAll(all: Bool) -> [SensorReading] {
        guard client != nil, let copyEvent, let getFloat else { return [] }
        if cached.isEmpty || Date().timeIntervalSince(cachedAt) > 300 { rebuild() }
        var result: [SensorReading] = []
        for (service, name) in cached where all || Self.isUsed(name) {
            guard let event = copyEvent(service, 15, 0, 0)?.takeRetainedValue() else { continue }
            let value = getFloat(event, 15 << 16)
            guard value > 0, value < 150 else { continue }
            result.append(SensorReading(name: name, value: value))
        }
        return result
    }
}

/// Lo que lee el hilo aparte: sensores (nombre, °C) y las medias del chip
struct TempSnapshot: Sendable {
    var sensors: [SensorReading] = []
    var cpuTemp: Double?     // media de los sensores «tdie»
    var ssdTemp: Double?     // media de los «NAND»
    var coreTemp: Double?    // CPU según el SMC (Tp*, Te*)
    var gpuTemp: Double?     // GPU según el SMC (Tg*)
}

/// Lee las temperaturas fuera del hilo principal. Solo lo usa una lectura a la vez (StatsStore no pide otra hasta que vuelve la anterior).
final class TempWorker: @unchecked Sendable {
    private let reader = TemperatureReader()
    private let smc = SMC()
    private var cpuKeys: [String]?          // claves del SMC de núcleos (se buscan una sola vez)
    private var gpuKeys: [String]?

    func read(all: Bool) -> TempSnapshot {
        var t = TempSnapshot()
        let sensors = reader.readAll(all: all)
        t.sensors = sensors
        let die = sensors.filter { $0.name.contains("tdie") }.map(\.value)
        let nand = sensors.filter { $0.name.contains("NAND") }.map(\.value)
        t.cpuTemp = die.isEmpty ? nil : die.reduce(0, +) / Double(die.count)
        t.ssdTemp = nand.isEmpty ? nil : nand.reduce(0, +) / Double(nand.count)
        if let smc {
            if cpuKeys == nil { (cpuKeys, gpuKeys) = smc.temperatureKeys() }
            func mean(_ keys: [String]) -> Double? {
                let v = keys.compactMap { smc.readFloat($0) }.filter { $0 > 5 && $0 < 130 }
                return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
            }
            t.coreTemp = mean(cpuKeys ?? [])
            t.gpuTemp = mean(gpuKeys ?? [])
        }
        return t
    }
}

// MARK: - Lo que se dibuja en la barra de menú (un ícono por widget)

/// Columna apilada (nombre pequeño arriba, valor abajo) o línea compacta. Se pinta como imagen «plantilla».
struct WidgetBarView: View {
    let kind: WidgetKind
    let reading: StatsStore.Reading
    var compact = false
    var padding: CGFloat = 8
    var look = WidgetLook()

    private func pct(_ v: Double?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }
    private func deg(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "—" }

    private var scale: CGFloat { look.size.scale }
    private var design: Font.Design { look.font.design }
    private var labelDesign: Font.Design { look.font == .redondeada ? .default : look.font.design }

    /// 0…1: qué tan «lleno» está lo que mide el widget (para colorear según la carga)
    private var fraction: Double {
        switch kind {
        case .cpu: reading.cpu ?? 0
        case .gpu: reading.gpu ?? 0
        case .ram: reading.ram ?? 0
        case .disk: reading.ssd ?? 0
        case .power: min((reading.power ?? 0) / 60, 1)
        case .temp: min(((reading.cpuTemp ?? reading.coreTemp) ?? 0) / 100, 1)
        default: 0
        }
    }
    private var dataColor: Color {
        switch kind {
        case .cpu: Theme.cpu
        case .gpu: Theme.gpu
        case .ram: Theme.ram
        case .disk: Theme.disk
        case .power: Theme.power
        case .temp: Theme.temp
        case .network: Theme.accent
        default: Theme.accent
        }
    }
    /// Automático = imagen «plantilla» (macOS la pinta del color de la barra); los demás, color propio
    private var textColor: Color {
        if let own = look.tint(kind).color { return own }
        return switch look.color {
        case .automatico: .black
        case .blanco: .white
        case .acento: Theme.accent
        case .porDato: Theme.level(fraction, base: dataColor)
        case .segunCarga: Theme.level(fraction, base: Theme.good)
        }
    }

    private var label: String { kind == .disk ? "SSD" : kind == .temp ? "TEMP" : kind.title.uppercased() }
    private var value: String {
        switch kind {
        case .cpu: pct(reading.cpu)
        case .gpu: pct(reading.gpu)
        case .ram: pct(reading.ram)
        case .disk: pct(reading.ssd)
        case .power: reading.power.map { String(format: "%.1f W", $0) } ?? "—"
        case .temp: deg(reading.cpuTemp ?? reading.coreTemp)      // la media del chip, la misma «Chip (media)» del panel
        default: ""
        }
    }

    /// Velocidad corta para la barra: «0», «850K», «1.4M» (sin «0K»: se confunde con «OK»)
    private func barRate(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v >= 1_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 1_000 { return String(format: "%.0fK", v / 1_000) }
        return "0"
    }
    private func rateLine(_ symbol: String, _ v: Double?) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 7.5 * scale, weight: .bold)).opacity(0.65)
            Text(barRate(v)).font(.system(size: 10.5 * scale, weight: .semibold, design: design)).monospacedDigit()
        }
    }

    var body: some View {
        Group {
            if kind == .network {
                if compact {
                    Text("↓\(barRate(reading.netDown)) ↑\(barRate(reading.netUp))").font(.system(size: 12 * scale, weight: .semibold, design: design)).monospacedDigit()
                } else {
                    VStack(alignment: .trailing, spacing: -1.5) {
                        rateLine("arrow.down", reading.netDown)
                        rateLine("arrow.up", reading.netUp)
                    }
                    .frame(minWidth: 36)
                }
            } else if compact {
                Text("\(label) \(value)").font(.system(size: 12 * scale, weight: .semibold, design: design)).monospacedDigit()
            } else {
                VStack(spacing: -1.5) {
                    Text(label).font(.system(size: 8.5 * scale, weight: .semibold, design: labelDesign)).opacity(0.65)
                    Text(value).font(.system(size: 11.5 * scale, weight: .semibold, design: design)).monospacedDigit()
                }
                .frame(minWidth: 36)
            }
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, padding)
        .frame(height: 22)
    }
}

@MainActor
func widgetMenuBarImage(_ kind: WidgetKind, reading: StatsStore.Reading, compact: Bool, padding: CGFloat, look: WidgetLook = WidgetLook()) -> NSImage? {
    let renderer = ImageRenderer(content: WidgetBarView(kind: kind, reading: reading, compact: compact, padding: padding, look: look))
    renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
    guard let image = renderer.nsImage else { return nil }
    image.isTemplate = look.usesTemplate(kind)      // plantilla: la pinta macOS; con color propio, tal cual
    return image
}
