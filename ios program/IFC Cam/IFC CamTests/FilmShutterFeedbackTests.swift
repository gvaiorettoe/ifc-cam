import Testing
@testable import IFC_Cam

@Suite("胶片快门即时反馈")
@MainActor
struct FilmShutterFeedbackTests {
    @Test("接受快门后先给反馈，再开始异步采集与保存")
    func feedbackPrecedesCapture() async {
        var events: [String] = []

        await FilmShutterSequence.perform(
            feedback: { events.append("feedback") },
            capture: {
                events.append("capture")
                await Task.yield()
                events.append("saved")
            }
        )

        #expect(events == ["feedback", "capture", "saved"])
    }
}
