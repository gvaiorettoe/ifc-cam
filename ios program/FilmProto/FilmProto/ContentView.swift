//
//  ContentView.swift
//  FilmProto
//
//  最小验证界面：取景 + 单拍 + 连拍 100 张（计划 F1 真机验证入口）。
//

import SwiftUI

@MainActor
final class AppState: ObservableObject {
    private(set) var store: PhotoStore?
    @Published var savedCount = 0
    @Published var recoveryText = "未执行启动恢复"
    @Published var lastError: String?
    @Published var isBursting = false
    @Published var burstDone = 0

    var statusText: String {
        "已保存 \(savedCount) 张 · \(recoveryText)"
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("captures", isDirectory: true)
        do {
            let store = try PhotoStore(directory: dir)
            let report = try store.recover()
            self.store = store
            savedCount = try store.count()
            recoveryText = "启动恢复：tmp \(report.removedTmpFiles) · 孤儿文件 \(report.orphanFiles) · 孤儿记录 \(report.orphanRecords)"
        } catch {
            lastError = "存储初始化失败：\(error.localizedDescription)"
        }
    }

    func captureOne(using camera: CameraController) async {
        guard let capture = await camera.capturePhoto() else {
            lastError = "拍摄失败（相机未就绪或上一张未完成）"
            return
        }
        save(capture)
    }

    /// 计划 F1 真机验证：约 2 张/秒连拍 100 张，供中途强杀进程使用。
    func burstCapture(using camera: CameraController) async {
        guard !isBursting else { return }
        isBursting = true
        burstDone = 0
        defer { isBursting = false }
        for _ in 0..<100 {
            guard let capture = await camera.capturePhoto() else {
                lastError = "连拍中断：拍摄返回空"
                return
            }
            save(capture)
            burstDone += 1
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func save(_ capture: CapturedPhoto) {
        guard let store else { return }
        do {
            _ = try store.savePhoto(
                data: capture.data,
                orientation: capture.orientation,
                width: capture.width,
                height: capture.height
            )
            savedCount = try store.count()
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }
}

struct ContentView: View {
    @StateObject private var app = AppState()
    @StateObject private var camera = CameraController()

    var body: some View {
        ZStack(alignment: .bottom) {
            CameraPreview(session: camera.session)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                if let error = app.lastError ?? camera.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }

                Text(app.statusText)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                HStack(spacing: 28) {
                    Button(app.isBursting ? "连拍中 \(app.burstDone)/100" : "连拍 100 张") {
                        Task { await app.burstCapture(using: camera) }
                    }
                    .disabled(app.isBursting)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())

                    Button {
                        Task { await app.captureOne(using: camera) }
                    } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 64, height: 64)
                            Circle().stroke(.gray, lineWidth: 3).frame(width: 70, height: 70)
                        }
                    }
                    .disabled(app.isBursting)
                }
                .padding(.bottom, 24)
            }
        }
        .task {
            await camera.configureIfNeeded()
            camera.start()
        }
        .onDisappear {
            camera.stop()
        }
    }
}

#Preview {
    ContentView()
}
