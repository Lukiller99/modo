import AppKit
import Foundation
import IOKit
import Observation

// MARK: - Acceso al SMC (el chip que maneja ventiladores y sensores)
//
// Leer es libre: cualquier app puede. Escribir (cambiar la velocidad) exige administrador, así que
// la app nunca escribe por su cuenta: llama a su propio ejecutable con `--fan-helper` vía el diálogo
// de contraseña de macOS, y ese ayudante valida todo antes de tocar nada.

private struct SMCVersion { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
private struct SMCPLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
private struct SMCKeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0, pad1: UInt8 = 0, pad2: UInt8 = 0, pad3: UInt8 = 0 }
private typealias SMCBytes = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                              UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
private struct SMCKeyData {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimit = SMCPLimit()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

private func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }

final class SMC {
    private var connection: io_connect_t = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }
    deinit { IOServiceClose(connection) }

    private func call(_ input: SMCKeyData) -> SMCKeyData? {
        var input = input
        var output = SMCKeyData()
        var size = MemoryLayout<SMCKeyData>.stride
        let status = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCKeyData>.stride, &output, &size)
        return status == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    /// Lee una clave: devuelve sus bytes tal como los guarda el chip
    func read(_ key: String) -> [UInt8]? {
        var info = SMCKeyData(); info.key = fourCC(key); info.data8 = 9
        guard let described = call(info) else { return nil }
        var request = SMCKeyData(); request.key = fourCC(key); request.keyInfo.dataSize = described.keyInfo.dataSize; request.data8 = 5
        guard let answer = call(request) else { return nil }
        let all = withUnsafeBytes(of: answer.bytes) { Array($0) }
        return Array(all.prefix(Int(described.keyInfo.dataSize)))
    }

    /// Claves de temperatura por tipo: Tp*/Te* son los núcleos de la CPU (rendimiento y eficiencia) y Tg* la GPU.
    /// Se enumeran las claves del chip una sola vez; solo se guardan las que devuelven un número decimal.
    func temperatureKeys() -> (cpu: [String], gpu: [String]) {
        guard let raw = read("#KEY"), raw.count == 4 else { return ([], []) }
        let count = raw.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        var cpu: [String] = [], gpu: [String] = []
        for i in 0..<count {
            var input = SMCKeyData(); input.data8 = 8; input.data32 = i
            guard let out = call(input) else { continue }
            let name = String(bytes: [UInt8(out.key >> 24), UInt8((out.key >> 16) & 0xff), UInt8((out.key >> 8) & 0xff), UInt8(out.key & 0xff)], encoding: .ascii) ?? ""
            guard name.hasPrefix("T"), name.count == 4, readFloat(name) != nil else { continue }
            if name.hasPrefix("Tp") || name.hasPrefix("Te") { cpu.append(name) } else if name.hasPrefix("Tg") { gpu.append(name) }
        }
        return (cpu, gpu)
    }

    func readFloat(_ key: String) -> Double? {
        guard let b = read(key), b.count == 4 else { return nil }
        let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24      // little endian
        return Double(Float(bitPattern: bits))
    }
    func readByte(_ key: String) -> UInt8? { read(key)?.first }

    /// Escribe bytes en una clave (solo funciona como administrador)
    @discardableResult
    func write(_ key: String, bytes: [UInt8]) -> Bool {
        guard bytes.count <= 32, !bytes.isEmpty else { return false }
        var input = SMCKeyData()
        input.key = fourCC(key); input.keyInfo.dataSize = UInt32(bytes.count); input.data8 = 6
        withUnsafeMutableBytes(of: &input.bytes) { raw in for (i, b) in bytes.enumerated() { raw[i] = b } }
        return call(input) != nil
    }
    @discardableResult func writeFloat(_ key: String, _ value: Double) -> Bool {
        let bits = Float(value).bitPattern
        return write(key, bytes: [UInt8(bits & 0xff), UInt8((bits >> 8) & 0xff), UInt8((bits >> 16) & 0xff), UInt8(bits >> 24)])
    }
}

// MARK: - Ventiladores

