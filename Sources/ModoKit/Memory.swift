import Foundation
import Darwin

public struct MemoryUsage: Equatable, Sendable {
    public var usedGB: Double
    public var totalGB: Double
    public init(usedGB: Double = 0, totalGB: Double = 0) { self.usedGB = usedGB; self.totalGB = totalGB }
    public var fraction: Double { totalGB > 0 ? min(usedGB / totalGB, 1) : 0 }
}

/// Memoria usada, calculada como Monitor de Actividad (app + cableada + comprimida).
public func readMemoryUsage() -> MemoryUsage? {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return nil }
    let page = Double(getpagesize())
    let appPages = Double(stats.internal_page_count) - Double(stats.purgeable_count)
    let usedBytes = (appPages + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
    let gb = 1_073_741_824.0
    return MemoryUsage(usedGB: usedBytes / gb, totalGB: Double(ProcessInfo.processInfo.physicalMemory) / gb)
}
