import Foundation

/// Scene changes can arrive while a full-resolution Metal command is running.
/// A lock keeps the handoff visible to the renderer without involving MainActor.
final class DevelopWorkloadPolicy: @unchecked Sendable {
    static let shared = DevelopWorkloadPolicy()

    private let lock = NSLock()
    private var foreground = true

    var isForeground: Bool {
        lock.lock()
        defer { lock.unlock() }
        return foreground
    }

    func setForeground(_ value: Bool) {
        lock.lock()
        foreground = value
        lock.unlock()
    }

    /// Background CPU frames make room for other apps and for thermal recovery.
    /// Apple recommends reducing discretionary work as thermal pressure rises:
    /// https://developer.apple.com/videos/play/wwdc2019/422/
    func intervalAfterFrame() -> Duration? {
        guard !isForeground else { return nil }
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .milliseconds(300)
        case .fair: return .milliseconds(750)
        case .serious, .critical: return .seconds(2)
        @unknown default: return .milliseconds(750)
        }
    }
}

/// A foreground Metal render crossed the scene boundary. Retry this frame on CPU.
struct DevelopGPUDeferredToCPU: Error {}
