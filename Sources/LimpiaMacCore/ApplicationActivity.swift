import AppKit
import Darwin
import Foundation

public struct ApplicationActivity: Sendable {
    public let bundleIdentifiers: Set<String>
    public let processNames: Set<String>
    public let processListAvailable: Bool

    public init(bundleIdentifiers: Set<String> = [], processNames: Set<String> = [],
                processListAvailable: Bool = true) {
        self.bundleIdentifiers = Set(bundleIdentifiers.map { $0.lowercased() })
        self.processNames = Set(processNames.map { $0.lowercased() })
        self.processListAvailable = processListAvailable
    }

    public func blocker(for category: CleanupCategory) -> String? {
        let apps = category.applicationBundleIdentifiers.filter { bundle in
            bundleIdentifiers.contains { $0 == bundle.lowercased() || $0.hasPrefix(bundle.lowercased() + ".") }
        }
        let processes = processNames.filter { name in
            category.processNames.contains { name == $0 || name.hasPrefix($0 + " helper") }
        }.sorted()
        if !apps.isEmpty || !processes.isEmpty {
            return "Cierra " + category.title + (processes.isEmpty ? "." : " (" + processes.joined(separator: ", ") + ").")
        }
        if !processListAvailable && !category.processNames.isEmpty {
            return "No se pudo comprobar si hay procesos activos de " + category.title + "."
        }
        return nil
    }

    public static func current() -> ApplicationActivity {
        let apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return ApplicationActivity(bundleIdentifiers: apps, processListAvailable: false) }
        var pids = [pid_t](repeating: 0, count: Int(count) + 256)
        let capacity = pids.count * MemoryLayout<pid_t>.stride
        let actual = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32(capacity)) }
        guard actual > 0, actual < pids.count else {
            return ApplicationActivity(bundleIdentifiers: apps, processListAvailable: false)
        }
        var names = Set<String>()
        var complete = true
        for pid in pids.prefix(Int(actual)) where pid > 0 {
            var buffer = [CChar](repeating: 0, count: 4096)
            let length = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            if length > 0 {
                names.insert(URL(fileURLWithPath: String(cString: buffer)).lastPathComponent)
            } else {
                let nameLength = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
                if nameLength > 0 { names.insert(String(cString: buffer)) }
                else {
                    var info = proc_bsdinfo()
                    let size = MemoryLayout<proc_bsdinfo>.size
                    let read = withUnsafeMutablePointer(to: &info) { proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, $0, Int32(size)) }
                    // Other users and processes that exited are irrelevant to our per-user caches.
                    if read == size && info.pbi_uid == getuid() { complete = false }
                }
            }
        }
        return ApplicationActivity(bundleIdentifiers: apps, processNames: names, processListAvailable: complete)
    }
}
