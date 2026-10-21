//
//  FilteredPreviewView.swift
//  IFC Cam
//
//  计划 F2 Step 3：滤镜预览的 MTKView 封装（Lab 与正式拍摄页共用）。
//  30fps 刷新：grade 在相机队列按帧完成，draw 只 1:1 上屏最新纹理。
//

import MetalKit
import SwiftUI

struct FilteredPreviewView: UIViewRepresentable {
    let renderer: MetalPreviewRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.delegate = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.renderer = renderer
        renderer.viewport = uiView.drawableSize
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(renderer: renderer)
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var renderer: MetalPreviewRenderer

        init(renderer: MetalPreviewRenderer) {
            self.renderer = renderer
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            renderer.viewport = size
        }

        func draw(in view: MTKView) {
            renderer.draw(in: view)
        }
    }
}