struct FanInfo: Identifiable, Equatable {
    let index: Int
    var rpm: Double
    var minRPM: Double
    var maxRPM: Double
    var manual: Bool
    var id: Int { index }
    /// 0…1 respecto al máximo del ventilador
    var fraction: Double { maxRPM > 0 ? min(max(rpm / maxRPM, 0), 1) : 0 }
}

enum FanReader {
    /// Nombre de la clave de modo: cambia según el chip (F0md en Apple Silicon reciente, F0Md en otros)
    static func modeKey(_ smc: SMC, _ i: Int) -> String? {
        ["F\(i)md", "F\(i)Md"].first { smc.readByte($0) != nil }
    }

    static func read(_ smc: SMC) -> [FanInfo] {
        let count = Int(smc.readByte("FNum") ?? 0)
        return (0..<count).compactMap { i in
            guard let rpm = smc.readFloat("F\(i)Ac"), let low = smc.readFloat("F\(i)Mn"), let high = smc.readFloat("F\(i)Mx"), high > 0 else { return nil }
            let manual = modeKey(smc, i).flatMap { smc.readByte($0) }.map { $0 != 0 } ?? false
            return FanInfo(index: i, rpm: rpm, minRPM: low, maxRPM: high, manual: manual)
        }
    }
}

// MARK: - Ayudante que corre como administrador

enum FanHelper {
    /// Se llama al arrancar: si el programa se abrió con `--fan-helper …`, hace solo eso y sale.
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.count >= 3, args[1] == "--fan-helper" else { return }
        exit(run(Array(args.dropFirst(2))))
    }

    /// `auto <ventilador>` | `set <ventilador> <rpm>`; con `--dry` solo comprueba, sin tocar nada
    static func run(_ args: [String]) -> Int32 {
        func fail(_ text: String) -> Int32 { print("ERROR \(text)"); return 2 }
        let dry = args.contains("--dry")
        let words = args.filter { $0 != "--dry" }
        guard words.count >= 2 else { return fail("faltan datos: set <ventilador> <rpm> | auto <ventilador>") }
        guard let smc = SMC() else { return fail(L("no se pudo abrir el SMC")) }
        guard let index = Int(words[1]), let fan = FanReader.read(smc).first(where: { $0.index == index }),
              let modeKey = FanReader.modeKey(smc, index) else { return fail(L("ventilador no válido")) }
        if !dry && geteuid() != 0 { return fail(L("hace falta administrador")) }

        switch words[0] {
        case "auto":
            if dry { print("OK volvería a automático"); return 0 }
            guard smc.write(modeKey, bytes: [0]) else { return fail(L("no se pudo volver a automático")) }
            print("OK automático")
            return 0
        case "set":
            // Siempre dentro del rango que el propio ventilador declara
            guard words.count >= 3, let rpm = Int(words[2]), Double(rpm) >= fan.minRPM, Double(rpm) <= fan.maxRPM else {
                return fail("velocidad fuera del rango \(Int(fan.minRPM))–\(Int(fan.maxRPM))")
            }
            if dry { print("OK pondría \(rpm) RPM"); return 0 }
            guard smc.write(modeKey, bytes: [1]) else { return fail(L("no se pudo pasar a manual")) }
            guard smc.writeFloat("F\(index)Tg", Double(rpm)) else {
                smc.write(modeKey, bytes: [0])                 // si falla el objetivo, no dejar el ventilador a medias
                return fail(L("no se pudo fijar la velocidad"))
            }
            print("OK \(rpm) RPM")
            return 0
        default:
            return fail(L("orden desconocida"))
        }
    }
}

// MARK: - Control desde la app

/// Cambia la velocidad del ventilador. Hay dos caminos:
///  1. Acceso activado (una sola vez): una copia del ayudante, propiedad de root, que `sudo` deja ejecutar sin contraseña.
///     Es una copia aparte, protegida, para que nadie pueda cambiar lo que se ejecuta como administrador.
///  2. Sin activar: pide la contraseña con el diálogo de macOS cada vez.
@MainActor
@Observable
final class FanController {
    static let shared = FanController()
    private(set) var busy = false
    private(set) var message: String?
    private(set) var passwordless = FanController.isInstalled()

