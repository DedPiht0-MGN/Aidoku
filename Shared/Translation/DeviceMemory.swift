//
//  DeviceMemory.swift
//  Aidoku
//
//  Helpers for checking how much memory the app can still use.
//

import Foundation

enum DeviceMemory {
    /// Memory (in bytes) the app can allocate before risking a jetsam kill.
    static func availableBytes() -> Int {
        #if os(iOS)
        let available = Int(os_proc_available_memory())
        if available > 0 {
            return available
        }
        #endif
        // conservative fallback: quarter of physical memory
        return Int(ProcessInfo.processInfo.physicalMemory / 4)
    }
}
