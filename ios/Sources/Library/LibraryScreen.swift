import AVKit
import CameraKit
import EditKit
import Photos
import PostKit
import SwiftUI

struct LibraryScreen: View {
    @Environment(LibraryModel.self) private var library
    @State private var isNaming = false
    @State private var newName = ""
    /// Photos dropped on "New album", which needs a name first.
    @State private var unnamed: [String] = []
    /// How wide the albums are, and how much of that fits.
    @State private var rowWidth = 0.0
    @State private var rowSpace = 0.0
    @State private var isSelecting = false
    @State private var options = AlbumOptions()
    @State private var isPicking = false
    @State private var path: [AlbumInfo] = []
    @State private var half = 0.0
    @Environment(\.isWide) private var isWide
    @Environment(PhotoLog.self) private var log
    private let actions = QuickActions.shared

    var body: some View {
        @Bindable var library = library
        HStack(spacing: 0) {
            if isWide, library.access == .authorized, library.downloads != nil, !library.isPhotoOpen {
                NavigationStack { albumList }.frame(width: half)
            }
            stack
        }
        .measuresHalf($half)
        .animation(.snappy, value: library.isPhotoOpen)
        .task { await library.start() }
        // Photos added from the other tab open in the Library, not in an album.
        .onChange(of: library.opens) { if library.opens != nil { path = [] } }
        .onChange(of: library.restarts) { if library.tab == .library { path = [] } }
        .iPhonePhotosPicker(isPresented: $isPicking)
        .modifier(AlbumDialogs(options: $options))
        .nameAlert(
            "New album", isPresented: $isNaming, name: $newName, button: "Create", cancel: { (newName, unnamed) = ("", []) }, action: create
        )
        .alert("That didn't work", isPresented: Binding { library.problem != nil } set: { _ in library.problem = nil }) {
            Button("OK") {}
        } message: {
            Text(library.problem ?? "")
        }
        .alert("Posts and notes", isPresented: Binding { log.problem != nil } set: { _ in log.problem = nil }) {
            Button("OK") {}
        } message: {
            Text(log.problem ?? "")
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            Group {
                if library.access == .authorized {
                    if let downloads = library.downloads {
                        AlbumPhotos(title: String(localized: "Library"), album: downloads, isDownloads: true, pick: { isPicking = true }, showsAllAlbums: isWide || rowWidth - rowSpace < 60, isSelecting: $isSelecting) { if !isWide { albumRow } }
                    } else {
                        ContentUnavailableView {
                            Label("No photos yet", systemImage: "photo.on.rectangle.angled")
                        } description: {
                            Text("Photos you download from a camera appear here and in Apple Photos.")
                        } actions: {
                            AddIPhonePhotos { isPicking = true }
                        }
                        .navigationTitle("Library")
                        .toolbarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }.sharedBackgroundVisibility(.hidden) }
                        .safeAreaInset(edge: .top) { PageTitle(title: String(localized: "Library")).padding(.horizontal) }
                    }
                } else if library.access != .notDetermined {
                    noAccess.navigationTitle("Library")
                }
            }
            .onChange(of: actions.wanted, initial: true) { run() }
            .navigationDestination(for: AlbumInfo.self) { AlbumScreen(id: $0.id, title: $0.title) }
        }
    }

    /// What was picked in the menu of the app's icon.
    private func run() {
        switch actions.wanted {
        case .library: library.restart()
        case .add(.iPhone): isPicking = true
        default: return
        }
        actions.wanted = nil
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        let photos = unnamed
        (newName, unnamed) = ("", [])
        guard !name.isEmpty else { return }
        library.change {
            let album = try await PhotoLibrary.createAlbum(name)
            if !photos.isEmpty { try await PhotoLibrary.add(photos, to: album) }
        }
        if !photos.isEmpty { withAnimation { isSelecting = false } }
    }

    private var noAccess: some View {
        ContentUnavailableView {
            Label("No access to Photos", systemImage: "lock")
        } description: {
            Text("The library and albums need full access to Photos.")
        } actions: {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url).buttonStyle(.glassProminent)
            }
        }
    }

    /// The albums beside the photos, for a wide display.
    private var albumList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                PageTitle(title: String(localized: "Albums")).padding(.bottom, 8)
                if let downloads = library.downloads {
                    Button { path = [] } label: { AlbumRow(album: downloads, title: String(localized: "All photos"), isOpen: path.isEmpty) }
                        // What the album is called in Photos, for the tests.
                        .accessibilityIdentifier("In Photos: \(downloads.title)")
                }
                ForEach(library.albums) { album in
                    Button { path = [album] } label: { AlbumRow(album: album, title: album.title, isOpen: path.last?.id == album.id) }
                        .takesPhotos { photos in
                            library.add(photos, to: album)
                            withAnimation { isSelecting = false }
                        }
                        .contentShape(.contextMenuPreview, .rect(cornerRadius: 20))
                        .contextMenu { AlbumButtons(album: album, options: $options) }
                        .id("\(album.id) \(library.drags)")
                }
                Button { isNaming = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").font(.title3).frame(width: 56, height: 56).background(.background.secondary, in: .rect(cornerRadius: 14))
                        Text("New album").font(.body.weight(.medium))
                        Spacer()
                    }
                    .padding(8)
                    .contentShape(.rect)
                }
                .takesPhotos(nameAlbum)
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
        }
        .leadingTitle(String(localized: "Albums"))
        .navigationTitle("Albums")
        .toolbarTitleDisplayMode(.inline)
    }

    private func nameAlbum(for photos: [String]) {
        unnamed = photos
        // While iOS ends the drag, the keyboard wouldn't come up.
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            isNaming = true
        }
    }

    private var albumRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Albums").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal) {
                // Each album has room around it for its shape under a finger, taken from the spaces between them.
                HStack(alignment: .top, spacing: -4) {
                    Button { isNaming = true } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: "plus")
                                .font(.title)
                                .frame(width: 116, height: 116)
                                .background(.background.secondary, in: .rect(cornerRadius: 20))
                            Text("New album").font(.subheadline.weight(.semibold))
                        }
                        .padding(8)
                    }
                    .takesPhotos(nameAlbum)
                    ForEach(library.albums) { album in
                        NavigationLink(value: album) { AlbumCard(album: album).padding(8) }
                            .takesPhotos { photos in
                                library.add(photos, to: album)
                                withAnimation { isSelecting = false }
                            }
                            .contentShape(.contextMenuPreview, .rect(cornerRadius: 28))
                            .contextMenu { AlbumButtons(album: album, options: $options) }
                            .id("\(album.id) \(library.drags)")
                    }
                }
                .padding(.horizontal, 8)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { rowWidth = $0 }
            }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { rowSpace = $0 }
            .scrollIndicators(.hidden)
            // An album grows while photos are held over it.
            .scrollClipDisabled()
            .padding(.vertical, -8)
            Text("All photos").font(.title3.bold()).padding([.horizontal, .top])
                // What the album is called in Photos, for the tests.
                .accessibilityIdentifier("In Photos: \(library.downloads?.title ?? "")")
        }
        .buttonStyle(.plain)
        .padding(.bottom, 8)
    }
}