    private nonisolated static let installedBinary = "/usr/local/libexec/modo-fan"
    private nonisolated static let sudoersFile = "/etc/sudoers.d/modo-fan"

    nonisolated static func isInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: installedBinary) && FileManager.default.fileExists(atPath: sudoersFile)
    }
    func refreshAccess() { passwordless = Self.isInstalled() }

    func setSpeed(_ rpm: Int, fan: Int, done: @escaping @MainActor () -> Void) { change("set \(fan) \(rpm)", done: done) }
    func setAutomatic(fan: Int, done: @escaping @MainActor () -> Void) { change("auto \(fan)", done: done) }

    // MARK: Cambiar la velocidad

    private func change(_ arguments: String, done: @escaping @MainActor () -> Void) {
        guard !busy, let exe = Bundle.main.executablePath else { return }
        busy = true; message = nil
        let usePasswordless = Self.isInstalled()
        Task {
            var result: (Int32, String)
            if usePasswordless {
                result = await Self.shell("/usr/bin/sudo", ["-n", Self.installedBinary, "--fan-helper"] + arguments.split(separator: " ").map(String.init))
                // Si el acceso quedó viejo o roto, se vuelve a pedir la contraseña en vez de fallar
                if result.0 != 0 && !result.1.hasPrefix("ERROR") { result = await Self.asAdmin("\(Self.quote(exe)) --fan-helper \(arguments)") }
            } else {
                result = await Self.asAdmin("\(Self.quote(exe)) --fan-helper \(arguments)")
            }
            busy = false
            message = result.0 == 0 ? nil : Self.friendly(result.1)
            passwordless = Self.isInstalled()
            done()
        }
    }

    // MARK: Activar / desactivar el acceso sin contraseña (pide la contraseña una sola vez)

    func enablePasswordless() {
        guard !busy, let exe = Bundle.main.executablePath else { return }
        let user = NSUserName()
        guard !user.isEmpty, user.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else { message = L("Tu nombre de usuario tiene caracteres raros; no se puede activar."); return }
        busy = true; message = nil
        let bin = Self.installedBinary, tmp = "/tmp/modo-sudoers.$$"
        let script = [
            "set -e",
            "mkdir -p /usr/local/libexec",
            "cp \(Self.quote(exe)) \(bin).new",
            "chown root:wheel \(bin).new", "chmod 755 \(bin).new", "mv -f \(bin).new \(bin)",
            "printf '%s\\n' '\(user) ALL=(root) NOPASSWD: \(bin) --fan-helper *' > \(tmp)",
            "/usr/sbin/visudo -cf \(tmp)",                       // si el archivo no es válido, no se instala (no se rompe sudo)
            "install -m 440 -o root -g wheel \(tmp) \(Self.sudoersFile)",
            "rm -f \(tmp)",
        ].joined(separator: "; ")
        Task {
            let result = await Self.asAdmin(script)
            busy = false
            passwordless = Self.isInstalled()
            message = result.0 == 0 ? nil : Self.friendly(result.1)
        }
    }

    func disablePasswordless() {
        guard !busy else { return }
        busy = true; message = nil
        Task {
            let result = await Self.asAdmin("rm -f \(Self.sudoersFile) \(Self.installedBinary)")
            busy = false
            passwordless = Self.isInstalled()
            message = result.0 == 0 ? nil : Self.friendly(result.1)
        }
    }

    // MARK: Ayudas

    private nonisolated static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private nonisolated static func friendly(_ output: String) -> String {
        if output.contains("-128") || output.localizedCaseInsensitiveContains("cancel") { return L("Cancelado: no se cambió nada.") }
        let clean = output.replacingOccurrences(of: "ERROR ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? L("No se pudo completar.") : L(clean)   // el ayudante (otro proceso) habla en español: se traduce aquí
    }

    /// Ejecuta una orden como administrador con el diálogo de contraseña de macOS
    private nonisolated static func asAdmin(_ shell: String) async -> (Int32, String) {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return await Self.shell("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"])
    }

    private nonisolated static func shell(_ path: String, _ args: [String]) async -> (Int32, String) {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = pipe
            do { try p.run() } catch { return (1, L("No se pudo ejecutar.")) }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }
}

// MARK: - Perfiles

