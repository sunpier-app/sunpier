import Photos
import SwiftUI

enum AppTab { case cameras, library }

/// What just happened to photos, and how to take it back.
struct LibraryNotice: Identifiable {
    let id = UUID()
    let text: String
    var undo: (@Sendable () async throws -> Void)?
}

@MainActor @Observable
final class LibraryModel {
    var tab = AppTab.cameras
    private(set) var albums: [AlbumInfo] = []
    private(set) var downloads: AlbumInfo?
    /// From last time until Photos answers, so that the first screen doesn't look new for a moment.
    private(set) var cameras = LibraryModel.known() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(cameras), forKey: Self.camerasKey) }
    }
    /// The names of all lenses, to filter by.
    private(set) var lenses: [String] = []
    /// Every exposure and every year there is a photo of, to filter by.
    private(set) var exposures: Set<PhotoLibrary.Exposure> = []
    private(set) var years: [Int] = []
    private(set) var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    /// Goes up when Photos changes, so that screens read their photos again.
    private(set) var version = 0
    var problem: String?
    /// A photo that was just added, for the Library to open.
    var opens: String?
    /// Whether that photo opens in the editor.
    private(set) var opensEditor = false
    var dragged: DraggedPhotos?
    /// How many drags are over. After one, iOS can open the menu of the dragged photo for whatever is held next, so everything with a menu gets a new one.
    var drags = 0
    var notice: LibraryNotice?
    /// A photo fills the screen, so on a wide display the list of albums makes room.
    var isPhotoOpen = false
    /// Goes up when the open tab is tapped again, which goes back to where it starts.
    private(set) var restarts = 0
    @ObservationIgnored private var observer: ChangeObserver?
    @ObservationIgnored private var cameraSearch: Task<Void, Never>?

    private static let camerasKey = "ownedCameras"

    private static func known() -> [OwnedCamera] {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, let saved = UserDefaults.standard.data(forKey: camerasKey) else { return [] }
        return (try? JSONDecoder().decode([OwnedCamera].self, from: saved)) ?? []
    }

    func start() async {
        if access == .notDetermined { _ = await PhotoLibrary.requestAccess() }
        reload()
    }

    func reload() {
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized else { return }
        // Here and not in start(), since photos can be deleted from the Cameras tab before the Library was ever open.
        if observer == nil {
            observer = ChangeObserver { [weak self] in
                Task { @MainActor in self?.reload() }
            }
        }
        let all = PhotoLibrary.albums()
        downloads = PhotoLibrary.mainAlbum(in: all)
        albums = all.filter { $0.id != downloads?.id }
        // If this fails, the album keeps its old name until next time.
        if let downloads { Task { try? await PhotoLibrary.adopt(downloads) } }
        version += 1
        cameraSearch?.cancel()
        cameraSearch = Task { [downloads] in
            var found: [OwnedCamera] = []
            if let downloads { found = await PhotoLibrary.ownedCameras(in: downloads.id) }
            guard !Task.isCancelled else { return }
            cameras = found
            await WidgetUpdates.setPhotos(from: downloads?.id)
            guard !Task.isCancelled else { return }
            guard let downloads else { return (lenses, exposures, years) = ([], [], []) }
            let assets = PhotoLibrary.assets(in: downloads.id)
            years = Set(assets.compactMap { $0.creationDate.map { Calendar.current.component(.year, from: $0) } }).sorted(by: >)
            let known = Set(await PhotoLibrary.exposures(of: assets.map(\.localIdentifier)).values)
            guard !Task.isCancelled else { return }
            lenses = Set(known.map(\.lens)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            exposures = known
        }
    }

    /// Opens the newest of the photos that were just added. Swiping leads to the others.
    /// A photo that is still open there closes first, if asked to.
    func show(_ added: [String], closesPhoto: Bool = false, edits: Bool = false) {
        guard let newest = PhotoLibrary.newest(of: added) else { return }
        let changesTab = tab != .library
        tab = .library
        if closesPhoto { restart() }
        reload()
        Task {
            // On iOS 27, a photo that opens while the tabs change stays half open, as an empty page.
            if changesTab || closesPhoto { try? await Task.sleep(for: .milliseconds(700)) }
            guard tab == .library else { return }
            opensEditor = edits
            opens = newest
            reload()
        }
    }

    func pick(_ tab: AppTab) {
        if tab == self.tab { restart() } else { self.tab = tab }
    }

    func restart() { restarts += 1 }

    func add(_ photos: [String], to album: AlbumInfo) {
        Task {
            do {
                try await PhotoLibrary.add(photos, to: album.id)
                notice = LibraryNotice(text: String(localized: "\(PhotoLibrary.count(photos)) added to \(album.title)"))
            } catch {
                problem = error.localizedDescription
            }
            reload()
        }
    }

    /// Takes photos out of an album, or out of the app when it's nil. They stay in Apple Photos.
    func remove(_ photos: [String], from album: String?) async throws {
        let count = PhotoLibrary.count(photos)
        let removed = if let album {
            try await PhotoLibrary.remove(photos, from: album)
        } else {
            try await PhotoLibrary.forget(photos)
        }
        notice = LibraryNotice(text: String(localized: "\(count) removed")) { try await PhotoLibrary.restore(removed) }
        reload()
    }

    /// How many times something was undone.
    private(set) var undone = 0

    func undo() {
        guard let undo = notice?.undo else { return }
        notice = nil
        undone += 1
        change(undo)
    }

    func change(_ work: @escaping @Sendable () async throws -> Void) {
        Task {
            do { try await work() } catch { problem = error.localizedDescription }
            reload()
        }
    }
}

nonisolated private final class ChangeObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let changed: @Sendable () -> Void

    init(_ changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) { changed() }
}