/// For a Library without photos. Looks as on the Cameras screen.
private struct AddIPhonePhotos: View {
    let action: () -> Void

    var body: some View {
        ActionRow(title: String(localized: "Add iPhone photos"), symbol: ImportSource.iPhone.symbol, action: action)
            .background(.background.secondary, in: .rect(cornerRadius: 26))
            .foregroundStyle(.primary)
            .font(.body)
    }
}

/// An album in the list of a wide display.
private struct AlbumRow: View {
    @Environment(LibraryModel.self) private var library
    let album: AlbumInfo
    let title: String
    let isOpen: Bool
    @State private var cover: PHAsset?

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Rectangle().fill(.fill.tertiary)
                if let cover { AssetTile(asset: cover, showsLength: false) } else { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).lineLimit(1)
                Text(countText(album.count, videos: album.videos)).font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.numericText()).animation(.snappy, value: album.count)
            }
            Spacer()
        }
        .padding(8)
        .background(isOpen ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 20))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .task(id: library.version) { cover = PhotoLibrary.assets(in: album.id).first }
    }
}

private struct AlbumCard: View {
    @Environment(LibraryModel.self) private var library
    let album: AlbumInfo
    @State private var cover: PHAsset?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ZStack {
                Rectangle().fill(.background.secondary)
                if let cover { AssetTile(asset: cover) } else { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .frame(width: 116, height: 116)
            .clipShape(.rect(cornerRadius: 20))
            .padding(.bottom, 5)
            Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(countText(album.count, videos: album.videos)).font(.caption).foregroundStyle(.secondary)
                .contentTransition(.numericText()).animation(.snappy, value: album.count)
        }
        .frame(width: 116, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task(id: library.version) { cover = PhotoLibrary.assets(in: album.id).first }
    }
}

/// What is being done to an album, from its own screen or from a long press on it.
private struct AlbumOptions {
    var name = ""
    var isRenaming = false
    var renamed: AlbumInfo?
    var deleted: AlbumInfo?
}

private struct AlbumButtons: View {
    let album: AlbumInfo
    @Binding var options: AlbumOptions

    var body: some View {
        Button("Rename album", systemImage: "pencil") {
            options.name = album.title
            options.renamed = album
            options.isRenaming = true
        }
        Button("Delete album", systemImage: "trash", role: .destructive) { options.deleted = album }
    }
}

private struct AlbumDialogs: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Binding var options: AlbumOptions
    var deleted: () -> Void = {}

    func body(content: Content) -> some View {
        content
            .nameAlert("Rename album", isPresented: $options.isRenaming, name: $options.name, button: "Save") {
                let name = options.name.trimmingCharacters(in: .whitespaces)
                if let id = options.renamed?.id, !name.isEmpty { library.change { try await PhotoLibrary.rename(id, to: name) } }
            }
            .onChange(of: options.deleted?.id) { _, id in
                guard let id else { return }
                options.deleted = nil
                delete(id)
            }
    }

    /// iOS asks first, so the app doesn't.
    private func delete(_ album: String) {
        Task {
            do {
                if try await PhotoLibrary.delete(album) { deleted() }
            } catch {
                library.problem = error.localizedDescription
            }
        }
    }
}

private struct AlbumScreen: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let id: String
    let title: String
    @State private var options = AlbumOptions()
    @State private var isSelecting = false

    var body: some View {
        let album = library.albums.first { $0.id == id } ?? AlbumInfo(id: id, title: title, count: 0)
        AlbumPhotos(title: album.title, album: album, isDownloads: false, options: $options, isSelecting: $isSelecting) { EmptyView() }
            .modifier(AlbumDialogs(options: $options) { dismiss() })
    }
}

/// Every downloaded photo of one camera.
struct CameraPhotos: View {
    @Environment(LibraryModel.self) private var library
    let camera: OwnedCamera
    @State private var isSelecting = false

