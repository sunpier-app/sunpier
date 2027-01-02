import Foundation
import Network
import Synchronization
import Testing

@testable import CameraKit

/// The cameras in ios/Tests/fake_cameras.py.
enum Fake: CaseIterable {
    case x30, d5300, v3, gx8

    var brand: Brand {
        switch self {
        case .x30: .fujifilm
        case .d5300, .v3: .nikon
        case .gx8: .panasonic
        }
    }

    var name: String {
        switch self {
        case .x30: "Fujifilm X30"
        case .d5300: "Nikon D5300"
        case .v3: "Nikon 1 V3"
        case .gx8: "Panasonic GX8"
        }
    }
}

/// These need ios/Tests/fake_cameras.py running. They check the code, not the real cameras.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct CameraTests {
    private func withCamera(_ id: Fake, _ body: (any CameraSession) async throws -> Void) async throws {
        let camera = id.brand.makeSession(.simulated(id.brand, isV3: id == .v3))
        try await camera.connect { _ in }
        do {
            try await body(camera)
        } catch {
            await camera.disconnect()
            throw error
        }
        await camera.disconnect()
    }

    private func allShots(_ camera: any CameraSession) async throws -> [Shot] {
        var shots: [Shot] = []
        while case let more = try await camera.nextShots(10), !more.isEmpty { shots += more }
        return shots
    }

    private func folder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func x30ListsNewestFirstAndDownloads() async throws {
        try await withCamera(.x30) { camera in
            let shots = try await allShots(camera)
            #expect(shots.count == 24)
            #expect(shots.first?.name == "DSCF2350")
            #expect(shots.count { $0.jpeg != nil } == 23)
            #expect(shots.allSatisfy { $0.raw == nil && $0.files(for: .jpeg).first?.size == nil })
            let dates = shots.compactMap(\.date)
            #expect(dates.count == 24 && dates == dates.sorted(by: >))
            #expect(try await camera.thumbnail(of: shots[0]).isJPEG)

            let target = try folder()
            let progress = Highest()
            let file = try #require(shots[1].jpeg)
            let result = try await camera.download(file, to: target) { progress.add(Double($0.done) / Double($0.total ?? 0)) }
            #expect(result.url.lastPathComponent == "DSCF2349.JPG")
            #expect(progress.value == 1)
            // The pictures are 1800 pixels wide, so they look like the camera's reduced copies.
            #expect(result.isReduced)
            // Viewing uses a smaller copy, which must never be saved in place of the original.
            let original = try Data(contentsOf: result.url)
            let viewed = try await camera.preview(of: shots[1])
            #expect(viewed.jpegLongestSide == 1200)
            #expect(original.jpegLongestSide == 1800)
            let again = try await camera.download(file, to: target) { _ in }
            #expect(try Data(contentsOf: again.url) == original)
        }
    }

    @Test(arguments: Fake.allCases) func sidewaysPhotosAreMarked(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            // The fifth X30 photo, and on the Nikons one with a JPEG and one with only a RAW.
            let shots = try await allShots(camera)
            for index in id == .x30 ? [4] : id == .gx8 ? [2] : [10, 11] {
                #expect(try await camera.thumbnail(of: shots[index]).exifOrientation == 8)
                #expect(try await camera.preview(of: shots[index]).exifOrientation == 8)
            }
            #expect(try await camera.thumbnail(of: shots[0]).exifOrientation ?? 1 == 1)
        }
    }

    @Test(arguments: Fake.allCases) func videosAreListedAndDownloaded(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            let videos = try await allShots(camera).filter { $0.video != nil }
            #expect(videos.count == 1)
            let video = try #require(videos.first)
            #expect(video.jpeg == nil && video.raw == nil)
            #expect(try await camera.thumbnail(of: video).isJPEG)
            #expect(try await camera.preview(of: video).isJPEG)
            // The chosen photo format doesn't matter for a video.
            let files = video.files(for: .raw)
            #expect(files.count == 1 && files.first?.kind == .video)
            let result = try await camera.download(try #require(files.first), to: try folder()) { _ in }
            let data = try Data(contentsOf: result.url)
            #expect(data.isVideo && data.count > 1_500_000 && !result.isReduced)
            #expect(id == .x30 || files.first?.size == data.count)
        }
    }

    @Test(arguments: Fake.allCases) func shootingDetailsAreRead(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            let shots = try await camera.nextShots(4)
            #expect(try await camera.model(from: shots[0]) == id.name)
            // Of the GX8's newest photos, the first has only a RAW.
            for shot in shots where shot.video == nil {
                let details = try #require(ShotDetails(try await camera.beginning(of: shot)))
                #expect(details.camera == id.name)
                #expect(details.summary.count == 4)
                let lenses = [Fake.d5300: "18–140 mm ƒ/3.5–5.6", .v3: "1 NIKKOR 18.5mm f/1.8"]
                #expect(details.lens == lenses[id])
            }
            if id == .x30 {
                let details = ShotDetails(try await camera.beginning(of: shots[0]))
                #expect(details?.summary == ["1/60 s", "ƒ/2.8", "ISO 200", "7.1 mm"])
                #expect(details?.hasFlash == false)
                #expect(details?.compensation == 0)
                let darker = try #require(ShotDetails(try await camera.beginning(of: shots[2]))?.compensation)
                #expect(abs(darker + 2.0 / 3) < 0.001)
                #expect(ShotDetails(try await camera.beginning(of: shots[1]))?.hasFlash == true)
                let rows = details?.sections.flatMap(\.rows) ?? []
                let known = Dictionary(rows.map { ($0.name, $0.value) }) { first, _ in first }
                #expect(known["Film simulation"] == "Astia / Soft")
                #expect(known["Dynamic range"] == "DR200")
                #expect(known["Mode"] == "Aperture priority")
                #expect(known["Metering"] == "Multi")
                #expect(known["Flash"] == "No")
            }
            #expect(try await camera.thumbnail(of: shots[0]).isJPEG)
        }
    }

    @Test func copiesTurnedByTheCameraStayAsTheyAre() {
        // Only the size matters here: 100 wide and 200 high.
        let tall = Data([0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, 200, 0, 100, 3])
        #expect(tall.oriented(8) == tall)
        let wide = Data([0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, 100, 0, 200, 3])
        #expect(wide.oriented(8).exifOrientation == 8)
    }

    @Test func newPhotosEndAtTheOnesSeen() {
        struct Item: Identifiable { let id: Int }
        let items = [5, 4, 3, 2].map(Item.init)
        // Number 4 was deleted from the card, or never seen.
        #expect(items.before([3, 2])?.map(\.id) == [5, 4])
        #expect(items.before([5])?.isEmpty == true)
        #expect(items.before([9]) == nil)
        #expect(items.before([]) == nil)
    }

    @Test func namesOfOtherCamerasAreTidy() {
        #expect(ShotDetails.name(make: "Canon", model: "Canon EOS R6") == "Canon EOS R6")
        #expect(ShotDetails.name(make: "Panasonic", model: "DC-G9") == "Panasonic G9")
        #expect(ShotDetails.name(make: "SONY", model: "ILCE-7M4") == "SONY ILCE-7M4")
        #expect(ShotDetails.name(make: nil, model: "X") == "X")
        #expect(ShotDetails.name(make: "Apple", model: "iPhone 13 mini") == "iPhone 13 mini")
    }

    @Test func downloadsGoBeforeThumbnails() async {
        let turn = Turnstile()
        final class Order: Sendable { let names = Mutex<[String]>([]) }
        let order = Order()
        await turn.enter()
        await withTaskGroup { group in
            for (name, first) in [("thumbnail", false), ("preview", false), ("download", true)] {
                group.addTask {
                    await turn.enter(first: first)
                    order.names.withLock { $0.append(name) }
                    turn.leave()
                }
                // Lets each one reach the queue.
                try? await Task.sleep(for: .milliseconds(200))
            }
            turn.leave()
        }
        #expect(order.names.withLock { $0 } == ["download", "thumbnail", "preview"])
    }

    @Test func filesOfOnePhotoAreJoined() {
        let files = ["a/IMG_1.CR3", "a/IMG_1.JPG", "b/IMG_1.JPG", "a/IMG_1.MOV", "a/IMG_2.HEIC"].map { URL(filePath: "/" + $0) }
        let groups = joinedByName(files).map { $0.map { String($0.path.dropFirst()) } }
        #expect(groups == [["a/IMG_1.JPG", "a/IMG_1.CR3"], ["b/IMG_1.JPG"], ["a/IMG_1.MOV"], ["a/IMG_2.HEIC"]])
    }

    @Test func detailsOfAnIPhonePhoto() {
        // The name of the part comes first, then other data, and the details past the usual 64 KB.
        var file = Data("\0\0\0\u{18}ftypheic\0\0\0\0Exif\0\0\0\0".utf8) + Data(repeating: 0, count: 70_000)
        file += Data("Exif\0\0MM\0*".utf8) + Data([0, 0, 0, 8, 0, 2])
        file += Data([1, 0x0F, 0, 2, 0, 0, 0, 6, 0, 0, 0, 38, 1, 0x10, 0, 2, 0, 0, 0, 10, 0, 0, 0, 44, 0, 0, 0, 0])
        file += Data("Apple\0iPhone 13\0".utf8)
        #expect(ShotDetails(file)?.camera == "iPhone 13")
    }

    @Test func brokenDetailsAreIgnored() {
        #expect(ShotDetails(Data()) == nil)
        #expect(ShotDetails(Data("II*\0".utf8) + Data(repeating: 0xFF, count: 40)) == nil)
    }

    @Test func d5300PairsRawWithJPEG() async throws {
        try await withCamera(.d5300) { camera in
            let shots = try await allShots(camera)
            #expect(shots.count == 24)
            #expect(shots.first?.name == "DSC_0776")
            #expect(shots.filter { $0.jpeg != nil && $0.raw != nil }.count == 15)
            #expect(shots.filter { $0.jpeg == nil && $0.raw != nil }.count == 8)
            #expect(try await camera.preview(of: shots[2]).isJPEG)

            let target = try folder()
            for file in shots[0].files(for: .both) {
                let result = try await camera.download(file, to: target) { _ in }
                #expect(try Data(contentsOf: result.url).count == file.size)
            }
        }
    }

    @Test(arguments: [Fake.d5300, .v3, .gx8]) func rawOnlyPhotosGiveAJPEG(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            let shots = try await camera.nextShots(12)
            // The GX8's newest photo, and on the Nikons one taken with the camera on its side.
            let shot = shots[id == .gx8 ? 0 : 11]
            #expect(shot.jpeg == nil && shot.raw != nil)
            let file = try #require(shot.files(for: .jpeg).first)
            #expect(file.kind == .jpeg && file.isFromRAW && file.name.hasSuffix(".JPG"))
            let result = try await camera.download(file, to: try folder()) { _ in }
            let data = try Data(contentsOf: result.url)
            #expect(data.isJPEG && data.jpegLongestSide == 1800)
            // iOS can't convert the GX8's made-up RAW, so this is the preview inside it.
            #expect(result.isReduced == (id == .gx8))
            let details = try #require(ShotDetails(data))
            #expect(details.camera == id.name && details.summary.count == 4)
            #expect(details.lens == [Fake.d5300: "18–140 mm ƒ/3.5–5.6", .v3: "1 NIKKOR 18.5mm f/1.8"][id])
            if id != .gx8 { #expect(data.exifOrientation == 8) }
            #expect(shot.files(for: .raw).first?.kind == .raw)
        }
    }

    @Test(arguments: Fake.allCases) func videosSayTheirSize(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            let video = try #require(try await allShots(camera).first { $0.video != nil }?.video)
            let size = try #require(try await camera.size(of: video))
            let result = try await camera.download(video, to: try folder()) { _ in }
            #expect(try Data(contentsOf: result.url).count == size)
        }
    }

    @Test func gx8ListsEveryPageAndDownloadsRawOnly() async throws {
        try await withCamera(.gx8) { camera in
            let shots = try await allShots(camera)
            // The simulated camera lists 60, and one is an AVCHD video.
            #expect(shots.count == 59)
            #expect(Set(shots.map(\.id)).count == 59)
            #expect(shots.first?.name == "DO0059")
            #expect(shots[0].jpeg == nil)
            #expect(shots[1].jpeg != nil && shots[1].raw != nil)
            #expect(try await camera.thumbnail(of: shots[0]).isJPEG)

            let target = try folder()
            let raw = try await camera.download(try #require(shots[0].raw), to: target) { _ in }
            #expect(raw.url.lastPathComponent == "DO0059.RW2")
            let jpeg = try await camera.download(try #require(shots[1].jpeg), to: target) { _ in }
            #expect(try Data(contentsOf: jpeg.url).isJPEG)
        }
    }

    @Test(arguments: Fake.allCases) func reconnectsAndHandlesManyRequestsAtOnce(_ id: Fake) async throws {
        for _ in 0..<2 {
            try await withCamera(id) { camera in
                let shots = try await camera.nextShots(12)
                try await withThrowingTaskGroup(of: Bool.self) { group in
                    for shot in shots { group.addTask { try await camera.thumbnail(of: shot).isJPEG } }
                    for try await isJPEG in group { #expect(isJPEG) }
                }
            }
        }
    }

    @Test(arguments: Fake.allCases) func cancellingADownloadKeepsTheConnection(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            let shots = try await camera.nextShots(3)
            let file = try #require(shots[1].files(for: .raw).first)
            let target = try folder()
            let task = Task { try await camera.download(file, to: target) { _ in withUnsafeCurrentTask { $0?.cancel() } } }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try await camera.thumbnail(of: shots[0]).isJPEG)
        }
    }

    @Test(arguments: Fake.allCases) func cancellingTheListLosesNoPhotos(_ id: Fake) async throws {
        try await withCamera(id) { camera in
            var seen: [String] = []
            for delay in [0, 1, 3] {
                let task = Task { try await camera.nextShots(20) }
                try await Task.sleep(for: .milliseconds(delay))
                task.cancel()
                if let shots = try? await task.value { seen += shots.map(\.id) }
            }
            seen += try await allShots(camera).map(\.id)
            #expect(seen.count == (id == .gx8 ? 59 : 24))
            #expect(Set(seen).count == seen.count)
        }
    }

    @Test func unreachableCameraExplainsItself() async throws {
        let camera = X30Camera(Endpoint(host: "127.0.0.1", port: 9, patience: 1))
        await #expect(throws: CameraError.unreachable) { try await camera.connect { _ in } }
    }

    @Test func somethingElseAtTheCamerasAddressCountsAsUnreachable() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: .global())
        }
        defer { listener.cancel() }
        var endpoint = Endpoint(host: "127.0.0.1", port: try #require(listener.port).rawValue, patience: 1)
        endpoint.firstAnswer = 1
        let camera = X30Camera(endpoint)
        await #expect(throws: CameraError.unreachable) { try await camera.connect { _ in } }
    }

    @Test func estimatesUseRealSizesWhenKnown() {
        let known = CameraFile(kind: .jpeg, name: "A.JPG", size: 1_900_000, location: .handle(1))
        let unknown = CameraFile(kind: .jpeg, name: "B.JPG", size: nil, location: .handle(2))
        #expect(Brand.nikon.estimate([known]).bytes == 1_900_000)
        #expect(Brand.nikon.estimate([known]).seconds == 1)
        #expect(Brand.fujifilm.estimate([unknown]).bytes == 5_800_000)
    }

    @Test func videosOver4GBAreRefusedBeforeDownloading() async throws {
        let file = CameraFile(kind: .video, name: "A.MOV", size: nil, location: .handle(1))
        let folder = try folder()
        await #expect(throws: CameraError.tooLarge("A.MOV")) {
            _ = try await fetchFile(file, size: Int(UInt32.max), to: folder, progress: { _ in }) { _, _ in Data() }
        }
    }

    @Test func namesFromTheCameraCannotLeaveTheFolder() {
        let file = CameraFile(kind: .jpeg, name: "../../x y.JPG", size: 1, location: .handle(1))
        let target = file.destination(in: URL(filePath: "/tmp/safe"))
        #expect(target.deletingLastPathComponent().lastPathComponent == "safe")
    }
}

private final class Highest: @unchecked Sendable {
    private let lock = NSLock()
    private var highest = 0.0
    var value: Double { lock.withLock { highest } }
    func add(_ value: Double) { lock.withLock { highest = max(highest, value) } }
}
