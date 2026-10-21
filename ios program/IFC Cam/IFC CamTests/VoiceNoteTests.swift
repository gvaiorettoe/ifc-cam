//
//  VoiceNoteTests.swift
//  IFC CamTests
//
//  语音随手记（决策 #29 / #31）：
//  ① 状态机纯函数——开始/部分/完成主路径；打断与失败保留部分文字；拒绝授权
//     （含录音中被撤销权限，.denied(kept:) 保留已识别文字，2026-10-22 修复）
//  ② 中枢全流程——假识别器逐次回报部分文字，stop 落 done
//  ③ 权限拒绝——不落 recording，转 .denied(kept: "") 供键盘输入
//  ④ 启动失败——保留启动前已有的部分文字（failed.kept）
//  ⑤ 打断——录音中 interrupt 保留部分文字
//  ⑥ 旁注入库——writeNote 写文字置 written、空串回 blank；appendArchiveNote 追加不改原注
//  ⑦ 录音中被撤销权限——onTerminated(.denied) 落 .denied(kept: 部分文字) 并停识别器
//  ⑧ 录音中识别失败终止——onTerminated(.failed) 落 .failed(kept: 部分文字)
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("语音随手记：识别与旁注")
struct VoiceNoteTests {

    // MARK: - 假识别器

    @MainActor
    private final class FakeTranscriber: SpeechTranscribing {
        var permissionGranted = true
        var startError: Error?
        var partials: [String] = []
        var finalText = ""
        private(set) var started = false
        private(set) var cancelled = false
        private var terminatedHandler: (@MainActor (VoiceNoteTermination) -> Void)?

        func requestPermission() async -> Bool { permissionGranted }

        func start(
            onPartial: @escaping @MainActor (String) -> Void,
            onTerminated: @escaping @MainActor (VoiceNoteTermination) -> Void
        ) throws {
            if let startError { throw startError }
            started = true
            terminatedHandler = onTerminated
            for text in partials { onPartial(text) }
        }

        /// 模拟意外终止（权限撤销 / 识别失败）。
        func simulateTermination(_ termination: VoiceNoteTermination) {
            terminatedHandler?(termination)
        }

        func finish() async -> String { finalText }

        func cancel() { cancelled = true }
    }

    private struct FakeStartError: Error {}

    // MARK: - ① 状态机纯函数

    @Test("状态机：主路径与异常路径")
    func stateMachine() {
        var s = VoiceNoteStateMachine.reduce(.idle, .started)
        #expect(s == .recording(partial: ""))
        s = VoiceNoteStateMachine.reduce(s, .partial("今天天气"))
        #expect(s == .recording(partial: "今天天气"))
        s = VoiceNoteStateMachine.reduce(s, .finished("今天天气很好"))
        #expect(s == .done(text: "今天天气很好"))

        // 打断保留部分文字
        var r = VoiceNoteStateMachine.reduce(.idle, .started)
        r = VoiceNoteStateMachine.reduce(r, .partial("半句"))
        r = VoiceNoteStateMachine.reduce(r, .interrupted)
        #expect(r == .interrupted(kept: "半句"))

        // 失败保留部分文字；idle 失败为空串
        r = VoiceNoteStateMachine.reduce(.recording(partial: "残句"), .failed)
        #expect(r == .failed(kept: "残句"))
        r = VoiceNoteStateMachine.reduce(.idle, .failed)
        #expect(r == .failed(kept: ""))

        // 拒绝授权：录音中被撤销保留部分文字；未开始录音则空串（2026-10-22 修复）
        r = VoiceNoteStateMachine.reduce(.recording(partial: "字"), .permissionDenied)
        #expect(r == .denied(kept: "字"))
        r = VoiceNoteStateMachine.reduce(.idle, .permissionDenied)
        #expect(r == .denied(kept: ""))
    }

    // MARK: - ② 中枢全流程

