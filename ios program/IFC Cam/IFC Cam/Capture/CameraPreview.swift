//
//  CameraPreview.swift
//  IFC Cam
//

import AVKit
import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var isMirrored = false

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        updateMirroring(on: view)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        updateMirroring(on: uiView)
    }

    private func updateMirroring(on view: CameraPreviewView) {
        let mirrored = isMirrored
        DispatchQueue.main.async { [weak view] in
            guard let view,
                  let connection = view.previewLayer.connection,
                  connection.isVideoMirroringSupported else { return }
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }
}

/// 以 AVCaptureVideoPreviewLayer 为 backing layer，自动跟随视图尺寸。
final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct CameraPositionSwitchButton: View {
    var iconColor: Color = .white
    var scrimColor: Color = .black.opacity(0.36)
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 34, height: 34)
                .background(CameraGlassBackground(Circle()))
                .background(scrimColor, in: Circle())
                .clipShape(Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("camera.switchPosition")
        .accessibilityIdentifier("camera.switchPosition")
    }
}

struct CameraGlassBackground<ShapeContent: Shape>: View {
    let shape: ShapeContent
    var emphasized = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(_ shape: ShapeContent, emphasized: Bool = false) {
        self.shape = shape
        self.emphasized = emphasized
    }

    private var tint: Color {
        if reduceTransparency {
            return colorScheme == .dark ? .white.opacity(emphasized ? 0.42 : 0.28) : .white
        }
        return colorScheme == .dark
            ? .white.opacity(emphasized ? 0.26 : 0.16)
            : .white.opacity(emphasized ? 0.94 : 0.72)
    }

    var body: some View {
        shape
            .fill(tint)
            .background(.ultraThinMaterial, in: shape)
    }
}

struct CameraFormatSwitch: View {
    @Binding var selection: FilmFormat
    var fullTitle: LocalizedStringKey = "camera.modeFull"
    var twinTitle: LocalizedStringKey = "camera.modeTwin"
    var isDisabled = false
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Picker("picker.formatTitle", selection: userSelection) {
            Text(fullTitle)
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .tag(FilmFormat.full)
            Text(twinTitle)
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .tag(FilmFormat.twin)
        }
        .pickerStyle(.segmented)
        .tint(.white)
        .disabled(isDisabled)
        .frame(maxWidth: 280)
        .accessibilityIdentifier("camera.formatSelector")
    }

    private var userSelection: Binding<FilmFormat> {
        Binding(
            get: { selection },
            set: { newValue in
                guard newValue != selection else { return }
                selection = newValue
                IFCHaptics.selection(enabled: settings.haptics)
            }
        )
    }
}

extension View {
    /// Camera Control / Action Button 按下抬起触发；低版本保持原视图。
    /// https://developer.apple.com/videos/play/wwdc2025/253/
    @ViewBuilder
    func ifcOnCameraCapture(perform action: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onCameraCaptureEvent { event in
                guard event.phase == .ended else { return }
                action()
            }
        } else {
            self
        }
    }
}
