//
//  VoiceNoteCenter.swift
//  IFC Cam
//
//  语音随手记（决策 #29 / #31）：
//  - 系统语音识别（SFSpeechRecognizer），只保存识别后的文字，不保留原始语音——
//    录音只存在于 AVAudioEngine 内存缓冲，识别结束即释放，永不落盘；
//  - 权限使用时才申请（麦克风 + 语音识别，逐项说明）；
//  - 被电话打断 / 识别失败 / 拒绝授权：保留已识别出的部分文字，交给键盘继续编辑；
//  - 拒绝态保留（2026-10-22 接真阻塞项修复）：录音中被撤销麦克风/语音识别授权时，
//    .denied(kept:) 携带已识别文字；识别器经 onTerminated 上报中断原因（denied/failed）；
//  - 决策 #29：半格 A/B 共用一条旁注、存于 A 帧；封卷后追加写入「档案备注」，
//    不改原成片文字。
//
//  状态机为纯函数可单测；识别经 SpeechTranscribing 抽象，测试用假识别器，
//  不触达麦克风与系统识别服务。
//

import AVFAudio
import Foundation
import Speech

// MARK: - 状态机（纯逻辑）

/// 语音随手记状态。interrupted/failed/denied 都携带已识别出的部分文字（决策：保留已有文字）。
enum VoiceNoteState: Equatable, Sendable {
    case idle
    case recording(partial: String)
    case done(text: String)
    /// 拒绝/撤销授权；kept 为拒绝发生前已识别出的部分文字（无则空串）。
    case denied(kept: String)
    case interrupted(kept: String)
    case failed(kept: String)

    /// 各状态下已识别/已完成的文字（idle 为空串）；UI 合并草稿用。
    var keptText: String {
        switch self {
        case .idle:
            return ""
        case .recording(let partial):
            return partial
        case .done(let text):
            return text
        case .denied(let kept), .interrupted(let kept), .failed(let kept):
            return kept
        }
    }
}

enum VoiceNoteEvent: Sendable {
    case started
    case partial(String)
    case finished(String)
    case permissionDenied
    case interrupted
    case failed
}

enum VoiceNoteStateMachine {
    /// 纯状态迁移；任何事件到达前先入 recording 前的部分文字都不会丢。
    static func reduce(_ state: VoiceNoteState, _ event: VoiceNoteEvent) -> VoiceNoteState {
        switch (state, event) {
        // 拒绝授权：录音中被撤销也要留住已识别文字（2026-10-22 修复，原实现丢失部分文字）
        case (.recording(let partial), .permissionDenied):
            return .denied(kept: partial)
        case (_, .permissionDenied):
            return .denied(kept: "")
        case (_, .started):
            return .recording(partial: "")
        case (_, .partial(let text)):
            return .recording(partial: text)
        case (_, .finished(let text)):
            return .done(text: text)
        case (.recording(let partial), .interrupted):
            return .interrupted(kept: partial)
        case (.recording(let partial), .failed):
            return .failed(kept: partial)
        case (.idle, .interrupted):
            return .interrupted(kept: "")
        case (.idle, .failed):
            return .failed(kept: "")
        default:
            return state
        }
    }
}

// MARK: - 识别抽象

/// 识别终止原因：denied = 权限被撤销（含录音中途）；failed = 识别服务/设备失败。
enum VoiceNoteTermination: Sendable, Equatable {
    case denied
    case failed
}

/// 语音识别抽象：生产 = SFSpeechRecognizer；测试 = 假识别器。
/// 录音只经内存缓冲进识别服务，不落盘（决策 #31 只存文字）。
@MainActor
protocol SpeechTranscribing: AnyObject {
    /// 申请麦克风 + 语音识别权限，返回是否均可用。
    func requestPermission() async -> Bool
    /// 开始识别；partial 回调在主 Actor 上逐次给出最新识别文本；
    /// onTerminated 在识别意外终止时上报原因（正常 finish 不触发）。
    func start(
        onPartial: @escaping @MainActor (String) -> Void,
        onTerminated: @escaping @MainActor (VoiceNoteTermination) -> Void
    ) throws
    /// 结束识别，返回最终文本（无内容时返回空串）。
    func finish() async -> String
    /// 放弃本次识别（已有部分文字由状态机保留）。
    func cancel()
}

// MARK: - 生产识别器

@MainActor
final class SystemSpeechTranscriber: SpeechTranscribing {
    private var recognizer: SFSpeechRecognizer?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var latestText = ""
    /// 本识别器是否已把共享音频会话切到录音类别（只有切过才需要交还）。
    private var holdsRecordingSession = false

