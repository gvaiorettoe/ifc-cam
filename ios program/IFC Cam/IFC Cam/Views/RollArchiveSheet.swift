import SwiftUI

struct RollArchiveSheet: View {
    let roll: Roll
    let stock: FilmStock

    @Environment(RollLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var metadata: ImportArchiveMetadata
    @State private var isEditing = false
    @State private var saveError: String?

    init(roll: Roll, stock: FilmStock) {
        self.roll = roll
        self.stock = stock
        _name = State(initialValue: roll.name)
        _metadata = State(initialValue: Self.makeMetadata(roll: roll))
    }

    var body: some View {
        NavigationStack {
            Form {
                if isEditing {
                    stockSection
                    editRollSection
                    editShootingSection
                    editDevelopmentSection
                } else {
                    archiveHeader
                    rollSection
                    shootingSection
                    developmentSection
                }
            }
            .navigationTitle(isEditing ? "rollArchive.editTitle" : "rollArchive.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: back) {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel("common.back")
                    .accessibilityIdentifier("rollArchive.done")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isEditing {
                        Button(action: save) {
                            Image(systemName: "checkmark")
                        }
                        .disabled(!metadata.hasValidDateRange)
                        .accessibilityLabel("common.done")
                        .accessibilityIdentifier("rollArchive.save")
                    } else {
                        Button {
                            isEditing = true
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .accessibilityLabel("rollArchive.editAction")
                        .accessibilityIdentifier("rollArchive.edit")
                    }
                }
            }
            .confirmationDialog("rollArchive.saveFailed", isPresented: saveErrorPresented,
                            titleVisibility: .visible) {
                Button("common.done") {}
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    private var selectedStock: RealFilmSpec {
        metadata.stock ?? RealFilmCatalog.all[0]
    }

    private var saveErrorPresented: Binding<Bool> {
        Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
    }

    private var archiveHeader: some View {
        Section {
            HStack(spacing: 20) {
                FilmCanView(stock: stock, width: 68)
                VStack(alignment: .leading, spacing: 6) {
                    Text(roll.filmStock ?? stock.displayName)
                        .font(.headline)
                    if let spec = stock.realFilmSpec {
                        Text(spec.kind == .negative ? "import.negativeFilm" : "import.positiveFilm")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("import.stockSpecification \(spec.process) \(spec.exposures)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var rollSection: some View {
        Section("import.rollSection") {
            valueRow("import.nameLabel", roll.name)
            valueRow("import.filmInfo", roll.filmInfo)
            valueRow("import.formatLabel", frameSizeName)
        }
    }

    private var shootingSection: some View {
        Section("import.shootingSection") {
            valueRow("import.camera", roll.camera)
            valueRow("import.lens", roll.lens)
            valueRow("import.meteringISO", roll.meteringISO.map { "ISO \($0)" })
            dateRow("import.shootStart", roll.shootStartedAt)
            dateRow("import.shootEnd", roll.shootEndedAt)
            valueRow("import.shootLocation", roll.shootLocation)
            valueRow("import.notes", roll.archiveNotes)
        }
    }

    private var developmentSection: some View {
        Section("import.developmentSection") {
            valueRow("import.devProcess", roll.devProcess)
            valueRow("import.devMachine", roll.devMachine)
            valueRow("import.devLab", roll.devLab)
            dateRow("import.labCompletedAt", roll.labCompletedAt)
        }
    }

    private var stockSection: some View {
        Section("import.stockSection") {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(RealFilmCatalog.all) { spec in
                            Button {
                                let animation: Animation? = settings.reduceMotion || accessibilityReduceMotion
                                    ? nil
                                    : .spring(duration: 0.3)
                                withAnimation(animation) {
                                    metadata.stockID = spec.id
                                    metadata.devProcess = spec.process
                                    metadata.meteringISO = spec.stock.iso
                                }
                            } label: {
                                FilmCanChoice(stock: spec.stock, isSelected: spec.id == selectedStock.id)
                            }
                            .buttonStyle(.plain)
                            .id(spec.id)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                }
                .onAppear { proxy.scrollTo(selectedStock.id, anchor: .center) }
            }
            Text(selectedStock.stock.displayName)
                .font(.headline)
        }
    }

    private var editRollSection: some View {
        Section("import.rollSection") {
            TextField("import.nameLabel", text: $name)
                .accessibilityIdentifier("rollArchive.name")
            TextField("import.filmInfo", text: $metadata.filmInfo, axis: .vertical)
            Picker("import.formatLabel", selection: $metadata.frameSize) {
                ForEach(ImportFrameSize.allCases) { size in
                    Text(frameSizeKey(size)).tag(size)
                }
            }
        }
    }

    private var editShootingSection: some View {
        Section("import.shootingSection") {
            TextField("import.camera", text: $metadata.camera)
                .accessibilityIdentifier("rollArchive.camera")
            TextField("import.lens", text: $metadata.lens)
                .accessibilityIdentifier("rollArchive.lens")
            Picker("import.meteringISO", selection: meteringISOBinding) {
                ForEach([25, 50, 64, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1600, 3200], id: \.self) { iso in
                    Text("ISO \(iso)").tag(iso)
                }
            }
            OptionalArchiveDateRow(title: "import.shootStart", date: $metadata.shootStartedAt)
            OptionalArchiveDateRow(title: "import.shootEnd", date: $metadata.shootEndedAt)
            if !metadata.hasValidDateRange {
                Text("import.invalidDateRange")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            TextField("import.shootLocation", text: $metadata.shootLocation)
                .accessibilityIdentifier("rollArchive.location")
            TextField("import.notes", text: $metadata.notes, axis: .vertical)
                .lineLimit(2...5)
        }
    }

    private var editDevelopmentSection: some View {
        Section("import.developmentSection") {
            Picker("import.devProcess", selection: $metadata.devProcess) {
                Text("C-41").tag("C-41")
                Text("E-6").tag("E-6")
                Text("B&W").tag("B&W")
            }
            TextField("import.devMachine", text: $metadata.devMachine)
            TextField("import.devLab", text: $metadata.devLab)
            OptionalArchiveDateRow(title: "import.labCompletedAt", date: $metadata.labCompletedAt)
        }
    }

    private var meteringISOBinding: Binding<Int> {
        Binding(
            get: { metadata.meteringISO ?? selectedStock.stock.iso },
            set: { metadata.meteringISO = $0 }
        )
    }

    private func back() {
        if isEditing {
            name = roll.name
            metadata = Self.makeMetadata(roll: roll)
            isEditing = false
        } else {
            dismiss()
        }
    }

    private func save() {
        guard metadata.hasValidDateRange else { return }
        do {
            _ = try library.updateImportedArchive(rollID: roll.requireID, name: name, metadata: metadata)
            dismiss()
        } catch {
            saveError = "\(error)"
        }
    }

    private static func makeMetadata(roll: Roll) -> ImportArchiveMetadata {
        var metadata = ImportArchiveMetadata(stockID: roll.filmID ?? "kodak-portra-400")
        metadata.frameSize = ImportFrameSize(rawValue: roll.format ?? roll.halfMode) ?? .full
        metadata.filmInfo = roll.filmInfo ?? ""
        metadata.camera = roll.camera ?? ""
        metadata.lens = roll.lens ?? ""
        metadata.meteringISO = roll.meteringISO ?? metadata.stock?.stock.iso
        metadata.shootStartedAt = roll.shootStartedAt
        metadata.shootEndedAt = roll.shootEndedAt
        metadata.shootLocation = roll.shootLocation ?? ""
        metadata.devProcess = roll.devProcess ?? metadata.devProcess
        metadata.devMachine = roll.devMachine ?? ""
        metadata.devLab = roll.devLab ?? ""
        metadata.labCompletedAt = roll.labCompletedAt
        metadata.notes = roll.archiveNotes ?? ""
        return metadata
    }

    private var frameSizeName: String {
        switch ImportFrameSize(rawValue: roll.format ?? roll.halfMode) ?? .full {
        case .full: String(localized: "import.frameSize.full")
        case .twin: String(localized: "import.frameSize.twin")
        case .panoramic: String(localized: "import.frameSize.panoramic")
        case .square: String(localized: "import.frameSize.square")
        case .nikon: String(localized: "import.frameSize.nikon")
        }
    }

    private func frameSizeKey(_ size: ImportFrameSize) -> LocalizedStringKey {
        switch size {
        case .full: "import.frameSize.full"
        case .twin: "import.frameSize.twin"
        case .panoramic: "import.frameSize.panoramic"
        case .square: "import.frameSize.square"
        case .nikon: "import.frameSize.nikon"
        }
    }

    private func valueRow(_ title: LocalizedStringKey, _ value: String?) -> some View {
        LabeledContent {
            Text(value?.isEmpty == false ? value! : String(localized: "rollArchive.notProvided"))
                .foregroundStyle(value?.isEmpty == false ? .primary : .secondary)
                .multilineTextAlignment(.trailing)
        } label: {
            Text(title)
        }
    }

    private func dateRow(_ title: LocalizedStringKey, _ value: Date?) -> some View {
        LabeledContent {
            if let value {
                Text(value, format: .dateTime.year().month().day())
            } else {
                Text("rollArchive.notProvided")
                    .foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}
