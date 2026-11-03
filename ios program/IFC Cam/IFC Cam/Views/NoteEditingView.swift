//
//  NoteEditingView.swift
//  IFC Cam
//
//  信纸式随手记编辑器（§3.1 / 概念稿 05）：虚线行 + emoji 行 + 🎙 语音转文字。
//  语音只存文字、不留语音（决策 #31）；拒绝/中断/退后台都保留已识别文字。
//  供半格同格页（TwinNoteView）与照片详情页（NoteEditSheet）共用。
//

import SwiftUI

struct NoteEditingView: View {
    @Binding var text: String

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// 语音中枢（懒创建）；baseText = 起录时已有草稿，识别文字并接其后。
    @State private var voice: VoiceNoteCenter?
    @State private var baseText = ""
    @State private var voiceNotice: VoiceNotice?

    private enum VoiceNotice {
        case denied, kept
    }

    /// 与 Web note.js 同一组 emoji。
    private static let emojis = ["😀", "😍", "🥹", "🌊", "🎞️", "🌸", "☀️", "🌙", "🍜", "✈️", "🐈", "❤️"]

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                DashedNoteLines()
                if text.isEmpty {
                    Text("frame.notePlaceholder")
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 16))
                    // 16pt 字 + 14pt 间距 = 30pt 行距，与虚线行对齐（Web 16px/30px）
                    .lineSpacing(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.emojis, id: \.self) { emoji in
                        Button { text += emoji } label: {
                            Text(emoji)
                                .font(.title3)
                                .frame(minWidth: 34, minHeight: 34)
                        }
                        .buttonStyle(.bordered)
                    }
                    voiceButton
                }
            }
            .frame(minHeight: 44)
            if let voiceNotice {
                noticeView(voiceNotice)
            }
        }
        .onChange(of: voice?.state) { _, newState in
            guard let newState else { return }
            switch newState {
            case .recording, .done:
                mergeRecognized(newState.keptText)
                if case .done = newState {
                    voiceNotice = nil
                    voice?.reset()
                }
            case .denied:
                mergeRecognized(newState.keptText)
                voiceNotice = .denied
            case .interrupted, .failed:
                mergeRecognized(newState.keptText)
                voiceNotice = .kept
            case .idle:
                break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 退后台/来电：保留已识别文字（决策 #31）
            if phase != .active, voice?.isRecording == true {
                voice?.interrupt()
            }
        }
        .onDisappear {
            // 编辑器离开（保存/返回/页面弹出）：停录音，识别引擎随 center 释放
            if voice?.isRecording == true {
                voice?.interrupt()
            }
        }
    }

    private var voiceButton: some View {
        Button {
            Task { await toggleVoice() }
        } label: {
            Label("frame.noteVoice",
                  systemImage: voice?.isRecording == true ? "stop.circle.fill" : "mic")
                .labelStyle(.iconOnly)
                .frame(minWidth: 34, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .foregroundStyle(voice?.isRecording == true ? Color.accentColor : .primary)
        .accessibilityIdentifier("note.voice")
    }

    /// 起停语音识别。
    private func toggleVoice() async {
        if voice?.isRecording == true {
            await voice?.stop()
            return
        }
        if voice == nil {
            voice = VoiceNoteCenter(transcriber: SystemSpeechTranscriber())
        }
        baseText = text
        voiceNotice = nil
        await voice?.start()
    }

    /// 识别文字并入草稿：接在起录前文字之后（重复应用幂等）。
    private func mergeRecognized(_ recognized: String) {
        let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = trimmed
        } else {
            text = baseText + " " + trimmed
        }
    }

    @ViewBuilder
    private func noticeView(_ notice: VoiceNotice) -> some View {
        switch notice {
        case .denied:
            // 拒绝/录音中被撤销授权：中文引导 + 去设置，键盘继续输入
            HStack(spacing: 8) {
                Text("frame.noteVoiceDenied")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("common.openSettings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .font(.caption.weight(.medium))
            }
        case .kept:
            Text("frame.noteVoiceKept")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// 信纸虚线行：每 30pt 一条底行线（概念稿 05 信纸质感）。
private struct DashedNoteLines: View {
    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 30
            while y < size.height {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y - 0.5))
                path.addLine(to: CGPoint(x: size.width, y: y - 0.5))
                context.stroke(
                    path,
                    with: .color(Color(red: 138 / 255, green: 125 / 255, blue: 99 / 255).opacity(0.5)),
                    lineWidth: 1
                )
                y += 30
            }
        }
        .allowsHitTesting(false)
    }
}

/// 照片详情页的旁注查看/编辑入口（sheet 形态）：读出既有旁注，编辑后写回记录。
struct NoteEditSheet: View {
    let photoID: String

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saveFailed = false
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            NoteEditingView(text: $text)
                .padding()
                .navigationTitle("twin.recordNote")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("common.done") {
                            Task { await save() }
                        }
                        .disabled(isSaving)
                    }
                }
        }
        .presentationDetents([.medium])
        .onAppear {
            text = library.photos.first { $0.id == photoID }?.note ?? ""
        }
        .confirmationDialog("camera.saveFailed", isPresented: $saveFailed,
                            titleVisibility: .visible) {
            Button("common.done") {}
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await library.updateNote(photoID: photoID, note: text)
            dismiss()
        } catch {
            saveFailed = true
            print("[NoteEditSheet] note save failed: \(error)")
        }
    }
}

#Preview {
    NoteEditingView(text: .constant(""))
        .padding()
}
