//
//  GalleryView.swift
//  IFC Cam
//
//  相册（§3.4）：四分类分页——照片 / 旅行 / 图库 / 地图。
//  照片：普通模式原图与胶片参数的非破坏性实时渲染。
//  旅行：手动创建占位（智能建议待专项）。图库：自建相簿占位。
//  地图：MapKit 足迹钉待接入（决策 #22）。
//  拍摄中的卷内容在所有入口不可见（决策 #30）——照片页只列普通模式照片。
//

import MapKit
import SwiftUI

struct GalleryView: View {
    private enum Category: String, CaseIterable, Identifiable {
        case photos, trips, albums, map
        var id: String { rawValue }
    }

    @Environment(MockRollStore.self) private var store
    @Environment(NormalPhotoLibrary.self) private var normalPhotos
    @State private var category: Category = .photos

    var body: some View {
        VStack(spacing: 0) {
            Picker("home.album", selection: $category) {
                Text("gallery.photos").tag(Category.photos)
                Text("gallery.trips").tag(Category.trips)
                Text("gallery.albums").tag(Category.albums)
                Text("gallery.map").tag(Category.map)
            }
            .pickerStyle(.segmented)
            .padding()

            content
        }
        .background(Color(.systemBackground))
        .navigationTitle("home.album")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        switch category {
        case .photos:
            photosGrid
        case .trips:
            tripsPage
        case .albums:
            albumsPage
        case .map:
            mapPage
        }
    }

    // MARK: - 照片

    @ViewBuilder
    private var photosGrid: some View {
        if normalPhotos.photos.isEmpty {
            ContentUnavailableView {
                Label("gallery.noPhotos", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("gallery.noPhotosHint")
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 2)], spacing: 2) {
                    ForEach(normalPhotos.photos, id: \.id) { photo in
                        NavigationLink {
                            NormalPhotoDetailView(photoID: photo.id)
                        } label: {
                            NormalPhotoImage(record: photo, maxPixelSize: 360)
                                .aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .bottomLeading) {
                                    if let simID = photo.filmSimID,
                                       let stock = FilmStock.allStocks.first(where: { $0.id == simID }) {
                                        Text(stock.displayName)
                                            .font(.caption2)
                                            .foregroundStyle(.white)
                                            .shadow(radius: 1)
                                            .padding(4)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
            }
        }
    }

    // MARK: - 旅行（手动创建占位；智能检测建议待专项，决策 #6）

    @ViewBuilder
    private var tripsPage: some View {
        if store.trips.isEmpty {
            ContentUnavailableView {
                Label("gallery.noTrips", systemImage: "suitcase")
            } description: {
                Text("gallery.noTripsHint")
            } actions: {
                Button(action: addSampleTrip) {
                    Label("gallery.newTrip", systemImage: "plus")
                }
            }
        } else {
            List {
                ForEach(store.trips) { trip in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trip.name)
                            .font(.subheadline.weight(.medium))
                        Text("\(trip.startDate.formatted(date: .abbreviated, time: .omitted)) – \(trip.endDate.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button(action: addSampleTrip) {
                    Label("gallery.newTrip", systemImage: "plus")
                }
            }
            .listStyle(.plain)
        }
    }

    private func addSampleTrip() {
        // mock 创建；待接入旅行数据层（补录/移出/自动归入）
        let now = Date.now
        store.trips.append(MockTrip(
            name: String(localized: "gallery.sampleTrip"),
            startDate: now,
            endDate: now.addingTimeInterval(3 * 24 * 3600)
        ))
    }

    // MARK: - 图库（自建相簿占位）

    @ViewBuilder
    private var albumsPage: some View {
        if store.albums.isEmpty {
            ContentUnavailableView {
                Label("gallery.noAlbums", systemImage: "rectangle.stack")
            } description: {
                Text("gallery.noAlbumsHint")
            } actions: {
                Button(action: addSampleAlbum) {
                    Label("gallery.newAlbum", systemImage: "plus")
                }
            }
        } else {
            List {
                ForEach(store.albums) { album in
                    Label(album.name, systemImage: "rectangle.stack")
                }
                Button(action: addSampleAlbum) {
                    Label("gallery.newAlbum", systemImage: "plus")
                }
            }
            .listStyle(.plain)
        }
    }

    private func addSampleAlbum() {
        store.albums.append(MockAlbum(name: String(localized: "gallery.sampleAlbum")))
    }

    // MARK: - 地图（决策 #22：足迹钉 + 地点反解析缓存；按旅行过滤待旅行专项）

    private var mapPage: some View {
        FootprintMapPage(photoStore: normalPhotos.store)
    }
}

/// 足迹地图页：MapKit 钉出所有带位置的照片（决策 #22）。
/// 地点名反解析结果缓存在照片记录（FootprintLibrary.reload 写回），不频繁反解析。
private struct FootprintMapPage: View {
    let photoStore: PhotoStore?

    @State private var footprints: FootprintLibrary?
    @State private var cameraPosition: MapCameraPosition = .automatic

    var body: some View {
        Group {
            if let footprints, !footprints.points.isEmpty {
                Map(position: $cameraPosition) {
                    ForEach(footprints.points) { point in
                        Marker(point.placeName ?? "",
                               monogram: Text("\(footprints.points.firstIndex(of: point).map { $0 + 1 } ?? 0)"),
                               coordinate: point.coordinate)
                            .tint(.orange)
                    }
                }
                .mapStyle(.standard(elevation: .flat))
            } else {
                ContentUnavailableView {
                    Label("gallery.map", systemImage: "map")
                } description: {
                    Text("gallery.mapPlaceholder")
                }
            }
        }
        .task {
            if footprints == nil {
                let library = FootprintLibrary(
                    photoStore: photoStore,
                    geocoder: CLGeocoderReverse()
                )
                footprints = library
                await library.reload()
            }
        }
    }
}

#Preview {
    NavigationStack {
        GalleryView()
    }
    .environment(MockRollStore.preview)
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
}