    var body: some View {
        if let downloads = library.downloads {
            AlbumPhotos(title: camera.name.translated, album: downloads, isDownloads: true, camera: camera.name, isSelecting: $isSelecting) { EmptyView() }
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private enum Grouping: String, CaseIterable {
    case day = "Day", month = "Month", camera = "Camera", none = "No groups"
}

private enum Shown: String, CaseIterable {
    case all = "All photos", edited = "Edited", unedited = "Not edited"
    case posted = "Posted", unposted = "Not posted", noted = "With a note"

    var readsLog: Bool { self == .posted || self == .unposted || self == .noted }

    var symbol: String {
        switch self {
        case .all: "photo.on.rectangle"
        case .edited: "slider.horizontal.3"
        case .unedited: "camera"
        case .posted: "paperplane.fill"
        case .unposted: "paperplane"
        case .noted: "text.quote"
        }
    }
}

/// Which photos of the grid to show. All of it must fit.
private struct PhotoFilter: Equatable {
    enum Kind: String, CaseIterable {
        case all = "Photos and videos", photos = "Photos", raw = "RAW", videos = "Videos"
    }

    /// As the photo is now, so after a crop. A square is neither.
    enum Direction: String, CaseIterable {
        case tall = "Tall", wide = "Wide"

        func contains(_ asset: PHAsset) -> Bool {
            Ratio(of: asset) != .square && (asset.pixelWidth > asset.pixelHeight) == (self == .wide)
        }
    }

    /// The same for tall and wide ones, so 16:9 is also 9:16.
    enum Ratio: Double, CaseIterable {
        case square = 1, fiveToFour = 1.25, fourToThree = 1.3333, threeToTwo = 1.5, sixteenToNine = 1.7778, other = 0

        var name: String {
            switch self {
            case .square: "1:1"
            case .fiveToFour: "5:4"
            case .fourToThree: "4:3"
            case .threeToTwo: "3:2"
            case .sixteenToNine: "16:9"
            case .other: "Other".translated
            }
        }

        init(of asset: PHAsset) {
            let (long, short) = (Double(max(asset.pixelWidth, asset.pixelHeight)), Double(max(1, min(asset.pixelWidth, asset.pixelHeight))))
            // A crop can be a few pixels off, and so are some cameras.
            self = Self.allCases.first { abs(long / short / $0.rawValue - 1) < 0.015 } ?? .other
        }
    }

    enum Time: Hashable {
        case week, month, year(Int)

        var name: String {
            switch self {
            case .week: String(localized: "Last 7 days")
            case .month: String(localized: "Last 30 days")
            case .year(let year): String(year)
            }
        }

        func contains(_ date: Date?) -> Bool {
            guard let date else { return false }
            let calendar = Calendar.current
            func since(_ days: Int) -> Bool { calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: .now)).map { date >= $0 } ?? false }
            return switch self {
            // Today counts as one of them.
            case .week: since(6)
            case .month: since(29)
            case .year(let year): calendar.component(.year, from: date) == year
            }
        }
    }

    var shown = Shown.all
    var kind = Kind.all
    // Several of one kind add up, and an empty one leaves everything in.
    var cameras: Set<String> = []
    var lenses: Set<String> = []
    var ranges: [ExposureNumber: ClosedRange<Double>] = [:]
    var hasFlash: Bool?
    var directions: Set<Direction> = []
    var ratios: Set<Ratio> = []
    var times: Set<Time> = []
    var looks: Set<String> = []

    var isOn: Bool { self != PhotoFilter() }
    /// Whether the photos' files have to be read for it.
    var readsFiles: Bool { !(lenses.isEmpty && ranges.isEmpty && hasFlash == nil) }

    func takes(_ exposure: PhotoLibrary.Exposure?) -> Bool {
        guard readsFiles else { return true }
        guard let exposure else { return false }
        return (lenses.isEmpty || lenses.contains(exposure.lens)) && (hasFlash == nil || hasFlash == exposure.hasFlash)
            && ranges.allSatisfy { number, range in number.value(of: exposure).map(range.contains) == true }
    }

    /// The name of everything that is chosen, with what takes it away.
    var parts: [(name: String, remove: (inout PhotoFilter) -> Void)] {
        var parts: [(name: String, remove: (inout PhotoFilter) -> Void)] = []
        if shown != .all { parts.append((shown.rawValue.translated, { $0.shown = .all })) }
        if kind != .all { parts.append((kind.rawValue.translated, { $0.kind = .all })) }
        for direction in Direction.allCases where directions.contains(direction) {
            parts.append((direction.rawValue.translated, { $0.directions.remove(direction) }))
        }
        for ratio in Ratio.allCases where ratios.contains(ratio) { parts.append((ratio.name, { $0.ratios.remove(ratio) })) }
        for camera in cameras.sorted() { parts.append((camera.translated, { $0.cameras.remove(camera) })) }
        for lens in lenses.sorted() { parts.append((lens, { $0.lenses.remove(lens) })) }
        for number in ExposureNumber.allCases { if let range = ranges[number] { parts.append((number.name(range), { $0.ranges[number] = nil })) } }
        if let hasFlash { parts.append((hasFlash ? String(localized: "With flash") : String(localized: "No flash"), { $0.hasFlash = nil })) }
        for time in times.sorted(by: { $0.name < $1.name }) { parts.append((time.name, { $0.times.remove(time) })) }
        for look in looks.sorted() { parts.append((look.translated, { $0.looks.remove(look) })) }
        return parts
    }
}

/// What is filtered by, above the photos. A tap removes it.
private struct FilterChips: View {
    @Binding var filter: PhotoFilter

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(filter.parts, id: \.name) { part in
                    Button { withAnimation(.snappy) { part.remove(&filter) } } label: {
                        HStack(spacing: 6) {
                            Text(part.name).lineLimit(1)
                            Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(.fill.tertiary, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove filter: \(part.name)")
                }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
    }
}

/// All filters on one sheet, with the photos above. A menu would close after every choice.
private struct FilterScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryModel.self) private var library
    @Environment(EditLog.self) private var edits
    @Binding var filter: PhotoFilter
    /// The photos of one camera have no other.
    let hasCameras: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    row("Type") {
                        ForEach(PhotoFilter.Kind.allCases.filter { $0 != .all }, id: \.self) { kind in
                            chip(kind.rawValue.translated, isOn: filter.kind == kind) { filter.kind = filter.kind == kind ? .all : kind }
                        }
                    }
                    row("Shape") {
                        chips(PhotoFilter.Direction.allCases, $filter.directions) { $0.rawValue.translated }
                        Divider().frame(height: 20)
                        chips(PhotoFilter.Ratio.allCases, $filter.ratios, name: \.name)
                    }
                    if hasCameras, library.cameras.count > 1 { row("Camera") { chips(library.cameras.map(\.name), $filter.cameras, name: \.translated) } }
                    if !library.lenses.isEmpty { row("Lens") { chips(library.lenses, $filter.lenses) { $0 } } }
                    ForEach(ExposureNumber.allCases, id: \.self) { number in
                        // Only what there are photos of, so no stop is empty.
                        let stops = Set(library.exposures.compactMap(number.value(of:))).sorted()
                        if stops.count > 1 { RangeSlider(number: number, stops: stops, range: $filter.ranges[number]).padding(.horizontal, 20) }
                    }
                    if filter.hasFlash != nil || Set(library.exposures.compactMap(\.hasFlash)).count > 1 {
                        row("Flash") {
                            chip(String(localized: "With flash"), isOn: filter.hasFlash == true) { filter.hasFlash = filter.hasFlash == true ? nil : true }
                            chip(String(localized: "No flash"), isOn: filter.hasFlash == false) { filter.hasFlash = filter.hasFlash == false ? nil : false }
                        }
                    }
                    if !library.years.isEmpty { row("Date") { chips([.week, .month] + library.years.map(PhotoFilter.Time.year), $filter.times, name: \.name) } }
                    if !edits.looks.isEmpty { row("Look") { chips(edits.looks, $filter.looks, name: \.translated) } }
                }
                .padding(.vertical)
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { withAnimation(.snappy) { filter = PhotoFilter() } }.disabled(!filter.isOn)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done", role: .close) { dismiss() } }
            }
        }
        .sensoryFeedback(.selection, trigger: filter)
        .presentationDetents([.medium, .large])
        // Otherwise scrolling makes it larger first, and covers the photos.
        .presentationContentInteraction(.scrolls)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationBackground(.thickMaterial)
    }

    private func row(_ title: LocalizedStringKey, @ViewBuilder chips: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.medium)).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { HStack(spacing: 8) { chips() }.padding(.horizontal, 20) }.scrollIndicators(.hidden)
        }
    }

    private func chips<Item: Hashable>(_ items: [Item], _ chosen: Binding<Set<Item>>, name: @escaping (Item) -> String) -> some View {
        ForEach(items, id: \.self) { item in
            chip(name(item), isOn: chosen.wrappedValue.contains(item)) {
                if chosen.wrappedValue.remove(item) == nil { chosen.wrappedValue.insert(item) }
            }
        }
    }

    private func chip(_ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Text(name).lineLimit(1)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A grid of photos from Apple Photos, with selecting and sorting into albums.
private struct AlbumPhotos<Header: View>: View {
    @Environment(LibraryModel.self) private var library
    let title: String
    let album: AlbumInfo
    let isDownloads: Bool
    /// Shows only the photos it took. Nil shows all.
    var camera: String?
    /// Adds photos from the iPhone. Nil hides its button.
    var pick: (() -> Void)?
    /// The header has every album within reach, since its row can't scroll during a drag.
    var showsAllAlbums = false
    var options: Binding<AlbumOptions>?
    @Binding var isSelecting: Bool
    @ViewBuilder let header: Header
    @AppStorage("grouping") private var chosenGrouping = Grouping.day
    @State private var groups: [PhotoGroup] = []
    @State private var selection: Set<String> = []
    @State private var opened: OpenedPhoto?
    /// A copy just saved, to open once it is in the list.
    @State private var opensNext: String?
    @State private var sharing: SharedPhotos?
    @State private var filter = PhotoFilter()
    @State private var isFiltering = false
    @State private var isAdding = false
    @State private var isPosting = false
    @State private var isWriting = false
    @State private var sent: LinkOffer.Sent?
    @State private var linking: LinkOffer.Sent?
    @State private var versionBefore = 0
    @State private var editing: EditedPhotos?
    @State private var wanted: ProRequest?
    @Environment(ProStore.self) private var pro
    @State private var editsNext: PHAsset?
    @Environment(LookStore.self) private var looks
    @State private var isBackingUp = false
    @State private var isRestoring = false
    @Environment(PhotoLog.self) private var log
    @Environment(EditLog.self) private var edits
    @Environment(EditClipboard.self) private var clipboard
    @State private var batch = BatchEdit()
    @AppStorage(PhotosPerRow.key) private var perRow = PhotosPerRow.usual
    @State private var touch = GridTouch()
    @State private var isScrolled = false
    /// Photos dropped on "New album", which needs a name first.
    @State private var unnamed: [String] = []
    @State private var isNamingAlbum = false
    @State private var albumName = ""
    @Namespace private var zoom

    private struct OpenedPhoto: Identifiable, Hashable { let id: String; var edits = false }
    /// The first one is on screen, and the others get the same edit.
    private struct EditedPhotos: Identifiable {
        let id = UUID()
        let assets: [PHAsset]
    }
    private struct SharedPhotos: Identifiable {
        let id = UUID()
        let assets: [PHAsset]
        var editable: PHAsset? { assets.count == 1 && assets[0].mediaType == .image ? assets[0] : nil }
    }

    private struct PhotoGroup: Identifiable {
        let id: String
        var assets: [PHAsset]
    }

    /// The photos of one camera go by day instead, or its name would show twice.
    private var grouping: Grouping { camera != nil && chosenGrouping == .camera ? .day : chosenGrouping }

    private struct Contents: Equatable {
        let version: Int
        let grouping: Grouping
        let filter: PhotoFilter
        let log: Int
    }

    /// An open photo stays in the list until it's closed, even when it was just posted.
    private var contents: Contents {
        Contents(version: library.version, grouping: grouping, filter: filter, log: filter.shown.readsLog && opened == nil ? log.version : 0)
    }

    /// The tab itself, not an album or the photos of a camera.
    private var isLibrary: Bool { isDownloads && camera == nil }

    /// In the order shown, so that swiping follows the grid.
    private var assets: [PHAsset] { groups.flatMap(\.assets) }

    private var grid: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 12) {
                    if isLibrary { PageTitle(title: title).padding(.horizontal) }
                    header
                    if filter.isOn { FilterChips(filter: $filter) }
                }
                .id("top")
                .allowsHitTesting(!isFiltering)
                PhotoGrid(
                    groups: groups.map { GridGroup(id: $0.id, title: grouping == .none ? nil : $0.id, items: $0.assets) },
                    touch: touch, name: \.localIdentifier,
                    // Without groups there is still the month.
                    label: { group, asset in group.title ?? asset.creationDate?.formatted(.dateTime.month(.wide).year()) },
                    selection: isSelecting ? $selection : nil,
                    image: { AssetTile.known($0) }, load: { await AssetTile.small($0) }
                ) { asset in
                    Button { tap(asset.localIdentifier) } label: {
                        tile(asset).matchedTransitionSource(id: asset.localIdentifier, in: zoom)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { photoMenu(asset) } preview: { AssetPeek(asset: asset) }
                    .onDrag { library.drag(dragged(with: asset), holding: asset) } preview: {
                        DragPreview(asset: asset, count: dragged(with: asset).count)
                    }
                    // iOS keeps the first menu it was given, so selecting needs a new one.
                    .id("\(asset.localIdentifier) \(isSelecting) \(isChosen(asset)) \(library.drags)")
                }
                .id("photos")
                // They only scroll below the open filters, and open nothing there.
                .allowsHitTesting(!isFiltering)
                if groups.isEmpty {
                    ContentUnavailableView {
                        Label("No photos", systemImage: "photo")
                    } description: {
                        Text(filter.isOn ? "Nothing here fits all of these filters." : isDownloads ? "Download some from a camera." : "In Library, tap Select to add photos to this album.")
                    } actions: {
                        if let pick, !filter.isOn { AddIPhonePhotos(action: pick) }
                    }
                }
            }
            .leadingTitle(title, isOn: isLibrary && !isSelecting)
            // Room to move the photos up, where they show above the filters.
            .contentMargins(.bottom, isFiltering ? 700 : 0, for: .scrollContent)
            .onChange(of: isFiltering) { withAnimation { scroll.scrollTo(isFiltering ? "photos" : "top", anchor: .top) } }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 40 } action: { _, new in isScrolled = new }
            .pinchesPhotos(touch)
            .noticesDraggedPhotos()
            .onChange(of: library.restarts) {
                guard library.tab == .library else { return }
                opened = nil
                withAnimation { scroll.scrollTo("top", anchor: .top) }
            }
        }
    }

    private func isChosen(_ asset: PHAsset) -> Bool { isSelecting && selection.contains(asset.localIdentifier) }

    /// Holding a chosen photo takes the other chosen ones along.
    private func dragged(with asset: PHAsset) -> [String] {
        isChosen(asset) ? selected.map(\.localIdentifier) : [asset.localIdentifier]
    }

    @ViewBuilder private var bottomBar: some View {
        // At the top, photos go straight onto the albums there.
        if library.dragged?.isMoving == true, isScrolled || !showsAllAlbums {
            AlbumShelf(current: album.id, create: { (unnamed, isNamingAlbum) = ($0, true) }, added: finish)
        } else if let progress = batch.progress {
            WorkProgress(
                title: "Editing \(min(progress.done + 1, progress.count)) of \(progress.count)", stopTitle: "Stop editing",
                done: progress.done, count: progress.count, stop: batch.cancel
            )
        } else if let notice = library.notice {
            NoticeBar(notice: notice)
        } else if let sent, !isSelecting {
            LinkOffer(sent: sent) { linking = sent } close: { self.sent = nil }
        }
    }

    private func createAlbum() {
        let name = albumName.trimmingCharacters(in: .whitespaces)
        albumName = ""
        guard !name.isEmpty else { return }
        library.change { [photos = unnamed] in try await PhotoLibrary.add(photos, to: PhotoLibrary.createAlbum(name)) }
        finish()
    }

    private var screen: some View {
        grid
            .navigationTitle(isSelecting ? String(localized: "\(selection.count) selected") : title)
            .toolbarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(isSelecting)
            .sensoryFeedback(.selection, trigger: selection) { _, _ in isSelecting }
            .sensoryFeedback(.success, trigger: clipboard.edit)
            .toolbarVisibility(isSelecting ? .hidden : .automatic, for: .tabBar)
            .toolbar {
                if isSelecting { selectionBar } else { browsingBar }
            }
            .safeAreaBar(edge: .bottom) { bottomBar }
            .animation(.snappy, value: library.dragged?.isMoving)
            .animation(.snappy, value: library.notice?.id)
            .animation(.snappy, value: sent)
            .animation(.snappy, value: batch.progress?.count)
            .alert("Edit", isPresented: Binding { batch.message != nil } set: { _ in batch.message = nil }) {
                Button("OK") {}
            } message: {
                Text(batch.message ?? "")
            }
            .navigationDestination(item: $opened) { photo in
                AssetViewer(assets: assets, start: photo.id, edits: photo.edits, album: album.id).navigationTransition(.zoom(sourceID: photo.id, in: zoom))
            }
    }

    // In three parts, since the compiler gives up on one this long.
    var body: some View {
        screen
            .sheet(item: $sharing, onDismiss: editNext) { photos in
                ShareScreen(assets: photos.assets, edit: photos.editable.map { asset in { editsNext = asset } }, shared: {
                    sent = $0
                    finish()
                })
            }
            .proSheet($wanted)
            .fullScreenCover(item: $editing) { photo in
                if photo.assets.count > 1 {
                    EditorScreen(assets: photo.assets, looks: looks, log: edits) { many in
                        batch.apply(many, to: photo.assets, looks: looks, log: edits, library: library)
                        finish()
                    }
                } else {
                    EditorScreen(asset: photo.assets[0], looks: looks, log: edits) { copy in
                        opensNext = copy
                        library.reload()
                        finish()
                    }
                }
            }
            .sheet(isPresented: $isFiltering) { FilterScreen(filter: $filter, hasCameras: camera == nil) }
            .sheet(isPresented: $isAdding) { AlbumPicker(count: selection.count, current: album.id, picked: add) }
            .sheet(isPresented: $isPosting, onDismiss: finishIfSaved) { PostScreen(photos: selected.map(\.localIdentifier)) }
            .sheet(isPresented: $isWriting, onDismiss: finishIfSaved) { if let photo = selection.first { NoteScreen(photo: photo) } }
            .sheet(item: $linking, onDismiss: { sent = nil }) { PostScreen(photos: $0.photos, post: $0.post) }
            .fileExporter(isPresented: $isBackingUp, document: log.backup, contentType: .json, defaultFilename: "Sunpier posts and notes") { _ in }
            .fileImporter(isPresented: $isRestoring, allowedContentTypes: [.json]) { if case .success(let file) = $0 { log.restore(from: file) } }
            .task(id: contents) { await load() }
            .nameAlert(
                "New album", isPresented: $isNamingAlbum, name: $albumName, button: "Create", cancel: { albumName = "" }, action: createAlbum
            )
    }

    private func load() async {
        // A filter could hide the photo to open. Without it, this runs again.
        if isLibrary, library.opens != nil, filter.isOn { return filter = PhotoFilter() }
        var all = PhotoLibrary.assets(in: album.id)
        let cameras = grouping == .camera || camera != nil || !filter.cameras.isEmpty ? await PhotoLibrary.cameras(of: all.map(\.localIdentifier)) : [:]
        let exposures = filter.readsFiles ? await PhotoLibrary.exposures(of: all.map(\.localIdentifier)) : [:]
        let raws = filter.kind == .raw ? await PhotoLibrary.raws(in: all.map(\.localIdentifier)) : []
        guard !Task.isCancelled else { return }
        switch filter.kind {
        case .all: break
        case .photos: all.removeAll { $0.mediaType != .image }
        case .raw: all.removeAll { !raws.contains($0.localIdentifier) }
        case .videos: all.removeAll { $0.mediaType != .video }
        }
        if !filter.cameras.isEmpty { all.removeAll { cameras[$0.localIdentifier].map(filter.cameras.contains) != true } }
        all.removeAll { !filter.takes(exposures[$0.localIdentifier]) }
        if !filter.directions.isEmpty { all.removeAll { photo in !filter.directions.contains { $0.contains(photo) } } }
        if !filter.ratios.isEmpty { all.removeAll { !filter.ratios.contains(PhotoFilter.Ratio(of: $0)) } }
        if !filter.times.isEmpty { all.removeAll { photo in !filter.times.contains { $0.contains(photo.creationDate) } } }
        if !filter.looks.isEmpty { all.removeAll { edits.look(of: $0).map(filter.looks.contains) != true } }
        switch filter.shown {
        case .all: break
        case .edited: all.removeAll { edits.text(for: $0) == nil }
        case .unedited: all.removeAll { edits.text(for: $0) != nil }
        case .posted: all.removeAll { log.posts(of: $0.localIdentifier).isEmpty }
        case .unposted: all.removeAll { !log.posts(of: $0.localIdentifier).isEmpty }
        case .noted: all.removeAll { log.note(for: $0.localIdentifier) == nil }
        }
        if let camera { all.removeAll { cameras[$0.localIdentifier] != camera } }
        var groups: [PhotoGroup] = []
        for asset in all {
            let title = title(of: asset, cameras)
            if let index = groups.lastIndex(where: { $0.id == title }) {
                groups[index].assets.append(asset)
            } else {
                groups.append(PhotoGroup(id: title, assets: [asset]))
            }
        }
        self.groups = groups
        if let copy = opensNext, all.contains(where: { $0.localIdentifier == copy }) {
            opensNext = nil
            opened = OpenedPhoto(id: copy)
        }
        if isLibrary, let new = library.opens {
            library.opens = nil
            if all.contains(where: { $0.localIdentifier == new }) { opened = OpenedPhoto(id: new, edits: library.opensEditor) }
        }
    }

    private func title(of asset: PHAsset, _ cameras: [String: String]) -> String {
        switch grouping {
        case .day: asset.creationDate.map(dayTitle) ?? String(localized: "No date")
        case .month: asset.creationDate?.formatted(.dateTime.month(.wide).year()) ?? String(localized: "No date")
        case .camera: (cameras[asset.localIdentifier] ?? "Other cameras").translated
        case .none: ""
        }
    }

    private func tap(_ id: String) {
        if touch.ignoresTaps { return }
        if !isSelecting { opened = OpenedPhoto(id: id) } else if selection.remove(id) == nil { selection.insert(id) }
    }

    private func tile(_ asset: PHAsset) -> some View {
        let isSelected = isSelecting && selection.contains(asset.localIdentifier)
        let isPosted = !log.posts(of: asset.localIdentifier).isEmpty
        let hasNote = log.note(for: asset.localIdentifier) != nil
        let isEdited = edits.text(for: asset) != nil
        return AssetTile(asset: asset, side: perRow == 2 ? 600 : 400)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if isEdited { Image(systemName: "slider.horizontal.below.square.filled.and.square") }
                    if isPosted { Image(systemName: "paperplane.fill") }
                    if hasNote { Image(systemName: "text.quote") }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.black.opacity(0.55), in: .capsule)
                .padding(5)
                .opacity(isEdited || isPosted || hasNote ? 1 : 0)
            }
            .ticked(isSelected)
            .accessibilityElement()
            .accessibilityLabel(label(of: asset, isEdited: isEdited, isPosted: isPosted, hasNote: hasNote))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Such as "Photo, 1 May 2026 at 10:00, edited".
    private func label(of asset: PHAsset, isEdited: Bool, isPosted: Bool, hasNote: Bool) -> String {
        var parts = [(asset.mediaType == .video ? "Video" : "Photo").translated, asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? ""]
        if isEdited { parts.append(String(localized: "edited")) }
        if isPosted { parts.append(String(localized: "posted")) }
        if hasNote { parts.append(String(localized: "with a note")) }
        return parts.joined(separator: ", ")
    }

    private var selected: [PHAsset] { assets.filter { selection.contains($0.localIdentifier) } }

    @ToolbarContentBuilder private var browsingBar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if !groups.isEmpty {
                Button {
                    withAnimation {
                        selection = []
                        isSelecting = true
                    }
                } label: {
                    NamedLabel(name: "Select", symbol: "checkmark.circle")
                }
                .disabled(isFiltering)
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            if let options {
                // One button for both, since a third one would cut the album's name off.
                Menu("Album options", systemImage: !filter.isOn ? "ellipsis" : "ellipsis.circle.fill") {
                    Menu("Filter and group", systemImage: "line.3.horizontal.decrease") { filters }
                    AlbumButtons(album: album, options: options)
                }
                .disabled(isFiltering)
            } else if !groups.isEmpty || filter.isOn {
                Menu("Filter and group", systemImage: !filter.isOn ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") {
                    filters
                    Menu("Posts and notes", systemImage: "externaldrive") {
                        Button("Save a backup", systemImage: "square.and.arrow.up") { isBackingUp = true }
                            .disabled(log.records.isEmpty)
                        Button("Restore a backup", systemImage: "square.and.arrow.down") { isRestoring = true }
                    }
                }
                .disabled(isFiltering)
            }
        }
        // In the same corner as on the Cameras screen.
        if let pick {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { Button("Add iPhone photos", systemImage: "plus", action: pick).disabled(isFiltering) }
        }
    }

    @ViewBuilder private var filters: some View {
        if filter.isOn { Button("Clear filters", systemImage: "xmark.circle") { filter = PhotoFilter() } }
        Picker("Show", selection: $filter.shown) {
            ForEach(Shown.allCases, id: \.self) { Label($0.rawValue.translated, systemImage: $0.symbol) }
        }
        Button("More filters", systemImage: "slider.horizontal.3") { isFiltering = true }
        Picker("Group by", selection: Binding { grouping } set: { chosenGrouping = $0 }) {
            ForEach(Grouping.allCases.filter { camera == nil || $0 != .camera }, id: \.self) { Text($0.rawValue.translated) }
        }
        PerRowPicker()
    }

    /// After a long press. While selecting, it's for a closer look, as in a camera's gallery.
    @ViewBuilder private func photoMenu(_ asset: PHAsset) -> some View {
        let id = asset.localIdentifier
        if isChosen(asset) {
            // Holding a chosen one is for dragging. A menu would open between the photo and the albums, and catch the finger.
        } else if isSelecting {
            SelectButton(id: id, noun: (asset.mediaType == .video ? "video" : "photo").translated, selection: $selection)
        } else {
            Button("Share", systemImage: "square.and.arrow.up") { sharing = SharedPhotos(assets: [asset]) }
            if asset.mediaType == .image {
                Button("Edit", systemImage: "slider.horizontal.3") { editing = EditedPhotos(assets: [asset]) }
                if edits.text(for: asset) != nil {
                    Button("Copy edit", systemImage: "doc.on.doc") { batch.copy(from: asset, to: clipboard) }
                }
                if let edit = clipboard.edit, batch.progress == nil {
                    Button("Paste edit", systemImage: "doc.on.clipboard") { paste(edit, onto: [asset]) }
                }
            }
            // These work on the selection, which is this one here.
            Button("Add to album", systemImage: "rectangle.stack.badge.plus") { (selection, isAdding) = ([id], true) }
            Button("Add post", systemImage: "link") { (selection, isPosting) = ([id], true) }
            Button(log.note(for: id) == nil ? "Write a note" : "Edit note", systemImage: "square.and.pencil") { (selection, isWriting) = ([id], true) }
            Divider()
            Button(removeTitle, systemImage: "rectangle.stack.badge.minus") {
                selection = [id]
                removeSelected()
            }
            Button("Delete from iPhone", systemImage: "trash", role: .destructive) {
                selection = [id]
                deleteSelected()
            }
        }
    }

    private func needsPro(_ photos: [PHAsset]) -> Bool { photos.count > 1 && pro.isLocked }

    /// Changing several photos at once is part of Pro.
    private func changing(_ photos: [PHAsset], _ change: @escaping @MainActor () -> Void) {
        if needsPro(photos) { wanted = ProRequest(then: change) } else { change() }
    }

    private func paste(_ edit: PhotoEdit, onto photos: [PHAsset]) {
        batch.paste(edit, onto: photos, looks: looks, log: edits, library: library)
    }

    /// The editor can only open once Share is gone.
    private func editNext() {
        if let asset = editsNext { editing = EditedPhotos(assets: [asset]) }
        editsNext = nil
    }

    private var removeTitle: String { isDownloads ? String(localized: "Remove from \(appName)") : String(localized: "Remove from album") }

    private func removeSelected() {
        act { [library, album = isDownloads ? nil : album.id] photos in try await library.remove(photos, from: album) }
    }

    /// In the same places as below an open photo.
    @ToolbarContentBuilder private var selectionBar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Cancel", systemImage: "xmark", role: .cancel, action: finish)
        }
        ToolbarItem(placement: .topBarTrailing) {
            let isAll = selection.count == assets.count
            Button(isAll ? "None" : "All") { selection = isAll ? [] : Set(assets.map(\.localIdentifier)) }
        }
        ToolbarItem(placement: .bottomBar) {
            Button("Share", systemImage: "square.and.arrow.up") { sharing = SharedPhotos(assets: selected) }.disabled(selection.isEmpty)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            let photos = selected.filter { $0.mediaType == .image }
            ProButton(name: "Edit", symbol: "slider.horizontal.3", needsPro: needsPro(photos)) {
                changing(photos) { editing = EditedPhotos(assets: photos) }
            }
                .disabled(photos.isEmpty || photos.count > 1 && !ProStore.isIncluded || batch.progress != nil)
            Button("Add to album", systemImage: "rectangle.stack.badge.plus") { isAdding = true }.disabled(selection.isEmpty)
            Menu("More", systemImage: "ellipsis") {
                if selection.count == 1, let photo = selected.first, edits.text(for: photo) != nil {
                    Button("Copy edit", systemImage: "doc.on.doc") {
                        batch.copy(from: photo, to: clipboard)
                        finish()
                    }
                }
                Button {
                    guard let edit = clipboard.edit else { return }
                    // The photos stay chosen when the Pro sheet is closed again.
                    changing(photos) {
                        paste(edit, onto: photos)
                        finish()
                    }
                } label: {
                    Label { Text("Paste edit") } icon: { needsPro(photos) ? ProBadge.picture : Image(systemName: "doc.on.clipboard") }
                }
                .disabled(clipboard.edit == nil || photos.isEmpty || photos.count > 1 && !ProStore.isIncluded || batch.progress != nil)
                Divider()
                Button("Add post", systemImage: "link") { (versionBefore, isPosting) = (log.version, true) }
                if selection.count == 1 { Button("Write a note", systemImage: "square.and.pencil") { (versionBefore, isWriting) = (log.version, true) } }
            }
            .disabled(selection.isEmpty)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Group {
                // Photos that were on the iPhone before get the choice too, since these are no copies.
                if isDownloads, PhotoLibrary.fromIPhone.isDisjoint(with: selection) {
                    Button("Delete", systemImage: "trash", action: deleteSelected)
                } else {
                    Menu("Remove or delete", systemImage: "trash") {
                        Button(removeTitle, systemImage: "rectangle.stack.badge.minus", action: removeSelected)
                        Button("Delete from iPhone", systemImage: "trash", role: .destructive, action: deleteSelected)
                    }
                }
            }
            .disabled(selection.isEmpty)
        }
    }

    private func finish() {
        withAnimation {
            isSelecting = false
            selection = []
        }
    }

    /// Closing without saving keeps the selection.
    private func finishIfSaved() {
        if !isSelecting || log.version != versionBefore { finish() }
    }

    private func add(to choice: AlbumPicker.Choice) {
        switch choice {
        case .album(let id): act { try await PhotoLibrary.add($0, to: id) }
        case .new(let title): act { try await PhotoLibrary.add($0, to: PhotoLibrary.createAlbum(title)) }
        }
    }

    private func deleteSelected() {
        let photos = Array(selection)
        Task {
            do {
                guard try await PhotoLibrary.deletePhotos(photos) else { return }
                finish()
            } catch {
                library.problem = error.localizedDescription
            }
        }
    }

    private func act(_ work: @escaping @Sendable ([String]) async throws -> Void) {
        let photos = Array(selection)
        library.change { try await work(photos) }
        finish()
    }
}

