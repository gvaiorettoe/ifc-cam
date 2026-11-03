import CoreHaptics
import UIKit

@MainActor
enum IFCHaptics {
    private static var engine: CHHapticEngine?
    private static let advanceLead: TimeInterval = 0.06
    private static let advanceDuration: TimeInterval = 0.12

    static func selection(enabled: Bool) {
        guard enabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func light(enabled: Bool) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private static let windSoft = UIImpactFeedbackGenerator(style: .soft)
    private static let windStop = UIImpactFeedbackGenerator(style: .rigid)

    static func windStart(enabled: Bool) {
        guard enabled else { return }
        windSoft.impactOccurred(intensity: 0.45)
        windStop.prepare()
    }

    static func windEnd(enabled: Bool) {
        guard enabled else { return }
        windStop.impactOccurred(intensity: 0.65)
        windSoft.prepare()
    }

    /// 瞬态点击与短持续震感；事件模型参考 Apple/Core Haptics 示例：
    /// https://github.com/dpearson2699/swift-ios-skills/blob/main/skills/swiftui-patterns/references/design-polish.md
    static func advancePattern() throws -> CHHapticPattern {
        let click = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.85),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65),
            ],
            relativeTime: 0
        )
        let roll = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35),
            ],
            relativeTime: advanceLead,
            duration: advanceDuration
        )
        return try CHHapticPattern(events: [click, roll], parameters: [])
    }

    static func advance(enabled: Bool) {
        guard enabled else { return }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            return
        }
        do {
            if engine == nil { engine = try CHHapticEngine() }
            try engine?.start()
            try engine?.makePlayer(with: advancePattern()).start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
            #if DEBUG
            print("[IFCHaptics] advance failed: \(error)")
            #endif
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        }
    }
}
