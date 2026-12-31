import Foundation
import Darwin

public struct MemorySnapshot: Sendable {
    public let date: Date
    public let total: Int64
    public let free: Int64
    public let fileBacked: Int64
    public let purgeable: Int64
    public let compressed: Int64
    public var freeFraction: Double { total == 0 ? 0 : min(1, Double(free) / Double(total)) }
}

public struct MemoryPurgeResult: Sendable {
    public let before: MemorySnapshot?
    public let after: MemorySnapshot?
    public let succeeded: Bool
    public let message: String
}

public enum MemoryService {
    public static func snapshot() throws -> MemorySnapshot {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else {
            throw MemoryError(message: "No se pudo leer la memoria del sistema (\(status)).")
        }
        let page = Int64(vm_kernel_page_size)
        // free_count already includes speculative_count. Other counters overlap;
        // adding inactive + speculative + purgeable would overstate reclaimable RAM.
        return MemorySnapshot(date: Date(), total: Int64(ProcessInfo.processInfo.physicalMemory),
                              free: Int64(info.free_count) * page,
                              fileBacked: Int64(info.external_page_count) * page,
                              purgeable: Int64(info.purgeable_count) * page,
                              compressed: Int64(info.compressor_page_count) * page)
    }

    public static func purge() -> MemoryPurgeResult {
        let before = try? snapshot()
        var succeeded = false
        var message: String
        if FileManager.default.isExecutableFile(atPath: "/usr/sbin/purge") {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            // Fixed command only; administrator privileges apply to purge, never to file cleanup.
            process.arguments = ["-e", "do shell script \"/usr/sbin/purge\" with administrator privileges"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                succeeded = process.terminationStatus == 0
                let detail = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                message = succeeded ? "Purge completado." : "No se completo purge. " + detail
            } catch { message = error.localizedDescription }
        } else { message = "El comando purge no esta disponible en este Mac." }
        return MemoryPurgeResult(before: before, after: try? snapshot(), succeeded: succeeded, message: message)
    }
}

private struct MemoryError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