/// The photo as it pops up after a long press.
/// Reads the selection itself, so an open menu never shows an old one.
private struct SelectButton: View {
    let id: String
    let noun: String
    @Binding var selection: Set<String>

    var body: some View {
        let isSelected = selection.contains(id)
        Button(isSelected ? "Deselect \(noun)" : "Select \(noun)", systemImage: isSelected ? "circle" : "checkmark.circle") {
            if selection.remove(id) == nil { selection.insert(id) }
        }
    }
}

private struct AssetPeek: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        // The shape has to be right from the start, since the popup keeps its first size.
        let (width, height) = (CGFloat(max(1, asset.pixelWidth)), CGFloat(max(1, asset.pixelHeight)))
        let scale = min(360 / width, 480 / height)
        Color(.secondarySystemBackground)
            .frame(width: width * scale, height: height * scale)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .task {
                for await next in PhotoLibrary.images(for: asset, size: CGSize(width: 1100, height: 1500), fill: false) { image = next }
            }
    }
}

struct AssetTile: View {
    let asset: PHAsset
    var showsLength = true
    /// In pixels. Large tiles need more.
    var side = 400.0
    @State private var image: UIImage?
    /// Lets a tile that is made again show its photo right away, without a gray flash.
    private static let recent = NSCache<NSString, UIImage>()