enum FanProfile: String {
    case automatico, freeze
}

/// Perfil «Freeze» (inteligente): la app lee la temperatura del chip y regula el ventilador para mantenerla cerca de un
/// objetivo bajo, aunque haga más ruido. No sigue una tabla fija, reacciona:
///  · sube rápido cuanto más se pasa del objetivo y, además, si la temperatura está subiendo (se adelanta);
///  · con carga alta de CPU o GPU sube el mínimo antes de que el chip se caliente;
///  · baja despacio, solo cuando lleva un rato claramente por debajo del objetivo;
///  · nunca baja de un mínimo por encima del modo automático.
/// Hace falta el acceso sin contraseña (si no, cada ajuste pediría la contraseña).
@MainActor
@Observable
final class FanProfiles {
    static let shared = FanProfiles()
    private(set) var active: FanProfile
    private(set) var targetRPM: Int?
    private(set) var targetTemp: Double
    private(set) var notice: String?
    /// true cuando subir más el ventilador ya no baja la temperatura y el perfil se queda donde está
    private(set) var holding = false
    /// «Solo con carga alta»: Freeze espera con el ventilador en automático y solo actúa al pasar de `triggerTemp`
    private(set) var loadOnly: Bool
    /// En modo «solo con carga alta»: true mientras está actuando
    private(set) var engaged = false
    private var calmSince: Date?
    private var level = 0.4                 // 0…1 dentro del rango del ventilador
    private var smoothed: Double?
    private var lastTemp: Double?
    private var lastStep = Date.distantPast
    private var history: [(level: Double, temp: Double)] = []
    private var ceiling: Double?
    private var ceilingUntil = Date.distantPast
    private let key = "fan.profile"
    private let tempKey = "fan.target"
    private let loadKey = "fan.loadOnly"

    /// A partir de qué temperatura actúa el modo «solo con carga alta»
    static let triggerTemp = 60.0
    /// Con carga alta intenta dejarlo un poco por debajo del umbral, y suelta el control al bajar de aquí (con margen para no ir y venir)
    static let engagedTarget = 55.0
    static let releaseTemp = 52.0

    static let stepSeconds = 4.0            // cada cuánto decide
    static let floorLevel = 0.30            // mínimo del perfil: ~30 % del rango (≈2 200 RPM en un ventilador de 1 000–4 900)

