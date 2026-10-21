//
//  NormalCameraView.swift
//  IFC Cam
//
//  普通模式拍摄页（§3.1）：顶栏（闪光灯/实况/半格）→ 取景器 → 底栏三段
//  （相册缩略图 / 快门 / 胶片模拟入口）。非破坏性存储：原图 + 滤镜参数（决策 #8）。
//  半格同格选择页待专项；此处为可点通的骨架：
//  快门经 F1 PhotoStore 可靠保存原图与胶片 ID，提交成功后更新左下缩略图。
//

import SwiftUI

struct NormalCameraView: View {
    private enum FlashMode: String {
        case auto, on, off
    }

    @Environment(NormalPhotoLibrary.self) private var library
    @StateObject private var camera = CameraController()
    @State private var flash: FlashMode = .auto
    @State private var liveOn = false       // 实况占位（约 3 秒视频待接入，决策 #2）
    @State private var halfOn = false       // 半格·随拍随记占位（同格选择页待专项，§3.1）
    @State private var filmSim: FilmStock?
    @State private var previewRenderer: MetalPreviewRenderer?
    @State private var previewError: String?
    #if DEBUG
    @State private var fpsReport: String?
    #endif
    @State private var showSimPicker = false
    @State private var savedPulse = false
    @State private var isCapturing = false
    @State private var captureError: String?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
            bottomBar
        }
        .background(Color(.systemBackground))
        .navigationTitle("home.modeNormal")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("camera.filmSim", isPresented: $showSimPicker, titleVisibility: .visible) {
            Button("camera.noFilter") { selectFilm(nil) }
            ForEach(FilmStock.allStocks) { stock in
                Button(stock.displayName) { selectFilm(stock) }
            }
            Button("common.cancel", role: .cancel) {}
        }
        .task {
            await camera.configureIfNeeded()
            camera.start()
        }
        .onDisappear {
            camera.videoFrameHandler = nil
            camera.stop()
        }
        #if DEBUG
        .task(id: filmSim?.id) { await measurePreviewFor60Seconds() }
        #endif
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack {
            Button { cycleFlash() } label: {
                Label(flashTitle, systemImage: flashIcon)
                    .labelStyle(.iconOnly)
            }
            Spacer()
            Toggle(isOn: $liveOn) {
                Text("camera.live")
            }
            .toggleStyle(.button)
            .fixedSize()
            Spacer()
            Toggle(isOn: $halfOn) {
                Text("camera.half")
            }
            .toggleStyle(.button)
            .fixedSize()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var flashTitle: LocalizedStringKey {
        switch flash {
        case .auto: "camera.flashAuto"
        case .on: "camera.flashOn"
        case .off: "camera.flashOff"
        }
    }

    private var flashIcon: String {
        switch flash {
        case .auto: "bolt.badge.automatic"
        case .on: "bolt.fill"
        case .off: "bolt.slash"
        }
    }

    private func cycleFlash() {
        switch flash {
        case .auto: flash = .on
        case .on: flash = .off
        case .off: flash = .auto
        }
    }

    // MARK: - 取景器（对焦/EV 手势与变焦刻度待专项）

    private var viewfinder: some View {
        ZStack {
            Group {
                if let previewRenderer {
                    FilteredPreviewView(renderer: previewRenderer)
                } else {
                    CameraPreview(session: camera.session)
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if let error = captureError ?? previewError ?? camera.lastError ?? library.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
            }
            if let filmSim {
                Text(filmSim.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: .capsule)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            #if DEBUG
            if let fpsReport {
                Text(fpsReport)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            #endif
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
    }

    private func selectFilm(_ stock: FilmStock?) {
        if let stock {
            do {
                let configuration = try FilmPreviewConfiguration.load(for: stock)
                let renderer = try MetalPreviewRenderer()
                if let configuration { renderer.setConfiguration(configuration) }
                camera.videoFrameHandler = { [weak renderer] pixelBuffer in
                    renderer?.grade(pixelBuffer)
                }
                previewRenderer = renderer
                filmSim = stock
                previewError = nil
            } catch {
                previewError = error.localizedDescription
            }
        } else {
            camera.videoFrameHandler = nil
            previewRenderer = nil
            filmSim = nil
            previewError = nil
        }
    }

    #if DEBUG
    /// MTKView 自带 display link 驱动 draw；按帧计数连续采样 60 秒。
    /// 1% low 定义为 60 个一秒窗口中最慢 1% 的平均 FPS（向上取整）。
    private func measurePreviewFor60Seconds() async {
        fpsReport = nil
        guard let renderer = previewRenderer, let id = filmSim?.id else { return }
        while renderer.snapshotCounts().graded == 0 || renderer.snapshotCounts().drawn == 0 {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        // 让会话、Metal 管线和 drawable 先稳定，再开始连续 60 秒计时。
        try? await Task.sleep(for: .seconds(2))
        if Task.isCancelled { return }
        let started = Date()
        var previousTime = started
        var previous = renderer.snapshotCounts()
        let baseline = previous
        var drawnSamples: [Double] = []
        var gradedSamples: [Double] = []
        for second in 1...60 {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
            let now = Date()
            let counts = renderer.snapshotCounts()
            let elapsed = max(now.timeIntervalSince(previousTime), 0.001)
            drawnSamples.append(Double(counts.drawn - previous.drawn) / elapsed)
            gradedSamples.append(Double(counts.graded - previous.graded) / elapsed)
            fpsReport = "\(id) \(second)/60s · GPU \(Int(gradedSamples.last ?? 0)) · 画面 \(Int(drawnSamples.last ?? 0)) fps"
            previous = counts
            previousTime = now
        }
        let duration = max(Date().timeIntervalSince(started), 0.001)
        let lowCount = max(1, Int(ceil(Double(drawnSamples.count) * 0.01)))
        let low = drawnSamples.sorted().prefix(lowCount).reduce(0, +) / Double(lowCount)
        let graded = Double(previous.graded - baseline.graded) / duration
        let drawn = Double(previous.drawn - baseline.drawn) / duration
        let report = String(format: "%@ 60s · 画面均值 %.1f / 1%%低帧 %.1f · GPU %.1f fps", id, drawn, low, graded)
        fpsReport = report
        print("[F2 Preview] \(report); elapsed=\(duration)s")
    }
    #endif

    // MARK: - 底栏（左：相册缩略图 / 中：快门 / 右：胶片模拟入口）

    private var bottomBar: some View {
        HStack {
            NavigationLink(value: AppRoute.gallery) {
                Group {
                    if let record = library.photos.first {
                        NormalPhotoImage(record: record, maxPixelSize: 160)
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.tertiarySystemFill))
                            .overlay { Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary) }
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(width: 64)
            .accessibilityIdentifier("camera.galleryLink")

            Spacer()

            Button { Task { await shoot() } } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.primary, lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(savedPulse ? Color.accentColor : Color.primary)
                        .frame(width: 56, height: 56)
                }
            }
            .accessibilityLabel("camera.shutter")
            .accessibilityIdentifier("camera.shutter")
            .disabled(isCapturing || library.errorMessage != nil)

            Spacer()

            Button { showSimPicker = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "camera.filters")
                        .font(.title2)
                    Text("camera.filmSim")
                        .font(.caption2)
                }
                .frame(width: 64)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private func shoot() async {
        guard !isCapturing else { return }
        isCapturing = true
        captureError = nil
        let selectedFilmID = filmSim?.id
        defer { isCapturing = false }
        guard let captured = await camera.capturePhoto() else {
            captureError = String(localized: "camera.captureNotReady")
            return
        }
        do {
            try await library.save(captured, filmSimID: selectedFilmID)
        } catch {
            captureError = String(localized: "camera.saveFailed")
            print("[NormalCameraView] save failed: \(error)")
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            savedPulse = true
        } completion: {
            savedPulse = false
        }
    }
}

#Preview {
    NavigationStack {
        NormalCameraView()
    }
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
}
