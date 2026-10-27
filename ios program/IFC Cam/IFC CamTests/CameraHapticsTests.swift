import CoreHaptics
import XCTest
@testable import IFC_Cam

@MainActor
final class CameraHapticsTests: XCTestCase {
    func testAdvancePatternAddsShortContinuousFeedback() throws {
        let pattern = try IFCHaptics.advancePattern()
        XCTAssertEqual(pattern.duration, 0.18, accuracy: 0.0001)
        XCTAssertLessThan(pattern.duration, 0.25)
    }

    func testAdvanceFeedbackPlaysOnDevice() throws {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            throw XCTSkip("需要支持 Core Haptics 的真机")
        }
        let engine = try CHHapticEngine()
        defer { engine.stop(completionHandler: nil) }
        try engine.start()
        let player = try engine.makePlayer(with: IFCHaptics.advancePattern())
        try player.start(atTime: CHHapticTimeImmediate)
    }
}
