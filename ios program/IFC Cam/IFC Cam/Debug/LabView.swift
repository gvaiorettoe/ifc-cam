//
//  LabView.swift
//  IFC Cam
//
//  技术验证（调试）页：计划 F 真机验证入口。
//  提供单拍、约 2 张/秒连拍 100 张（供中途强杀进程测试）、启动恢复计数显示。
//  照片保存在 Documents/lab-captures/，与产品数据隔离；上架前移除本页。
//

import Combine
import SwiftUI

@MainActor
final class LabViewModel: ObservableObject {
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
        let dir = docs.appendingPathComponent("lab-captures", isDirectory: true)
        do {
            let store = try PhotoStore(directory: dir)
            let report = try store.recover()
            let verify = try store.verify()
            self.store = store
            savedCount = try store.count()
            recoveryText = "启动恢复：tmp \(report.removedTmpFiles) · 孤儿文件 \(report.orphanFiles) · 孤儿记录 \(report.orphanRecords)"
                + "｜一致性：记录 \(verify.recordCount) · 文件 \(verify.fileCount)"
                + " · 缺失 \(verify.recordsMissingFile.count + verify.filesMissingRecord.count)"
                + " · 损坏 \(verify.corruptFiles.count)"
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

    /// 清空全部验证照片（调试页专用）：连库带文件删目录后重建空库。
    func clearAll() {
        guard let store else { return }
        let dir = store.directory
        do {
            self.store = nil // 释放旧实例，SQLite 句柄随 deinit 关闭
            try FileManager.default.removeItem(at: dir)
            let fresh = try PhotoStore(directory: dir)
            _ = try fresh.recover()
            self.store = fresh
            savedCount = 0
            burstDone = 0
            recoveryText = "已清空全部验证照片"
            lastError = nil
        } catch {
            lastError = "清空失败：\(error.localizedDescription)"
        }
    }
}

struct LabView: View {
    @StateObject private var lab = LabViewModel()
    @StateObject private var camera = CameraController()
    @State private var showClearConfirm = false
    /// EV 滑杆本地值（计划 F3 真机验证）：拖动即下硬件 setExposureTargetBias。
    @State private var evSlider: Float = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            CameraPreview(session: camera.session)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                if let error = lab.lastError ?? camera.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }

                Text(lab.statusText)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                // 计划 F3：EV ±3 硬件补偿验证。右值显示硬件实际生效值（设备夹取后回读）。
                HStack(spacing: 10) {
                    Text("EV")
                    Slider(value: $evSlider, in: EVCompensation.sliderRange, step: 0.5)
                        .onChange(of: evSlider) { _, v in
                            Task { await camera.setExposureBias(v) }
                        }
                    Text(String(format: "%+.1f", camera.exposureBias))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                .font(.footnote)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.horizontal, 24)

                HStack(spacing: 28) {
                    Button(lab.isBursting ? "连拍中 \(lab.burstDone)/100" : "连拍 100 张") {
                        Task { await lab.burstCapture(using: camera) }
                    }
                    .disabled(lab.isBursting)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())

                    Button {
                        Task { await lab.captureOne(using: camera) }
                    } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 64, height: 64)
                            Circle().stroke(.gray, lineWidth: 3).frame(width: 70, height: 70)
                        }
                    }
                    .disabled(lab.isBursting)
                }

                Button("清空验证照片", role: .destructive) {
                    showClearConfirm = true
                }
                .font(.footnote)
                .disabled(lab.isBursting || lab.savedCount == 0)
                .confirmationDialog(
                    "删除本页拍摄的全部验证照片？",
                    isPresented: $showClearConfirm,
                    titleVisibility: .visible
                ) {
                    Button("全部删除", role: .destructive) { lab.clearAll() }
                    Button("取消", role: .cancel) {}
                }
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("settings.lab")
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
    NavigationStack {
        LabView()
    }
}
