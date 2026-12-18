import AppKit
import Foundation
import IOKit
import ModoKit
import Observation

// MARK: - SMC access (the chip that drives fans and sensors)
//
// Reading is free: any app can. Writing (changing the speed) requires an administrator, so
// the app never writes on its own: it calls its own executable with `--fan-helper` through the macOS
// password dialog, and that helper validates everything before touching anything.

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

    /// Reads a key: returns its bytes exactly as the chip stores them
    func read(_ key: String) -> [UInt8]? {
        var info = SMCKeyData(); info.key = fourCC(key); info.data8 = 9
        guard let described = call(info) else { return nil }
        var request = SMCKeyData(); request.key = fourCC(key); request.keyInfo.dataSize = described.keyInfo.dataSize; request.data8 = 5
        guard let answer = call(request) else { return nil }
        let all = withUnsafeBytes(of: answer.bytes) { Array($0) }
        return Array(all.prefix(Int(described.keyInfo.dataSize)))
    }

    /// Temperature keys by kind: Tp*/Te* are the CPU cores (performance and efficiency) and Tg* the GPU.
    /// The chip's keys are enumerated only once; only the ones that return a decimal number are kept.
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

    /// Writes bytes to a key (only works as an administrator)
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
    /// 0…1 relative to the fan's maximum
    var fraction: Double { maxRPM > 0 ? min(max(rpm / maxRPM, 0), 1) : 0 }
}

enum FanReader {
    /// Name of the mode key: it changes with the chip (F0md on recent Apple Silicon, F0Md on others)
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

// MARK: - Helper that runs as an administrator

enum FanHelper {
    /// Called at launch: if the program was opened with `--fan-helper …`, it does only that and exits.
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.count >= 3, args[1] == "--fan-helper" else { return }
        exit(run(Array(args.dropFirst(2))))
    }

    /// `auto <fan>` | `set <fan> <rpm>`; with `--dry` it only checks, touching nothing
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
            // Always within the range the fan itself declares
            guard words.count >= 3, let rpm = Int(words[2]), Double(rpm) >= fan.minRPM, Double(rpm) <= fan.maxRPM else {
                return fail("velocidad fuera del rango \(Int(fan.minRPM))–\(Int(fan.maxRPM))")
            }
            if dry { print("OK pondría \(rpm) RPM"); return 0 }
            guard smc.write(modeKey, bytes: [1]) else { return fail(L("no se pudo pasar a manual")) }
            guard smc.writeFloat("F\(index)Tg", Double(rpm)) else {
                smc.write(modeKey, bytes: [0])                 // if the target fails, don't leave the fan half-set
                return fail(L("no se pudo fijar la velocidad"))
            }
            print("OK \(rpm) RPM")
            return 0
        default:
            return fail(L("orden desconocida"))
        }
    }
}

// MARK: - Control from the app

