import Foundation
import UIKit
import Darwin
import os

/// Last pre-crash memory, responsiveness and lifecycle sample, restored from d60ef95779^.
/// These observations are not a diagnosis of jetsam or watchdog termination.
public final class PatchgramCrashVitals {
    private static let sampleInterval: TimeInterval = 2.0
    private static let heartbeatInterval: TimeInterval = 1.0

    private static var fileURL: URL?
    private static let writerLock = NSLock()

    private static let lock = NSLock()
    private static var lastMainThreadTick: TimeInterval = 0.0
    private static var applicationState: UIApplication.State = .active
    private static var memoryWarningCount: Int = 0
    private static var lastMemoryWarning: TimeInterval = 0.0

    private static var fileDescriptor: Int32 = -1
    private static var timer: DispatchSourceTimer?
    private static var heartbeatTimer: Timer?
    private static var isRunning = false
    /// Guarded by `lock`, because a `DispatchSourceTimer` traps on a resume it was not suspended for.
    private static var isTimerSuspended = false

    public static func start(fileURL: URL) {
        guard !self.isRunning else {
            return
        }
        let descriptor = fileURL.path.withCString { path in
            return open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        }
        guard descriptor >= 0 else {
            return
        }
        self.fileURL = fileURL
        self.fileDescriptor = descriptor
        self.isRunning = true

        self.lock.lock()
        self.lastMainThreadTick = CACurrentMediaTime()
        self.lock.unlock()

        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            self.lock.lock()
            self.memoryWarningCount += 1
            self.lastMemoryWarning = CACurrentMediaTime()
            self.lock.unlock()
        }

        // The heartbeat is the whole point of running a timer on the main queue: a main thread busy
        // enough for the watchdog to kill the app is a main thread that cannot service this, so the
        // age of the last tick is exactly the length of the stall.
        let heartbeatTimer = Timer(timeInterval: self.heartbeatInterval, repeats: true) { _ in
            let state = UIApplication.shared.applicationState
            self.lock.lock()
            self.lastMainThreadTick = CACurrentMediaTime()
            self.applicationState = state
            self.lock.unlock()
        }
        RunLoop.main.add(heartbeatTimer, forMode: .common)
        self.heartbeatTimer = heartbeatTimer

        // The writer runs off the main queue for the same reason: it has to keep sampling while the
        // main thread is stuck, or the stall it is meant to record would stop the recording too.
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + self.sampleInterval, repeating: self.sampleInterval)
        timer.setEventHandler {
            self.writeSample()
        }
        timer.resume()
        self.timer = timer
        self.writeSample()

        // The sampler stops at the door to the background rather than being suspended mid-write with
        // the rest of the app. It takes one last sample first — a jetsam kill lands on a backgrounded
        // app, and that sample is the whole account of what it looked like going in.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            self.lock.lock()
            self.applicationState = .background
            self.lock.unlock()
            self.writeSample()
            self.setTimerSuspended(true)
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            self.setTimerSuspended(false)
        }
    }

    private static func setTimerSuspended(_ isSuspended: Bool) {
        self.lock.lock()
        let shouldChange = self.isTimerSuspended != isSuspended
        if shouldChange {
            self.isTimerSuspended = isSuspended
        }
        self.lock.unlock()

        guard shouldChange, let timer = self.timer else {
            return
        }
        if isSuspended {
            timer.suspend()
        } else {
            timer.resume()
        }
    }

    private static func writeSample() {
        self.writerLock.lock()
        defer { self.writerLock.unlock() }
        let descriptor = self.fileDescriptor
        guard descriptor >= 0 else {
            return
        }

        self.lock.lock()
        let tick = self.lastMainThreadTick
        let state = self.applicationState
        let warnings = self.memoryWarningCount
        let lastWarning = self.lastMemoryWarning
        self.lock.unlock()

        let now = CACurrentMediaTime()
        let stateName: String
        switch state {
        case .active: stateName = "foreground"
        case .inactive: stateName = "foreground (inactive)"
        case .background: stateName = "background"
        @unknown default: stateName = "unknown"
        }

        var text = "sampled \(Date().timeIntervalSince1970)\n"
        text += "state \(stateName)\n"
        text += "uptime \(String(format: "%.0f", now)) s\n"
        text += "main thread idle \(String(format: "%.1f", max(0.0, now - tick))) s\n"
        if let footprint = self.footprintBytes() {
            text += "memory footprint bytes \(footprint)\n"
        }
        let available = os_proc_available_memory()
        if available > 0 {
            text += "memory available bytes \(available)\n"
        }
        text += "thermal state \(ProcessInfo.processInfo.thermalState.rawValue)\n"
        text += "physical memory bytes \(ProcessInfo.processInfo.physicalMemory)\n"
        text += "memory warnings \(warnings)\n"
        if warnings > 0 && lastWarning > 0.0 {
            text += "last memory warning \(String(format: "%.1f", max(0.0, now - lastWarning))) s before this sample\n"
        }

        text.withCString { pointer in
            let length = strlen(pointer)
            _ = pwrite(descriptor, pointer, length, 0)
            _ = ftruncate(descriptor, off_t(length))
        }
        // Deliberately not fsync'd. The buffer cache the write lands in belongs to the kernel, not to
        // this process, so every death this file exists to explain — jetsam, the watchdog, a signal —
        // leaves the bytes intact without it. What fsync did add was a thread sitting in the middle
        // of a disk flush at the moment the app was suspended, and the app was killed for exactly
        // that (RUNNINGBOARD 0xdead10cc, "still holding the file when your time was up").
    }

    /// What the process itself is charged with, which is the number jetsam compares against the
    /// device's limit — not the resident size, which counts shared pages it is not billed for.
    private static func footprintBytes() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            return pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                return task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return nil
        }
        return info.phys_footprint
    }
}
