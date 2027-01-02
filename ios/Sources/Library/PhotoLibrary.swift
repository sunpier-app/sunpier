import CameraKit
import EditKit
import ImageIO
import Photos
import Synchronization
import UIKit
import UniformTypeIdentifiers

struct AlbumInfo: Identifiable, Hashable {
    let id: String
    var title: String
    var count: Int
    var videos = 0
}

/// A camera that took some of the downloaded photos.
struct OwnedCamera: Identifiable, Hashable, Codable, Sendable {
    let name: String
    var count = 0
    var videos = 0
    /// The id in Photos of its newest photo.
    let newest: String
    var id: String { name }
}

/// "2 photos", "1 video", or "3 items" when there are both.
nonisolated func countText(_ count: Int, videos: Int) -> String {
    if videos == 0 { return count == 1 ? String(localized: "1 photo") : String(localized: "\(count) photos") }
    if videos == count { return count == 1 ? String(localized: "1 video") : String(localized: "\(count) videos") }
    return String(localized: "\(count) items")
}

/// Photos live in Apple Photos, in a folder named after the app, so they survive the app expiring.
///
/// Everything here is nonisolated: Photos runs its change blocks on its own queue.
nonisolated enum PhotoLibrary {
    /// The album had this name until 1.1.
    private static let oldTitle = "All downloads"
    private static let mainAlbumKey = "mainAlbum"

    /// Albums need full access. With less, photos are still saved but can't be sorted.
    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static var hasFullAccess: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }

    /// Save a JPEG, a RAW, or both as one photo. Or save a video. Returns its id in Photos.
    static func save(
        _ files: [URL], from camera: String, keepsOriginals: Bool = false, taken: Date? = nil
    ) async throws -> String {
        let album = hasFullAccess ? try await downloadsAlbum() : nil
        let saved = Created()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let taken { request.creationDate = taken }
            for (index, file) in files.enumerated() {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = file.lastPathComponent
                let isVideo = UTType(filenameExtension: file.pathExtension)?.conforms(to: .movie) == true
                // A second copy of a long video may not fit on the iPhone.
                options.shouldMoveFile = isVideo && !keepsOriginals
                request.addResource(with: isVideo ? .video : index == 0 ? .photo : .alternatePhoto, fileURL: file, options: options)
            }
            guard let photo = request.placeholderForCreatedAsset else { return }
            saved.id = photo.localIdentifier
            if let album, let collection = collection(album) {
                PHAssetCollectionChangeRequest(for: collection)?.addAssets([photo] as NSArray)
            }
        }
        remember([saved.id: camera])
        return saved.id
    }

    // MARK: - Albums

    static func albums() -> [AlbumInfo] {
        guard let folder = folder() else { return [] }
        var albums: [AlbumInfo] = []
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { item, _, _ in
            guard let album = item as? PHAssetCollection else { return }
            let assets = PHAsset.fetchAssets(in: album, options: nil)
            albums.append(AlbumInfo(
                id: album.localIdentifier, title: album.localizedTitle ?? "",
                count: assets.count, videos: assets.countOfAssets(with: .video)
            ))
        }
        return albums
    }

    /// The same photos as they are now. An edit gives a photo a new version, which an old reference doesn't know.
    static func latest(_ assets: [PHAsset]) -> [PHAsset] {
        let found = PHAsset.fetchAssets(withLocalIdentifiers: assets.map(\.localIdentifier), options: nil)
        let all = found.objects(at: IndexSet(integersIn: 0..<found.count))
        let byID = Dictionary(all.map { ($0.localIdentifier, $0) }) { first, _ in first }
        return assets.map { byID[$0.localIdentifier] ?? $0 }
    }

    static func newest(of ids: [String]) -> String? {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options).firstObject?.localIdentifier
    }

    /// Newest first.
    static func assets(in album: String) -> [PHAsset] {
        guard let collection = collection(album) else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: collection, options: options)
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    @discardableResult
    static func createAlbum(_ title: String) async throws -> String {
        let created = Created()
        let known = folder()?.localIdentifier
        try await PHPhotoLibrary.shared().performChanges {
            let album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection
            let parent = known.flatMap(list).flatMap { PHCollectionListChangeRequest(for: $0) }
                ?? PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: folderTitle)
            parent.addChildCollections([album] as NSArray)
            created.id = album.localIdentifier
        }
        return created.id
    }

    static func add(_ assets: [String], to album: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            guard let collection = collection(album) else { return }
            let photos = PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil)
            PHAssetCollectionChangeRequest(for: collection)?.addAssets(photos)
        }
    }

    /// Photos that were on the iPhone already. They aren't copied, only listed in the app's own album.
    static func addFromIPhone(_ assets: [String]) async throws {
        try await add(assets, to: try await downloadsAlbum())
        UserDefaults.standard.set(Array(fromIPhone.union(assets)), forKey: fromIPhoneKey)
    }

    /// A photo that is in Photos, for the Library. Nothing changes when it's there already.
    static func include(_ asset: String) async throws {
        let album = try await downloadsAlbum()
        if !assets(in: album).contains(where: { $0.localIdentifier == asset }) { try await addFromIPhone([asset]) }
    }

    /// The photo in Photos that a file is a copy of: taken in the same second, with the same name.
    static func original(of file: URL) async -> String? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = details[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let taken = format.date(from: text) else { return nil }
        // Files rarely say in which time zone that was. Zones differ by quarters of an hour.
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@", taken.addingTimeInterval(-50401) as NSDate, taken.addingTimeInterval(50401) as NSDate
        )
        let name = file.deletingPathExtension().lastPathComponent.lowercased()
        var found: String?
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, stop in
            guard let date = asset.creationDate else { return }
            let rest = abs(date.timeIntervalSince(taken)).truncatingRemainder(dividingBy: 900)
            guard min(rest, 900 - rest) < 1.5,
                names(of: asset).contains(where: { ($0 as NSString).deletingPathExtension.lowercased() == name })
            else { return }
            found = asset.localIdentifier
            stop.pointee = true
        }
        return found
    }

    /// The app didn't download these, so deleting them would delete the only copy.
    static var fromIPhone: Set<String> { Set(UserDefaults.standard.stringArray(forKey: fromIPhoneKey) ?? []) }

    private static let fromIPhoneKey = "fromIPhone"

    /// Where photos were before they were removed.
    struct Removed: Sendable {
        var albums: [String: [String]] = [:]
        var fromIPhone: Set<String> = []
    }

    /// Takes photos out of the app and its albums. They stay in Photos.
    static func forget(_ assets: [String]) async throws -> Removed {
        var removed = Removed(fromIPhone: fromIPhone.intersection(assets))
        for album in albums() {
            let places = try await remove(assets, from: album.id).albums
            removed.albums.merge(places) { $1 }
        }
        UserDefaults.standard.set(Array(fromIPhone.subtracting(assets)), forKey: fromIPhoneKey)
        return removed
    }

    static func restore(_ removed: Removed) async throws {
        for (album, assets) in removed.albums { try await add(assets, to: album) }
        UserDefaults.standard.set(Array(fromIPhone.union(removed.fromIPhone)), forKey: fromIPhoneKey)
    }

    /// Such as "3 photos".
    static func count(_ assets: [String]) -> String {
        let found = PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil)
        return countText(found.count, videos: found.countOfAssets(with: .video))
    }

    /// The photos stay in Photos and in the other albums.
    static func remove(_ assets: [String], from album: String) async throws -> Removed {
        let wanted = Set(assets)
        let there = Self.assets(in: album).map(\.localIdentifier).filter(wanted.contains)
        guard !there.isEmpty else { return Removed() }
        try await PHPhotoLibrary.shared().performChanges {
            guard let collection = collection(album) else { return }
            let photos = PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil)
            PHAssetCollectionChangeRequest(for: collection)?.removeAssets(photos)
        }
        return Removed(albums: [album: there])
    }

    /// iOS asks first, and keeps them in Recently Deleted for a while. Returns false when the answer was no.
    static func deletePhotos(_ assets: [String]) async throws -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil))
            }
            return true
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        }
    }

    static func rename(_ album: String, to title: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            guard let collection = collection(album) else { return }
            PHAssetCollectionChangeRequest(for: collection)?.title = title
        }
    }

    /// Deletes the album, not its photos. iOS asks first. Returns false when the answer was no.
    static func delete(_ album: String) async throws -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                guard let collection = collection(album) else { return }
                PHAssetCollectionChangeRequest.deleteAssetCollections([collection] as NSArray)
            }
            return true
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        }
    }

    private static func downloadsAlbum() async throws -> String {
        if let known = mainAlbum(in: albums()) { return known.id }
        var title = appName
        #if DEBUG
        if ProcessInfo.processInfo.environment["OLD_ALBUM"] != nil { title = oldTitle }
        #endif
        let id = try await createAlbum(title)
        if title != oldTitle { UserDefaults.standard.set(id, forKey: mainAlbumKey) }
        return id
    }

    /// The one with everything that is in the app.
    ///
    /// Known by its id, since people can rename it in Photos or give one of their own albums the same name. After installing the app again, only the name is left to go by.
    static func mainAlbum(in albums: [AlbumInfo]) -> AlbumInfo? {
        let id = UserDefaults.standard.string(forKey: mainAlbumKey)
        return albums.first { $0.id == id } ?? albums.first { $0.title == oldTitle } ?? albums.first { $0.title == appName }
    }

    /// Remembers which album it is, and gives one from before 1.1 its new name.
    static func adopt(_ album: AlbumInfo) async throws {
        guard UserDefaults.standard.string(forKey: mainAlbumKey) != album.id else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["OLD_ALBUM"] != nil { return }
        #endif
        // First the id: Photos tells about the new name before this goes on, and an own album could have that name too.
        UserDefaults.standard.set(album.id, forKey: mainAlbumKey)
        guard album.title == oldTitle else { return }
        do { try await rename(album.id, to: appName) } catch {
            UserDefaults.standard.removeObject(forKey: mainAlbumKey)
            throw error
        }
    }

    private static func folder() -> PHCollectionList? {
        var found: [String: PHCollectionList] = [:]
        PHCollectionList.fetchCollectionLists(with: .folder, subtype: .any, options: nil)
            .enumerateObjects { list, _, _ in
                if let title = list.localizedTitle, found[title] == nil { found[title] = list }
            }
        // The app was called ShutterDock until 0.5, and its albums are still in that folder.
        return found[folderTitle] ?? found["ShutterDock"]
    }

    private static var folderTitle: String {
        #if DEBUG
        if let run = TestRun.name { return "\(appName) \(run)" }
        #endif
        return appName
    }

    private static func collection(_ id: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private static func list(_ id: String) -> PHCollectionList? {
        PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Carries the new album's id out of the change block, which finishes before it is read.
    private final class Created: @unchecked Sendable {
        var id = ""
    }

    // MARK: - Details

    /// The camera of each photo. Photos doesn't tell, so it comes from the download or from the file.
    static func cameras(of assets: [String]) async -> [String: String] {
        let known = UserDefaults.standard.dictionary(forKey: camerasKey) as? [String: String] ?? [:]
        let fromIPhone = fromIPhone
        var found: [String: String] = [:]
        for asset in assets where known[asset] == nil {
            if Task.isCancelled { break }
            // Empty when iCloud can't be reached, so it's tried again later.
            let file = await beginning(of: asset)
            let camera = file.flatMap { ShotDetails($0) }?.camera
            found[asset] = camera ?? (fromIPhone.contains(asset) && file?.isEmpty != true ? "iPhone" : nil)
        }
        remember(found)
        return known.merging(found) { $1 }
    }

    private static let exposuresKey = "shots"

    /// What files say that Photos doesn't know. Every file is read only once.
    static func exposures(of assets: [String]) async -> [String: Exposure] {
        var known = UserDefaults.standard.data(forKey: exposuresKey).flatMap { try? JSONDecoder().decode([String: Exposure].self, from: $0) } ?? [:]
        var isNew = false
        for asset in assets where known[asset] == nil {
            if Task.isCancelled { break }
            let file = await beginning(of: asset)
            // Empty when iCloud can't be reached, so it's tried again later.
            if file?.isEmpty == true { continue }
            let details = file.flatMap { ShotDetails($0) }
            known[asset] = Exposure(
                lens: details?.lens?.trimmingCharacters(in: .whitespaces) ?? "", iso: details?.iso, aperture: details?.aperture, seconds: details?.exposure,
                focalLength: details?.fullFrameFocalLength.map(Double.init) ?? details?.focalLength,
                hasFlash: details?.hasFlash,
                compensation: details?.compensation)
            isNew = true
        }
        if isNew { UserDefaults.standard.set(try? JSONEncoder().encode(known), forKey: exposuresKey) }
        let wanted = Set(assets)
        return known.filter { wanted.contains($0.key) }
    }

    struct Exposure: Codable, Hashable {
        /// Empty when the file doesn't name one.
        let lens: String
        let iso: Int?
        let aperture: Double?
        let seconds: Double?
        /// As on a full-frame camera, so that all cameras can be compared. The lens's own when the file doesn't say that.
        let focalLength: Double?
        let hasFlash: Bool?
        let compensation: Double?
    }

    /// Those that have a RAW, alone or next to a JPEG.
    static func raws(in assets: [String]) async -> Set<String> {
        var raws: Set<String> = []
        PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil).enumerateObjects { asset, _, stop in
            if Task.isCancelled { stop.pointee = true }
            let files = asset.mediaType == .image ? PHAssetResource.assetResources(for: asset) : []
            if files.contains(where: { UTType($0.uniformTypeIdentifier)?.conforms(to: .rawImage) == true }) { raws.insert(asset.localIdentifier) }
        }
        return raws
    }

    /// The camera of the newest photo comes first.
    static func ownedCameras(in album: String) async -> [OwnedCamera] {
        let photos = assets(in: album).map { (id: $0.localIdentifier, isVideo: $0.mediaType == .video) }
        let names = await cameras(of: photos.map(\.id))
        var found: [OwnedCamera] = []
        for photo in photos {
            guard let name = names[photo.id] else { continue }
            let index = found.firstIndex { $0.name == name } ?? found.endIndex
            if index == found.endIndex { found.append(OwnedCamera(name: name, newest: photo.id)) }
            found[index].count += 1
            if photo.isVideo { found[index].videos += 1 }
        }
        return found
    }

    private static let camerasKey = "cameras"

    private static func remember(_ cameras: [String: String]) {
        guard !cameras.isEmpty else { return }
        let known = UserDefaults.standard.dictionary(forKey: camerasKey) as? [String: String] ?? [:]
        UserDefaults.standard.set(known.merging(cameras) { $1 }, forKey: camerasKey)
    }

    /// What the start of a photo says. Nil for videos.
    static func camera(of file: URL) async -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 65536)).flatMap { ShotDetails($0) }?.camera
    }

    /// Without the files that Photos adds for an edit.
    static func names(of asset: PHAsset) -> [String] {
        PHAssetResource.assetResources(for: asset).filter { [.photo, .alternatePhoto, .video].contains($0.type) }.map(\.originalFilename)
    }

    /// How a photo was taken, or nil for videos.
    static func details(of asset: String) async -> ShotDetails? {
        await beginning(of: asset).flatMap { ShotDetails($0) }
    }

    /// The start of a photo's file, or all of a HEIC, which can keep its details anywhere. Nil for videos.
    private static func beginning(of asset: String) async -> Data? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).firstObject,
            let file = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo })
        else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let isHEIC = UTType(file.uniformTypeIdentifier)?.conforms(to: .heic) == true
        let start = Beginning(limit: isHEIC ? .max : 65536)
        return await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: file, options: options) { part in
                if let data = start.add(part) { continuation.resume(returning: data) }
            } completionHandler: { _ in
                if let data = start.finish() {
                    continuation.resume(returning: data)
                }
            }
        }
    }

    /// Collects the start of a file, and hands it over once.
    private final class Beginning: Sendable {
        private let state = Mutex<Data?>(Data())
        private let limit: Int

        init(limit: Int) { self.limit = limit }

        func add(_ part: Data) -> Data? {
            let isEnough = state.withLock { data in
                data?.append(part)
                return (data?.count ?? 0) >= limit
            }
            return isEnough ? finish() : nil
        }

        func finish() -> Data? {
            state.withLock { data in
                defer { data = nil }
                return data
            }
        }
    }

    // MARK: - Pictures

    /// Photos hands over a video that nothing else uses, but the compiler can't know that.
    struct Video: @unchecked Sendable { let asset: AVAsset }

    static func video(for asset: PHAsset) async -> Video? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, _ in
                continuation.resume(returning: video.map(Video.init))
            }
        }
    }

    /// As it looks now, with any edits.
    static func image(of asset: PHAsset, longestSide: Double) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: longestSide, height: longestSide), contentMode: .aspectFit, options: options
            ) { image, _ in continuation.resume(returning: image) }
        }
    }

    /// The middle of a photo, as it looks now.
    static func square(of asset: PHAsset, side: Double) async -> UIImage? {
        let (width, height) = (Double(asset.pixelWidth), Double(asset.pixelHeight))
        guard width > 0, height > 0, let image = await image(of: asset, longestSide: side * max(width, height) / min(width, height)) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let scale = side / min(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }

    /// A JPEG as the photo looks now, with how it was taken. Where it was taken is left out unless asked for.
    static func writeJPEG(_ asset: PHAsset, to file: URL, longestSide: Double?, keepsPlace: Bool) async throws {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let (data, name) = await withCheckedContinuation { (continuation: CheckedContinuation<(Data?, String?), Never>) in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, type, _, _ in
                continuation.resume(returning: (data, type))
            }
        }
        let type = name.flatMap { UTType($0) }
        if let data, type?.conforms(to: .rawImage) != true,
            PhotoFile.writeUpright(data, to: file, longestSide: longestSide, keepsPlace: keepsPlace) { return }
        guard let image = await image(of: asset, longestSide: longestSide ?? 12000), let jpeg = image.jpegData(compressionQuality: 0.92) else {
            throw CocoaError(.fileReadUnknown)
        }
        try jpeg.write(to: file)
    }

    /// Lets another app take a photo as it looks now, without where it was taken. Nothing is made before it asks.
    static func provide(_ asset: PHAsset, through provider: NSItemProvider) {
        let id = asset.localIdentifier
        let isVideo = asset.mediaType == .video
        let original = names(of: asset).first.map { URL(filePath: $0) }
        let name = original?.deletingPathExtension().lastPathComponent ?? appName
        let type: UTType = isVideo ? original.flatMap { UTType(filenameExtension: $0.pathExtension) } ?? .quickTimeMovie : .jpeg
        provider.suggestedName = name
        provider.registerFileRepresentation(for: type, visibility: .all, openInPlace: false) { done in
            let answer = Answer(done)
            Task {
                do {
                    guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { throw CocoaError(.fileReadNoSuchFile) }
                    let folder = URL.temporaryDirectory.appending(path: "dragged-\(UUID())")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appending(path: name).appendingPathExtension(for: type)
                    if isVideo { _ = try await export(asset, to: file) } else { try await writeJPEG(asset, to: file, longestSide: nil, keepsPlace: false) }
                    answer.send(file, false, nil)
                } catch {
                    answer.send(nil, false, error)
                }
            }
            return nil
        }
    }

    /// iOS takes the answer on any thread, but the compiler can't know that.
    private struct Answer: @unchecked Sendable {
        let send: (URL?, Bool, (any Error)?) -> Void
        init(_ send: @escaping (URL?, Bool, (any Error)?) -> Void) { self.send = send }
    }

    static func export(_ asset: PHAsset, to file: URL) async throws -> URL {
        guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
        return file
    }

    /// A quick small version first, then a sharp one.
    static func images(for asset: PHAsset, size: CGSize, fill: Bool) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            let request = PHImageManager.default().requestImage(
                for: asset, targetSize: size, contentMode: fill ? .aspectFill : .aspectFit, options: options
            ) { image, info in
                if let image { continuation.yield(image) }
                if info?[PHImageResultIsDegradedKey] as? Bool != true { continuation.finish() }
            }
            continuation.onTermination = { _ in PHImageManager.default().cancelImageRequest(request) }
        }
    }
}
