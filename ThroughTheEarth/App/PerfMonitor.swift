import Darwin
import QuartzCore
import UIKit

/// Once-a-second performance log, switched on with the launch argument `-perfLog 1`.
/// Prints frame rate, time spent drawing each layer, CPU, memory and thermal state to stdout,
/// where `devicectl device process launch --console` can read it. Costs nothing when off.
final class PerfMonitor {
    static let shared = PerfMonitor()
    enum Layer: Int { case globe, overlay }

    let enabled = UserDefaults.standard.bool(forKey: "perfLog")
    var labels = 0
    var cities = 0
    /// Frames actually redrawn this second (the rest were skipped because nothing changed).
    var redraws = 0

    private let start = CACurrentMediaTime()
    private var windowStart = CACurrentMediaTime()
    private var frames = 0
    private var slowFrames = 0
    private var lastTimestamp: CFTimeInterval = 0
    private var sum = [0.0, 0.0]
    private var peak = [0.0, 0.0]
    private var count = [0, 0]

    private init() {
        if enabled { setvbuf(stdout, nil, _IONBF, 0) }
    }

    func mark(_ what: String) {
        guard enabled else { return }
        print(String(format: "PERF mark %@ at %.2fs", what, CACurrentMediaTime() - start))
    }

    @inline(__always)
    func add(_ layer: Layer, _ seconds: CFTimeInterval) {
        guard enabled else { return }
        sum[layer.rawValue] += seconds
        peak[layer.rawValue] = max(peak[layer.rawValue], seconds)
        count[layer.rawValue] += 1
    }

    func frame(_ link: CADisplayLink) {
        guard enabled else { return }
        let interval = link.targetTimestamp - link.timestamp
        if lastTimestamp > 0, link.timestamp - lastTimestamp > interval * 1.5 { slowFrames += 1 }
        lastTimestamp = link.timestamp
        frames += 1
        let now = CACurrentMediaTime()
        guard now - windowStart >= 1 else { return }
        let fps = Double(frames) / (now - windowStart)
        func ms(_ l: Layer) -> String {
            let i = l.rawValue
            return String(format: "%.1f/%.1f", count[i] > 0 ? sum[i] / Double(count[i]) * 1000 : 0, peak[i] * 1000)
        }
        print(String(format: "PERF fps=%.0f drawn=%d late=%d globe_ms(avg/max)=%@ overlay_ms(avg/max)=%@ cpu=%.0f%% mem=%.0fMB thermal=%d cities=%d labels=%d",
                     fps, redraws, slowFrames, ms(.globe), ms(.overlay), PerfMonitor.cpuPercent(), PerfMonitor.memoryMB(),
                     ProcessInfo.processInfo.thermalState.rawValue, cities, labels))
        windowStart = now
        frames = 0; slowFrames = 0; redraws = 0
        sum = [0, 0]; peak = [0, 0]; count = [0, 0]
    }

    /// CPU across all threads, as a percentage of one core.
    static func cpuPercent() -> Double {
        var threads: thread_act_array_t?
        var n = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &threads, &n) == KERN_SUCCESS, let threads else { return 0 }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threads), vm_size_t(Int(n) * MemoryLayout<thread_t>.stride)) }
        var total = 0.0
        for i in 0..<Int(n) {
            var info = thread_basic_info()
            var c = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &c) }
            }
            if ok == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 { total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100 }
        }
        return total
    }

    /// Physical footprint: the number iOS uses when deciding to kill an app for memory.
    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var c = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &c) }
        }
        return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
