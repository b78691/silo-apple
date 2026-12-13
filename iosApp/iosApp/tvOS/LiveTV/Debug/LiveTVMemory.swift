#if os(tvOS)
import Darwin
import Foundation
import os

/// The app's memory as tvOS counts it, for the stats panel: the same
/// figure Xcode's memory gauge shows (`phys_footprint`), and how much more
/// the app may use before tvOS ends it.
enum LiveTVMemory {
    static func footprintBytes() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    /// "412 MB · 1.4 GB free".
    static func label() -> String {
        guard let used = footprintBytes() else { return "–" }
        let style = ByteCountFormatter.CountStyle.memory
        let usedText = ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: style)
        let left = os_proc_available_memory()
        guard left > 0 else { return usedText }
        return usedText + " · " + ByteCountFormatter.string(fromByteCount: Int64(left), countStyle: style) + " free"
    }
}
#endif