    init() {
        active = FanProfile(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .automatico
        let saved = UserDefaults.standard.double(forKey: tempKey)
        targetTemp = saved == 0 ? 38 : min(max(saved, 35), 60)
        loadOnly = UserDefaults.standard.object(forKey: loadKey) as? Bool ?? true
    }

    /// Temperatura del punto más caliente del chip
    static func hotspot(_ stats: StatsStore) -> Double? {
        stats.sensors.filter { $0.name.contains("tdie") }.map(\.value).max() ?? stats.reading.cpuTemp
    }

    func setTarget(_ value: Double) {
        targetTemp = min(max(value.rounded(), 35), 60)
        UserDefaults.standard.set(targetTemp, forKey: tempKey)
    }

    func setLoadOnly(_ value: Bool) {
        loadOnly = value
        UserDefaults.standard.set(value, forKey: loadKey)
        engaged = false; calmSince = nil; history = []; ceiling = nil; holding = false; targetRPM = nil
        smoothed = nil; lastTemp = nil; lastStep = .distantPast
    }

    func activateFreeze() {
        guard FanController.isInstalled() else {
            notice = L("Freeze necesita el acceso sin contraseña: actívalo en Panel de control → Permisos.")
            return
        }
        notice = nil
        active = .freeze
        targetRPM = nil; smoothed = nil; lastTemp = nil
        history = []; ceiling = nil; holding = false; engaged = false; calmSince = nil
        level = 0.4
        lastStep = .distantPast
        UserDefaults.standard.set(active.rawValue, forKey: key)
    }

    /// Cualquier otro botón del ventilador apaga Freeze
    func deactivate() {
        guard active != .automatico else { return }
        active = .automatico
        targetRPM = nil; holding = false; engaged = false; calmSince = nil
        UserDefaults.standard.set(active.rawValue, forKey: key)
    }

    /// Se llama cada segundo desde la app; decide cada `stepSeconds`
    func tick(stats: StatsStore) {
        guard active == .freeze else { return }
        guard FanController.isInstalled() else { notice = L("Se quitó el acceso sin contraseña: Freeze se detuvo."); deactivate(); return }
        let controller = FanController.shared
        guard !controller.busy, let fan = stats.fans.first, let raw = Self.hotspot(stats) else { return }
        let now = Date()
        guard now.timeIntervalSince(lastStep) >= Self.stepSeconds else { return }
        lastStep = now

        // «Solo con carga alta»: en espera hasta pasar del umbral; luego actúa; y suelta cuando lleva un rato fresco
        if loadOnly {
            if !engaged {
                guard raw >= Self.triggerTemp else {
                    if fan.manual { controller.setAutomatic(fan: fan.index) { stats.refresh() } }   // en espera = ventilador en automático
                    targetRPM = nil
                    return
                }
                engaged = true; calmSince = nil
                level = 0.6; history = []; ceiling = nil; smoothed = nil; lastTemp = nil
            } else if raw <= Self.releaseTemp {
                calmSince = calmSince ?? now
                if now.timeIntervalSince(calmSince ?? now) >= 30 {
                    engaged = false; calmSince = nil; targetRPM = nil; holding = false
                    controller.setAutomatic(fan: fan.index) { stats.refresh() }
                    return
                }
            } else { calmSince = nil }
        }

        // Temperatura suavizada (los sensores saltan) y su tendencia desde la decisión anterior
        let temp = smoothed.map { $0 * 0.4 + raw * 0.6 } ?? raw
        smoothed = temp
        let trend = lastTemp.map { temp - $0 } ?? 0
        lastTemp = temp

        let load = max(stats.reading.cpu ?? 0, stats.reading.gpu ?? 0)
        let floor = Self.floorLevel + 0.35 * load                 // con carga, el mínimo sube antes de calentarse
        let error = temp - (loadOnly ? Self.engagedTarget : targetTemp)
        if error > 0 {
            level += min(0.30, 0.06 * error + 0.12 * max(trend, 0))   // más pasado del objetivo y más rápido sube → más ventilador
        } else if trend > 0.8 {
            level += 0.05                                              // aún bajo el objetivo, pero se calienta rápido: adelantarse
        } else if error < -1.5 && trend <= 0.2 {
            level -= 0.03                                              // claramente fresco y estable: bajar despacio
        }
        level = min(max(level, floor), 1)

        // Rendimientos decrecientes: si en ~20 s el ventilador subió bastante y la temperatura casi no bajó, más ruido no ayuda.
        // Se queda en ese nivel (y reintenta a los 3 minutos, o antes si hay carga o la temperatura se dispara).
        history.append((level, temp))
        if history.count > 6 { history.removeFirst() }
        if ceiling == nil, history.count == 6, error > 0, load < 0.5, let old = history.first,
           level - old.level >= 0.15, old.temp - temp < 0.5 {
            ceiling = level; ceilingUntil = now.addingTimeInterval(180)
        }
        if let cap = ceiling {
            if now > ceilingUntil || load >= 0.5 || error > 8 { ceiling = nil; history = [] }
            else { level = min(level, cap) }
        }
        holding = ceiling != nil

        let span = fan.maxRPM - fan.minRPM
        let target = Int(((fan.minRPM + level * span) / 100).rounded()) * 100
        let changed = targetRPM.map { abs($0 - target) >= 200 || (target == Int(fan.maxRPM) && $0 != target) } ?? true
        guard changed || !fan.manual else { return }               // también si el Mac lo devolvió a automático (p. ej. tras suspender)
        targetRPM = target
        controller.setSpeed(target, fan: fan.index) { stats.refresh() }
    }

    /// Al salir de Modo el ventilador vuelve a automático, para no dejarlo fijo sin nadie que lo vigile
    static func restoreAutomaticOnQuit(fans: [FanInfo]) {
        guard FanController.isInstalled() else { return }
        for fan in fans where fan.manual {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            p.arguments = ["-n", "/usr/local/libexec/modo-fan", "--fan-helper", "auto", "\(fan.index)"]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}