    @MainActor
    @Test("中枢：部分文字逐次更新，stop 落 done")
    func centerFlow() async {
        let fake = FakeTranscriber()
        fake.partials = ["今天", "今天天气"]
        fake.finalText = "今天天气很好"
        let center = VoiceNoteCenter(transcriber: fake)

        await center.start()
        #expect(center.state == .recording(partial: "今天天气"))
        #expect(center.isRecording)

        await center.stop()
        #expect(center.state == .done(text: "今天天气很好"))
        #expect(!center.isRecording)
    }

    @MainActor
    @Test("中枢：权限拒绝落 denied，不进录音")
    func permissionDenied() async {
        let fake = FakeTranscriber()
        fake.permissionGranted = false
        let center = VoiceNoteCenter(transcriber: fake)

        await center.start()
        #expect(center.state == .denied(kept: ""))
        #expect(!fake.started)
        #expect(!center.isRecording)
    }

    @MainActor
    @Test("中枢：启动失败落 failed（保留已有文字语义）")
    func startFailure() async {
        let fake = FakeTranscriber()
        fake.startError = FakeStartError()
        let center = VoiceNoteCenter(transcriber: fake)

        await center.start()
        #expect(center.state == .failed(kept: ""))
    }

    @MainActor
    @Test("中枢：录音中打断保留部分文字")
    func interruption() async {
        let fake = FakeTranscriber()
        fake.partials = ["被打断的"]
        let center = VoiceNoteCenter(transcriber: fake)

        await center.start()
        #expect(center.isRecording)
        center.interrupt()
        #expect(center.state == .interrupted(kept: "被打断的"))
        #expect(fake.cancelled)
    }

    // MARK: - ⑦ 录音中被撤销权限

    @MainActor
    @Test("中枢：录音中被撤销权限，保留部分文字并停识别器")
    func midRecordingRevocation() async {
        let fake = FakeTranscriber()
        fake.partials = ["已识别的半句"]
        let center = VoiceNoteCenter(transcriber: fake)

        await center.start()
        #expect(center.state == .recording(partial: "已识别的半句"))

        fake.simulateTermination(.denied)
        #expect(center.state == .denied(kept: "已识别的半句"))
        #expect(fake.cancelled)
        #expect(!center.isRecording)
        #expect(center.state.keptText == "已识别的半句")
    }

    // MARK: - ⑧ 录音中识别失败终止

    @MainActor
    @Test("中枢：录音中识别服务失败，保留部分文字")
    func midRecordingFailure() async {
        let fake = FakeTranscriber()
        fake.partials = ["前半句"]
        let center = VoiceNoteCenter(transcriber: fake)

        await center.start()
        fake.simulateTermination(.failed)
        #expect(center.state == .failed(kept: "前半句"))
        #expect(fake.cancelled)
    }

    // MARK: - ⑥ 旁注入库

    @Test("旁注：writeNote 置 written、空串回 blank；archiveNote 追加不改原注")
    func notePersistence() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-voice-note", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let rollID = try rollStore.insertRoll(
            Roll(name: "旁注卷", filmID: "nuanyang400", capacity: 3, shotCount: 2))
        let frameID = try rollStore.insertFrame(Frame(rollID: rollID, seq: 1, photoID: nil))

        // 写入文字
        try rollStore.writeNote(frameID: frameID, text: "海边日落")
        var frame = try rollStore.frames(rollID: rollID).first { $0.seq == 1 }
        #expect(frame?.note == "海边日落")
        #expect(frame?.noteStatus == "written")

        // 清空回 blank
        try rollStore.writeNote(frameID: frameID, text: "")
        frame = try rollStore.frames(rollID: rollID).first { $0.seq == 1 }
        #expect(frame?.noteStatus == "blank")

        // 档案备注：追加两次，原随手记文字不动
        try rollStore.writeNote(frameID: frameID, text: "原注")
        try rollStore.appendArchiveNote(frameID: frameID, text: "封卷后补一")
        try rollStore.appendArchiveNote(frameID: frameID, text: "封卷后补二")
        frame = try rollStore.frames(rollID: rollID).first { $0.seq == 1 }
        #expect(frame?.note == "原注")
        #expect(frame?.archiveNote == "封卷后补一\n封卷后补二")
    }
}