/// Changes the fan speed. There are two paths:
///  1. Access enabled (once): a copy of the helper, owned by root, which `sudo` lets run without a password.
///     It is a separate, protected copy, so nobody can change what runs as an administrator.
///  2. Not enabled: asks for the password with the macOS dialog every time.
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

    // MARK: Changing the speed

    private func change(_ arguments: String, done: @escaping @MainActor () -> Void) {
        guard !busy, let exe = Bundle.main.executablePath else { return }
        busy = true; message = nil
        let usePasswordless = Self.isInstalled()
        Task {
            var result: (Int32, String)
            if usePasswordless {
                result = await Self.shell("/usr/bin/sudo", ["-n", Self.installedBinary, "--fan-helper"] + arguments.split(separator: " ").map(String.init))
                // If the access went stale or broke, the password is asked for again instead of failing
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

    // MARK: Enable / disable passwordless access (asks for the password only once)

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
            "/usr/sbin/visudo -cf \(tmp)",                       // if the file isn't valid, it isn't installed (sudo doesn't break)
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
        return clean.isEmpty ? L("No se pudo completar.") : L(clean)   // the helper (another process) speaks Spanish: it is translated here
    }

    /// Runs a command as an administrator with the macOS password dialog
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
    case automatico, curva
}

/// "Curve" profile: the user draws what speed they want at each temperature (five draggable points) and the app
/// follows it, reading the chip's average temperature (the same "Chip (average)" the panel shows).
///  · it rises immediately when the curve asks for more and falls gradually, so the fan doesn't go back and forth;
///  · optionally, below the first point the Mac drives it (fan on automatic) and the curve only acts once it is passed;
///  · fixed safety: if the chip's hottest point reaches `safetyTemp`, the fan goes to maximum, whatever the curve says.
/// Passwordless access is required (otherwise every adjustment would ask for the password).
@MainActor
@Observable
final class FanProfiles {
    static let shared = FanProfiles()
    private(set) var active: FanProfile
    private(set) var curve: FanCurve
    /// "Automatic below the first point": the curve only acts once it passes that temperature
    private(set) var autoBelow: Bool
    private(set) var targetRPM: Int?
    private(set) var notice: String?
    /// true while the curve is in charge; false = on standby (with `autoBelow`, while the chip is below the first point)
    private(set) var engaged = false
    /// true when safety forces the maximum
    private(set) var safety = false
    private var calmSince: Date?
    private var level = 0.0                 // 0…1 within the fan's range; jumps up at once and comes down slowly
    private var smoothed: Double?
    private var lastStep = Date.distantPast
    private let key = "fan.profile"
    private let curveKey = "fan.curve"
    private let versionKey = "fan.curve.version"
    private let belowKey = "fan.curve.autoBelow"

    /// For safety, at this temperature the fan goes to maximum
    static let safetyTemp = 100.0       // measured at the chip's hottest point, not the average
    static let stepSeconds = 4.0            // how often it decides
    static let coolDownStep = 0.05          // how much the level can drop on each decision (from 0 to 1)
    static let releaseMargin = 3.0          // degrees below the first point to release control (avoids going back and forth)

    init() {
        let defaults = UserDefaults.standard
        active = FanProfile(rawValue: defaults.string(forKey: key) ?? "") ?? .automatico     // "freeze" (earlier versions) becomes automatic
        // Up to version 0.5 the curve followed the chip's hottest point; now it follows the average. A curve saved
        // under the old criterion would be too mild, so it is discarded and the factory setting is restored.
        if defaults.integer(forKey: versionKey) < 2 { defaults.removeObject(forKey: curveKey); defaults.set(2, forKey: versionKey) }
        curve = FanCurve(encoded: defaults.array(forKey: curveKey) as? [Double]) ?? .balanced
        autoBelow = defaults.object(forKey: belowKey) as? Bool ?? true
    }

    /// Temperature of the chip's hottest point (only for safety)
    static func hotspot(_ stats: StatsStore) -> Double? {
        stats.sensors.filter { $0.name.contains("tdie") }.map(\.value).max() ?? stats.reading.cpuTemp
    }

    /// Average chip temperature: the one the curve follows and the one you see in the panel and the widget
    static func average(_ stats: StatsStore) -> Double? {
        stats.reading.cpuTemp ?? stats.reading.coreTemp
    }

    // MARK: Editing the curve

    func movePoint(_ index: Int, temp: Double, level: Double) {
        curve.move(index, temp: temp, level: level)
        saveCurve()
    }

    func applyPreset(_ preset: FanCurve) {
        curve = preset
        saveCurve()
    }

    func setAutoBelow(_ value: Bool) {
        autoBelow = value
        UserDefaults.standard.set(value, forKey: belowKey)
        resetState()
        engaged = !value && active == .curva
    }

    private func saveCurve() { UserDefaults.standard.set(curve.encoded, forKey: curveKey) }

    private func resetState() {
        engaged = false; safety = false; targetRPM = nil; calmSince = nil
        level = 0; smoothed = nil; lastStep = .distantPast
    }

    // MARK: Activar / desactivar

    func activate() {
        guard FanController.isInstalled() else {
            notice = L("La curva necesita el acceso sin contraseña: actívalo en Panel de control → Permisos.")
            return
        }
        notice = nil
        active = .curva
        resetState()
        engaged = !autoBelow
        UserDefaults.standard.set(active.rawValue, forKey: key)
    }

    /// Only for development screenshots: shows the curve as active without saving anything or moving the fan
    func previewForSnapshot() {
        active = .curva; engaged = true; targetRPM = nil      // no made-up target: the button shows the real RPM
    }

    /// Any other fan button turns the curve off
    func deactivate() {
        guard active != .automatico else { return }
        active = .automatico
        resetState()
        UserDefaults.standard.set(active.rawValue, forKey: key)
    }

    // MARK: Decision (every second from the app; it decides every `stepSeconds`)

    func tick(stats: StatsStore) {
        guard active == .curva else { return }
        guard FanController.isInstalled() else { notice = L("Se quitó el acceso sin contraseña: la curva se detuvo."); deactivate(); return }
        let controller = FanController.shared
        guard !controller.busy, let fan = stats.fans.first, let raw = Self.average(stats) else { return }
        let hot = Self.hotspot(stats) ?? raw
        let now = Date()
        guard now.timeIntervalSince(lastStep) >= Self.stepSeconds else { return }
        lastStep = now

        // Sensors jump around: it is smoothed (but safety looks at the hottest point, unsmoothed)
        let temp = smoothed.map { $0 * 0.5 + raw * 0.5 } ?? raw
        smoothed = temp

        // On standby until the first point is passed; then the curve is in charge; and it lets go after a while below it
        if autoBelow {
            let start = curve.points[0].temp
            if !engaged {
                guard temp >= start || hot >= Self.safetyTemp else {
                    if fan.manual { controller.setAutomatic(fan: fan.index) { stats.refresh() } }   // on standby = fan on automatic
                    targetRPM = nil; level = 0
                    return
                }
                engaged = true; calmSince = nil
            } else if temp < start - Self.releaseMargin && hot < Self.safetyTemp {
                calmSince = calmSince ?? now
                if now.timeIntervalSince(calmSince ?? now) >= 30 {
                    engaged = false; calmSince = nil; targetRPM = nil; level = 0
                    controller.setAutomatic(fan: fan.index) { stats.refresh() }
                    return
                }
            } else { calmSince = nil }
        }

        safety = hot >= Self.safetyTemp
        let wanted = safety ? 1 : curve.level(at: temp)
        level = wanted >= level ? wanted : max(wanted, level - Self.coolDownStep)    // jumps up, comes down slowly

        let span = fan.maxRPM - fan.minRPM
        let rounded = Int(((fan.minRPM + level * span) / 100).rounded()) * 100
        let target = min(max(rounded, Int(fan.minRPM.rounded(.up))), Int(fan.maxRPM))   // always within the fan's range
        let changed = targetRPM.map { abs($0 - target) >= 200 || (target == Int(fan.maxRPM) && $0 != target) } ?? true
        guard changed || !fan.manual else { return }               // also if the Mac put it back on automatic (e.g. after sleep)
        targetRPM = target
        controller.setSpeed(target, fan: fan.index) { stats.refresh() }
    }

    /// When Modo quits, the fan goes back to automatic, so it isn't left fixed with nobody watching it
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