    /// An edit changes the date, which gets the new picture.
    private static func key(_ asset: PHAsset, _ side: Double) -> NSString {
        "\(asset.localIdentifier) \(asset.modificationDate?.description ?? "") \(side)" as NSString
    }

    /// The picture of the photo in any size that was shown lately, best the one asked for.
    static func known(_ asset: PHAsset, side: Double = 400) -> UIImage? {
        for size in [side, 600, 400, 200] { if let image = recent.object(forKey: key(asset, size)) { return image } }
        return nil
    }

    /// Enough for a photo that is on screen for a moment.
    static func small(_ asset: PHAsset) async -> UIImage? {
        var image: UIImage?
        for await next in PhotoLibrary.images(for: asset, size: CGSize(width: 200, height: 200), fill: true) { image = next }
        if let image { recent.setObject(image, forKey: key(asset, 200)) }
        return image
    }

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay { if let image = image ?? Self.known(asset, side: side) { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .overlay(alignment: .topLeading) {
                if asset.mediaType == .video, showsLength {
                    VideoBadge(text: Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
                }
            }
            .contentShape(.rect)
            .task(id: Self.key(asset, side)) {
                // The first picture that comes is a blurry one.
                let before = Self.known(asset, side: side)?.size.width ?? 0
                for await next in PhotoLibrary.images(for: asset, size: CGSize(width: side, height: side), fill: true) {
                    guard next.size.width >= before else { continue }
                    image = next
                    Self.recent.setObject(next, forKey: Self.key(asset, side))
                }
            }
    }
}

private struct AssetViewer: View {
    /// As it was in the grid, which can stop updating while a photo covers it.
    private let listed: [PHAsset]
    private let album: String
    /// Photos deleted or removed here.
    @State private var gone: Set<String> = []
    /// Copies saved here, each with the photo it was made from.
    @State private var copies: [(copy: PHAsset, original: String)] = []
    @State private var current: String?
    @State private var details: (photo: String, found: ShotDetails?)?
    @State private var showsInfo = false
    @State private var isSharing = false
    @State private var editing: EditedPhoto?
    @State private var editsNext = false
    /// True until the editor opened by itself.
    @State private var startsEditing: Bool
    @State private var sent: LinkOffer.Sent?
    @State private var linking: LinkOffer.Sent?
    @Environment(LookStore.self) private var looks
    @Environment(EditLog.self) private var edits
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    private struct EditedPhoto: Identifiable { let asset: PHAsset; var id: String { asset.localIdentifier } }

    init(assets: [PHAsset], start: String, edits: Bool, album: String) {
        listed = assets
        _startsEditing = State(initialValue: edits)
        self.album = album
        _current = State(initialValue: start)
    }

    private var assets: [PHAsset] {
        var all = listed.filter { !gone.contains($0.localIdentifier) }
        for (copy, original) in copies where !gone.contains(copy.localIdentifier) && !all.contains(where: { $0.localIdentifier == copy.localIdentifier }) {
            let place = all.firstIndex { $0.localIdentifier == original } ?? 0
            all.insert(copy, at: place)
        }
        return all
    }

    private var asset: PHAsset? { assets.first { $0.localIdentifier == current } }

    /// The editor can only open once Share is gone.
    private func editNext() {
        guard editsNext else { return }
        editsNext = false
        if let asset { editing = EditedPhoto(asset: asset) }
    }

    var body: some View {
        // Read here and not in the closure, which on iOS 27 isn't drawn again when they arrive.
        let found = details?.photo == current ? details?.found : nil
        PagedPhotos(ids: assets.map(\.localIdentifier), current: $current, showsDetails: $showsInfo) { id in
            if let asset = assets.first(where: { $0.localIdentifier == id }) { AssetPage(asset: asset) }
        } details: {
            if let asset {
                PhotoDetails(photo: asset.localIdentifier, file: rows(of: PhotoLibrary.latest([asset])[0]), details: found)
            }
        }
        .navigationTitle(asset?.creationDate?.formatted(.dateTime.day().month()) ?? "")
        .navigationSubtitle(asset?.creationDate?.formatted(.dateTime.hour().minute()) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // In the same places as in Apple Photos.
            ToolbarItem(placement: .bottomBar) {
                Button("Share", systemImage: "square.and.arrow.up") { isSharing = true }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Photo details", systemImage: "info.circle") { showsInfo.toggle() }
                if let asset, asset.mediaType == .image {
                    Button("Edit", systemImage: "slider.horizontal.3") { editing = EditedPhoto(asset: asset) }
                }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                if let current, PhotoLibrary.fromIPhone.contains(current) {
                    Menu("Remove or delete", systemImage: "trash") {
                        Button("Remove from \(appName)", systemImage: "rectangle.stack.badge.minus") {
                            leave { [library] in try await library.remove([$0], from: nil); return true }
                        }
                        Button("Delete from iPhone", systemImage: "trash", role: .destructive, action: delete)
                    }
                } else {
                    Button("Delete", systemImage: "trash", action: delete)
                }
            }
        }
        .modifier(PhotoOptions(photo: current, album: album))
        .onAppear { library.isPhotoOpen = true }
        .onDisappear { library.isPhotoOpen = false }
        .overlay(alignment: .bottom) {
            if let notice = library.notice {
                NoticeBar(notice: notice)
            } else if let sent, sent.photos.first == current {
                LinkOffer(sent: sent) { linking = sent } close: { self.sent = nil }
            }
        }
        .animation(.snappy, value: library.notice?.id)
        .animation(.snappy, value: sent)
        // Photos that were only removed from here come back.
        .onChange(of: library.undone) {
            gone = gone.filter { PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject == nil }
        }
        .sheet(isPresented: $isSharing, onDismiss: editNext) {
            if let asset {
                ShareScreen(assets: [asset], edit: asset.mediaType == .image ? { editsNext = true } : nil, shared: { sent = $0 })
            }
        }
        .sheet(item: $linking, onDismiss: { sent = nil }) { PostScreen(photos: $0.photos, post: $0.post) }
        .fullScreenCover(item: $editing) { photo in
            EditorScreen(asset: photo.asset, looks: looks, log: edits) { copy in
                library.reload()
                show(copy, of: photo.id)
            }
        }
        .toolbarVisibility(.hidden, for: .tabBar)
        .task(id: current) {
            guard let current else { return }
            // Kept even when another photo came up meanwhile, since each has its name on it.
            let found = await PhotoLibrary.details(of: current)
            details = (current, found)
        }
        .task {
            guard startsEditing else { return }
            startsEditing = false
            // The photo is still growing from its tile, and iOS drops a screen that opens meanwhile.
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled, let asset, asset.mediaType == .image { editing = EditedPhoto(asset: asset) }
        }
    }

    /// A copy just saved takes the place of the photo it was made from.
    private func show(_ copy: String?, of original: String) {
        guard let copy, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [copy], options: nil).firstObject else { return }
        copies.append((asset, original))
        current = copy
    }

    private func delete() { leave { try await PhotoLibrary.deletePhotos([$0]) } }

    /// Does something that takes the photo away, then shows another one. The work returns false when the answer was no.
    private func leave(_ work: @escaping @Sendable (String) async throws -> Bool) {
        guard let index = assets.firstIndex(where: { $0.localIdentifier == current }) else { return }
        let id = assets[index].localIdentifier
        // The next photo takes its place, or the one before the last.
        let next = assets.indices.contains(index + 1) ? index + 1 : index - 1
        let follower = assets.indices.contains(next) ? assets[next].localIdentifier : nil
        Task {
            do {
                guard try await work(id) else { return }
                guard let follower else { return dismiss() }
                current = follower
                gone.insert(id)
            } catch {
                library.problem = error.localizedDescription
            }
        }
    }

    private func rows(of asset: PHAsset) -> [(name: String, value: String)] {
        var rows = [(name: "Name", value: PhotoLibrary.names(of: asset).joined(separator: "\n"))]
        if let date = asset.creationDate { rows.append(("Taken", date.formatted(date: .long, time: .shortened))) }
        if asset.mediaType == .video {
            rows.append(("Dimensions", "\(asset.pixelWidth) × \(asset.pixelHeight)"))
            rows.append(("Length", Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond))))
        } else {
            rows.append(("Dimensions", sizeText(asset.pixelWidth, asset.pixelHeight)))
        }
        if let text = edits.text(for: asset) { rows.append(("Changes", text)) }
        return rows
    }
}