    init(locale: Locale = .current) {
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    func requestPermission() async -> Bool {
        let speechGranted = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
        guard speechGranted else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    func start(
        onPartial: @escaping @MainActor (String) -> Void,
        onTerminated: @escaping @MainActor (VoiceNoteTermination) -> Void
    ) throws {
        guard let recognizer, recognizer.isAvailable else {
            throw VoiceNoteError.recognizerUnavailable
        }
        cancel()
        latestText = ""

        do {
            try activateRecordingSession()
        } catch {
            restorePlaybackSession()
            throw error
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // 输入不可用（通话占用、无麦克风）时格式为 0 Hz / 0 声道，装 tap 会抛异常闪退：
        // 改为可恢复的失败，状态机保留已识别文字（同 expo-speech-recognition 的 audioInputIsBusy）。
        guard format.sampleRate > 0, format.channelCount > 0 else {
            restorePlaybackSession()
            throw VoiceNoteError.audioInputUnavailable
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // 语音不进任何文件：缓冲只交给识别请求（决策 #31）
        self.engine = engine
        self.request = request

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        task = recognizer.recognitionTask(with: request) { result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    self.latestText = result.bestTranscription.formattedString
                    onPartial(self.latestText)
                }
                if error != nil {
                    // 终止分类：权限被撤销（含录音中途去系统设置关掉）→ denied；
                    // 其余（识别服务错误、电话打断底层失败等）→ failed。部分文字都保留。
                    let speechDenied = SFSpeechRecognizer.authorizationStatus() != .authorized
                    let micDenied = AVAudioApplication.shared.recordPermission != .granted
                    onTerminated(speechDenied || micDenied ? .denied : .failed)
                }
            }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            cancel()   // 摘 tap、结束请求、交还录音会话
            throw error
        }
    }

    /// 录音前把共享音频会话切到可录音类别。App 平时为机械拟音设 .ambient（只放不录），
    /// 该类别下 inputNode 没有可用输入格式，installTap 直接抛 Objective-C 异常闪退。
    /// 类别/模式与 Apple「Recognizing speech in live audio」示例一致（.record + .measurement），
    /// 先设会话再取 inputNode 的顺序同 expo-speech-recognition 的 setupAudioSession：
    /// https://github.com/jamsch/expo-speech-recognition/blob/main/ios/ExpoSpeechRecognizer.swift
    private func activateRecordingSession() throws {
        holdsRecordingSession = true
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// 交还录音会话并恢复拟音用的 .ambient（与 FilmMechanicalSounds 一致：随静音键、可混音），
    /// 让被压低的其他 App 音频恢复。
    private func restorePlaybackSession() {
        guard holdsRecordingSession else { return }
        holdsRecordingSession = false
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient, options: [.mixWithOthers])
    }

    func finish() async -> String {
        request?.endAudio()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        restorePlaybackSession()
        // 等识别任务收尾一次（部分结果已在回调里逐次给出）
        try? await Task.sleep(for: .milliseconds(200))
        let text = latestText
        task?.cancel()
        task = nil
        request = nil
        engine = nil
        return text
    }

    func cancel() {
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        restorePlaybackSession()
    }
}

enum VoiceNoteError: Error, Equatable {
    case recognizerUnavailable
    /// 音频输入不可用（通话占用或无麦克风）：按识别失败处理，保留已识别文字。
    case audioInputUnavailable
}

// MARK: - 中枢

@MainActor
@Observable
final class VoiceNoteCenter {
    private(set) var state: VoiceNoteState = .idle

    private let transcriber: any SpeechTranscribing

    init(transcriber: any SpeechTranscribing) {
        self.transcriber = transcriber
    }

    /// 是否处于可结束（有内容或可编辑）的录音中状态。
    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    /// 申请权限并开始识别；被拒直接落 .denied（界面转键盘输入）。
    func start() async {
        guard await transcriber.requestPermission() else {
            state = VoiceNoteStateMachine.reduce(state, .permissionDenied)
            return
        }
        // 先落 recording：识别器可能同步回报部分文字，started 不能把它们冲掉
        state = VoiceNoteStateMachine.reduce(state, .started)
        do {
            try transcriber.start(
                onPartial: { [weak self] text in
                    guard let self else { return }
                    self.state = VoiceNoteStateMachine.reduce(self.state, .partial(text))
                },
                onTerminated: { [weak self] termination in
                    guard let self else { return }
                    // 意外终止（含录音中被撤销权限）：先停识别器，再按原因落态——
                    // denied/failed 都由状态机保留已识别文字
                    self.transcriber.cancel()
                    switch termination {
                    case .denied:
                        self.state = VoiceNoteStateMachine.reduce(self.state, .permissionDenied)
                    case .failed:
                        self.state = VoiceNoteStateMachine.reduce(self.state, .failed)
                    }
                }
            )
        } catch {
            state = VoiceNoteStateMachine.reduce(state, .failed)
        }
    }

    /// 结束识别：最终文本落 .done。
    func stop() async {
        guard isRecording else { return }
        let text = await transcriber.finish()
        state = VoiceNoteStateMachine.reduce(state, .finished(text))
    }

    /// 外部打断（电话/退后台）：保留已识别文字。
    func interrupt() {
        transcriber.cancel()
        state = VoiceNoteStateMachine.reduce(state, .interrupted)
    }

    /// 复位（完成持久化后或放弃时）。
    func reset() {
        state = .idle
    }
}
