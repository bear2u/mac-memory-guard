import Foundation
import Darwin

struct Reading {
    let used: UInt64
    let total: UInt64
    var percent: Double { Double(used) * 100 / Double(total) }
    static let gib = 1_073_741_824.0
    var usedGiB: Double { Double(used) / Self.gib }
    var totalGiB: Double { Double(total) / Self.gib }

    // Exclude file-backed cache. Count physical compressor pages, not their logical size.
    static func estimate(_ stats: vm_statistics64, pageSize: UInt64, total: UInt64) -> Reading? {
        guard total > 0, pageSize > 0, stats.internal_page_count >= stats.purgeable_count else { return nil }
        let pages = UInt64(stats.internal_page_count - stats.purgeable_count)
            + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        guard pages > 0, pages <= total / pageSize else { return nil }
        return Reading(used: pages * pageSize, total: total)
    }
}

final class MemoryMeter {
    private let host = mach_host_self()
    private let total = ProcessInfo.processInfo.physicalMemory
    deinit { mach_port_deallocate(mach_task_self_, host) }

    func read() -> Reading? {
        var stats = vm_statistics64()
        let capacity = MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Reading.estimate(stats, pageSize: UInt64(vm_kernel_page_size), total: total)
    }
}

struct GuardPolicy {
    static let limits = 86...99
    var threshold = 90
    static let recovery = 85.0
    enum Action { case requestQuit, recovered, none }
    var enabled: Bool
    var recovering: Bool

    mutating func sample(_ value: Reading?) -> Action {
        guard let value else { return .none }
        if recovering, value.percent <= Self.recovery {
            recovering = false
            return .recovered
        }
        guard enabled, !recovering, value.percent > Double(threshold) else { return .none }
        recovering = true
        return .requestQuit
    }
}