/// The same as after a long press in the grid, for what the bar at the bottom doesn't have.
private struct PhotoOptions: ViewModifier {
    let photo: String?
    let album: String
    @State private var open: Open?
    @State private var added = 0
    @Environment(LibraryModel.self) private var library
    @Environment(PhotoLog.self) private var log

    /// Keeps the photo it was opened for.
    private struct Open: Identifiable {
        enum Screen { case album, post, note }

        let screen: Screen
        let photo: String
        var id: String { "\(screen) \(photo)" }
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let photo {
                        Menu("Photo options", systemImage: "ellipsis") {
                            Button("Add to album", systemImage: "rectangle.stack.badge.plus") { open = Open(screen: .album, photo: photo) }
                            Button("Add post", systemImage: "link") { open = Open(screen: .post, photo: photo) }
                            Button(log.note(for: photo) == nil ? "Write a note" : "Edit note", systemImage: "square.and.pencil") {
                                open = Open(screen: .note, photo: photo)
                            }
                        }
                    }
                }
            }
            .sheet(item: $open) { open in
                switch open.screen {
                case .album: AlbumPicker(count: 1, current: album) { add(open.photo, to: $0) }
                case .post: PostScreen(photos: [open.photo])
                case .note: NoteScreen(photo: open.photo)
                }
            }
            .sensoryFeedback(.success, trigger: added)
    }

    private func add(_ photo: String, to choice: AlbumPicker.Choice) {
        added += 1
        library.change {
            switch choice {
            case .album(let id): try await PhotoLibrary.add([photo], to: id)
            case .new(let title): try await PhotoLibrary.add([photo], to: PhotoLibrary.createAlbum(title))
            }
        }
    }
}

