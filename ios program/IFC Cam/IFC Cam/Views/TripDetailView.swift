//
//  TripDetailView.swift
//  IFC Cam
//
//  旅行详情与小册分享（旅行小册 UI 入口与分享任务）：
//  原生表单骨架（大标题 + 分组信息 + 照片网格）+「生成小册」——
//  成员照片降采样 → 多页 PDF（排版 TripBookletLayout/Renderer）→ 系统分享面板
//  （ShareLink，分享/打印都行）。生成中显示进度；空旅行给明确文案不生成。
//  隐私：PDF 为像素绘制产物，不含 EXIF/GPS（W6 剥离口径）；
//  页面内地点行为粗粒度地名缓存文本（排版模型既有能力）。
//

import SwiftUI

struct TripDetailView: View {
    let tripID: String

    @Environment(TripCenter.self) private var center
    @Environment(\.locale) private var locale

    @State private var isGenerating = false
    @State private var bookletURL: URL?
    @State private var bookletError: String?

    private var trip: Trip? {
        center.trips.first { $0.id == tripID }
    }

    var body: some View {
        Group {
            if let trip {
                let photos = center.photos(in: trip)
                Form {
                    Section {
                        LabeledContent("trip.photoCount", value: "\(photos.count)")
                        LabeledContent("trip.dates") {
                            Text(dateRange(trip))
                        }
                    }
                    if !photos.isEmpty {
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                                ForEach(photos, id: \.id) { photo in
                                    NormalPhotoImage(record: photo, maxPixelSize: 360)
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(.rect(cornerRadius: 8))
                                }
                            }
                        }
                    }
                    Section {
                        Button {
                            generate(trip: trip, photos: photos)
                        } label: {
                            if isGenerating {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("trip.bookletGenerating")
                                }
                            } else {
                                Label("trip.booklet", systemImage: "book")
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                        }
                        .disabled(isGenerating || photos.isEmpty)
                        .accessibilityIdentifier("trip.booklet")
                        if photos.isEmpty {
                            Text("trip.bookletEmpty")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let bookletURL {
                            ShareLink(item: bookletURL) {
                                Label("trip.shareBooklet", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                            .accessibilityIdentifier("trip.shareBooklet")
                        }
                    }
                }
            } else {
                ContentUnavailableView("trip.missing", systemImage: "suitcase")
            }
        }
        .navigationTitle(trip?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("trip.bookletFailed", isPresented: Binding(
            get: { bookletError != nil },
            set: { if !$0 { bookletError = nil } }
        ), titleVisibility: .visible) {
            Button("common.done") { bookletError = nil }
        } message: {
            Text(bookletError ?? "")
        }
    }

    private func dateRange(_ trip: Trip) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
        return "\(trip.startDate.formatted(style)) – \(trip.endDate.formatted(style))"
    }

    /// 生成小册：降采样 → 分页 → 多页 PDF → ShareLink 分享/打印。
    private func generate(trip: Trip, photos: [PhotoRecord]) {
        guard let photoStore = center.photoStore else { return }
        isGenerating = true
        bookletURL = nil
        let dayStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
        let rangeText = dateRange(trip)
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try TripBookletBuilder.makePDF(
                        photos: photos,
                        photoStore: photoStore,
                        tripName: trip.name,
                        dateRange: rangeText,
                        dateLabel: { $0.formatted(dayStyle) },
                        footer: { String(localized: "trip.bookletPage \($0) \($1)") }
                    )
                }.value
                bookletURL = url
            } catch {
                bookletError = String(localized: "trip.bookletFailed")
            }
            isGenerating = false
        }
    }
}