private struct AssetPage: View {
    @Environment(LibraryModel.self) private var library
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var isPlaying = false

    var body: some View {
        ZoomableImage(image: image)
            .accessibilityLabel(asset.mediaType == .video ? "Video" : "Photo")
            .overlay {
                if image == nil {
                    ProgressView()
                } else if asset.mediaType == .video {
                    Button { isPlaying = true } label: {
                        Image(systemName: "play.fill").font(.largeTitle).frame(width: 60, height: 60)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Play video")
                }
            }
            .modifier(PushedPhoto(photo: image?.size))
            .fullScreenCover(isPresented: $isPlaying) { PlayerScreen(asset: asset) }
            .task(id: library.version) {
                let asset = PhotoLibrary.latest([asset])[0]
                for await next in PhotoLibrary.images(for: asset, size: CGSize(width: 3000, height: 3000), fill: false) {
                    image = next
                }
            }
    }
}

struct PlayerScreen: View {
    @Environment(\.dismiss) private var dismiss
    let asset: PHAsset
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if let player {
                    VideoPlayer(player: player)
                } else if failed {
                    ContentUnavailableView("This video can't be played", systemImage: "video.slash")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", role: .close) { dismiss() } } }
        }
        .alwaysDark()
        .task {
            guard let video = await PhotoLibrary.video(for: asset) else { return failed = true }
            // Without this, the silent switch also mutes videos.
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let player = AVPlayer(playerItem: AVPlayerItem(asset: video.asset))
            self.player = player
            player.play()
        }
        .onDisappear { player?.pause() }
    }
}
