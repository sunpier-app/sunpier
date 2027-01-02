import CoreImage
import EditKit
import Photos
import SwiftUI

@MainActor @Observable
final class EditorModel {
    struct Whole: Sendable {
        let sharp: CGImage
        let blurred: CGImage
        var size: CGSize { CGSize(width: sharp.width, height: sharp.height) }
    }

    enum Phase: Equatable { case opening, ready, saving, failed(String) }

    let looks: LookStore
    private let log: EditLog
    private(set) var phase = Phase.opening
    private(set) var picture: CGImage?
    private(set) var before: CGImage?
    /// All of the photo with its colors, while choosing which part to keep.
    private(set) var whole: Whole?
    private(set) var samples: [String: CGImage] = [:]
    /// What each lens effect does to this photo.
    private(set) var lensSamples: [LensLayer.Kind: CGImage] = [:]
    /// The place of the photo that each of them shows.
    private var sampled: [String: Int] = [:]
    private var lensSampled: [LensLayer.Kind: Int] = [:]
    private var sampling: Task<Void, Never>?
    private(set) var isChanged = false
    /// The new photo, once an edit is saved as a copy.
    private(set) var copy: String?
    /// The camera and its settings, for the frame.
    private(set) var caption: Frame.Caption?
    var problem: String?
    var edit = PhotoEdit() {
        didSet {
            guard edit != oldValue else { return }
            if !isSyncing, phase == .ready {
                remember()
                edits.change(drawnFor, to: edit, all: isForAll)
            }
            draw()
        }
    }

    /// How the edits were, and the photo that was on screen when they changed.
    private struct Step { let place: Int; let edits: ManyEdits }

    /// Earlier edits, to step back to, and the ones stepped back from.
    private var past: [Step] = []
    private var future: [Step] = []
    /// Where the change that is still going on started. All of a slider's movement is one step.
    private var stepStart: ManyEdits?
    private var stepEnd: Task<Void, Never>?
    /// While `edit` follows `edits`, and not the other way round.
    private var isSyncing = false

    var canUndo: Bool { !past.isEmpty || stepStart != nil }
    var canRedo: Bool { !future.isEmpty }

    /// Call this before a change.
    private func remember() {
        future = []
        if stepStart == nil { stepStart = edits }
        stepEnd?.cancel()
        stepEnd = Task {
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { finishStep() }
        }
    }

    private func finishStep() {
        stepEnd?.cancel()
        if let stepStart, stepStart != edits { past.append(Step(place: drawnFor, edits: stepStart)) }
        stepStart = nil
    }

    func undo() {
        finishStep()
        step(from: &past, to: &future)
    }

    func redo() {
        step(from: &future, to: &past)
    }

    private func step(from steps: inout [Step], to others: inout [Step]) {
        while let step = steps.popLast() {
            var new = step.edits
            // Photos that the editor opened since then stay open.
            new.adopt(edits)
            guard new != edits else { continue }
            let isSeen = new.photos[drawnFor]?.edit != edits.photos[drawnFor]?.edit
            others.append(Step(place: step.place, edits: edits))
            edits = new
            paused = [:]
            sync()
            // What changed was on another photo.
            if !isSeen { show(step.place) }
            return
        }
    }

    /// Brings what was changed in `edits` to the screen.
    private func sync() {
        guard let now = edits.photos[drawnFor]?.edit else { return }
        isSyncing = true
        edit = now
        isSyncing = false
    }

    /// Changes the edits in a way that a new value of `edit` can't.
    private func change(_ work: (inout ManyEdits) -> Void) {
        remember()
        work(&edits)
        sync()
    }

    // MARK: - Many photos

    let assets: [PHAsset]
    /// What to change once the editor closes.
    private(set) var edits = ManyEdits()
    /// Whether changes go to all photos, or only to the one on screen.
    var changesAll = true
    private var isForAll: Bool { isMany && changesAll }
    /// The one on screen.
    private(set) var place = 0
    /// While the next photo opens.
    private(set) var isSwitching = false
    var isMany: Bool { assets.count > 1 }

    private struct Loaded {
        let source: PhotoSource
        let small: CIImage
        let before: CGImage?
        let caption: Frame.Caption?
        /// What Auto does to it.
        let balance: ColorEdit
    }

    private struct Unopened: Error { let text: String }

    /// The last few, since each takes some 15 MB.
    private var loaded: [(place: Int, photo: Loaded)] = []
    private var switching: Task<Void, Never>?
    /// The photos before and after this one, to swipe to.
    private(set) var sides: [Int: CGImage] = [:]
    private var sidesTask: Task<Void, Never>?

    func side(_ step: Int) -> CGImage? { sides[place + step] }
    func canMove(_ step: Int) -> Bool { phase == .ready && assets.indices.contains(place + step) }

    func show(_ next: Int) {
        guard phase == .ready, assets.indices.contains(next), next != place else { return }
        // Turned off only to compare.
        for (path, value) in paused { edits.changeOne(drawnFor) { $0[keyPath: path] = value } }
        paused = [:]
        sync()
        finishStep()
        place = next
        isSwitching = true
        if let side = sides[next] { picture = side }
        sidesTask?.cancel()
        switching?.cancel()
        switching = Task {
            let result = await load(next)
            guard !Task.isCancelled else { return }
            isSwitching = false
            switch result {
            case .success(let photo): use(photo)
            case .failure(let failure):
                problem = failure.text
                place = drawnFor
                draw(again: true)
            }
        }
    }

    private func use(_ photo: Loaded) {
        (source, small, before, caption) = (photo.source, photo.small, photo.before, photo.caption)
        take(photo, at: place)
        drawnFor = place
        sync()
        draw(again: true)
        sampling?.cancel()
        sampling = Task {
            await loadSamples()
            if !lensSamples.isEmpty { await loadLensSamples() }
        }
    }

    private func take(_ photo: Loaded, at place: Int) {
        var own = photo.source.edit ?? PhotoEdit()
        if let look = own.look, looks.cube(look) == nil { own.look = nil }
        edits.open(place, own: own, balance: photo.balance, caption: photo.caption)
    }

    /// Draws the neighbors as they look now, once nothing changes for a moment.
    private func prepareSides() {
        sidesTask?.cancel()
        guard isMany else { return }
        let middle = place
        sidesTask = Task {
            try? await Task.sleep(for: .seconds(0.3))
            let places = [middle + 1, middle - 1].filter(assets.indices.contains)
            sides = sides.filter { places.contains($0.key) }
            for place in places {
                guard !Task.isCancelled, case .success(let photo) = await load(place), !Task.isCancelled else { continue }
                take(photo, at: place)
                guard let edit = edits.photos[place]?.edit else { continue }
                let base = edit.look.flatMap(looks.cube)
                let grade = await Task.detached { Grade(edit, look: base) }.value
                let image = await Self.render(edit, photo.small.fitted(to: 1200), grade, context)
                if !Task.isCancelled { sides[place] = image }
            }
        }
    }

    private func load(_ place: Int) async -> Result<Loaded, Unopened> {
        if let known = loaded.first(where: { $0.place == place }) { return .success(known.photo) }
        let asset = assets[place]
        guard let source = await PhotoSource.open(asset) else {
            return .failure(Unopened(text: String(localized: "Photos couldn't open this photo.")))
        }
        let context = self.context
        // Keeps the finished pixels, so that sliders don't read the file again.
        let small = await Task.detached { () -> CIImage? in
            guard let image = source.image(longestSide: 2200),
                let pixels = context.createCGImage(image, from: image.extent)
            else { return nil }
            return CIImage(cgImage: pixels)
        }.value
        guard let small else {
            return .failure(Unopened(text: String(localized: "This iPhone can't open this photo's file.")))
        }
        let before = await Self.render(PhotoEdit(), small, Grade(PhotoEdit(), look: nil), context)
        // Only many photos wait for it, since it reads the file a second time.
        let caption = isMany ? await PhotoLibrary.caption(of: asset.localIdentifier) : nil
        let balance = await Task.detached(priority: .userInitiated) { ColorEdit().balanced(for: small, with: context) }.value
        let photo = Loaded(source: source, small: small, before: before, caption: caption, balance: balance)
        if isMany { loaded = loaded.filter { $0.place != place }.suffix(3) + [(place, photo)] }
        return .success(photo)
    }

    // MARK: - Histogram

    /// How bright the photo is with everything done to it. It stays while the next one is counted.
    private(set) var tones: Tones?
    private var counting: Task<Void, Never>?

    /// Only counted while it's on screen.
    var showsTones = false {
        didSet { countTones() }
    }

    /// Counts the newest change, and skips the ones it can't keep up with. The frame isn't part of the photo.
    private func countTones() {
        guard showsTones, counting == nil, small != nil else { return }
        counting = Task {
            var counted: Shown?
            while showsTones, let small {
                var now = Shown(edit: edit, isWhole: false, place: drawnFor)
                now.edit.frame = Frame()
                guard now != counted else { break }
                let (edit, grade, context) = (now.edit, await currentGrade(), self.context)
                let new = await Task.detached(priority: .userInitiated) {
                    Tones(of: edit.apply(to: small.fitted(to: 400), grade: grade), with: context)
                }.value
                if let new, now.place == drawnFor { tones = new }
                counted = now
            }
            counting = nil
        }
    }

    /// What is behind the curve. It stays while the next one is counted.
    private(set) var curveTones: CurveTones?

    /// All that changes it. The curves of single colors don't, and come last.
    struct CurveTonesSource: Equatable { let color: ColorEdit, crop: Crop, place: Int }

    var curveTonesSource: CurveTonesSource? {
        guard phase == .ready else { return nil }
        var color = edit.color
        color.curves = Curves(all: color.curves.all)
        return CurveTonesSource(color: color, crop: edit.crop, place: drawnFor)
    }

    func countCurveTones() async {
        // While a slider moves, only now and then.
        try? await Task.sleep(for: .seconds(0.08))
        guard !Task.isCancelled, let wanted = curveTonesSource, let small else { return }
        let context = self.context
        let counted = await Task.detached(priority: .userInitiated) {
            CurveTones(of: wanted.crop.apply(to: small), after: wanted.color, with: context)
        }.value
        if !Task.isCancelled { curveTones = counted }
    }

    // MARK: - Auto

    /// How much of Auto is on, where 1 is what it found best. Nil without it, or once its values were changed by hand.
    var autoAmount: Double? { edits.photos[drawnFor]?.autoAmount }

    /// Nil takes it back.
    func setAuto(_ amount: Double?) {
        guard phase == .ready, amount != autoAmount else { return }
        paused = [:]
        change { $0.setAuto(amount, at: drawnFor, all: isForAll) }
    }

    func paste(_ copied: PhotoEdit) {
        var pasted = copied
        if let look = pasted.look, looks.cube(look) == nil {
            pasted.look = nil
            problem = String(localized: "The copied look was deleted, so this is the rest of the edit.")
        }
        paused = [:]
        change { $0.replace(drawnFor, with: pasted, all: isForAll) }
    }

    /// Turned off for a moment to compare, with the values to go back to.
    private(set) var paused: [WritableKeyPath<PhotoEdit, Double>: Double] = [:]

    func togglePause(_ path: WritableKeyPath<PhotoEdit, Double>) {
        let value: Double
        if let kept = paused.removeValue(forKey: path) {
            value = kept
        } else {
            guard edit[keyPath: path] != 0 else { return }
            paused[path] = edit[keyPath: path]
            value = 0
        }
        // Only here, since other photos can have another value to go back to.
        change { $0.changeOne(drawnFor) { $0[keyPath: path] = value } }
    }

    func set(_ path: WritableKeyPath<PhotoEdit, Double>, to value: Double) {
        // A slider can report the same number again while it is being tapped.
        guard value != edit[keyPath: path] else { return }
        paused[path] = nil
        edit[keyPath: path] = value
    }

    /// Looks used since the editor opened, the newest first. They stay in the row, so they can be compared.
    private(set) var tried: [String] = []

    func pick(_ look: String?) {
        // The one before can come from a saved or pasted edit.
        for id in [edit.look, look].compactMap({ $0 }) where !tried.contains(id) { tried.insert(id, at: 0) }
        if let strength = paused.removeValue(forKey: \.strength) { edit.strength = strength }
        edit.look = look
    }

    func clear() {
        paused = [:]
        change {
            $0.changeOne(drawnFor) { $0 = PhotoEdit() }
            if isForAll { $0.replace(drawnFor, with: PhotoEdit(), all: true) }
        }
    }

    var isCropping = false {
        didSet { if isCropping != oldValue { draw() } }
    }

    /// While moving the light, which can only be placed on the photo itself.
    var isPlacingLight = false {
        didSet { if isPlacingLight != oldValue { draw() } }
    }

    private struct Shown: Equatable {
        var edit: PhotoEdit
        let isWhole: Bool
        let place: Int
    }

    /// While cropping, moving the photo needs no new drawing, only turning, flipping and tilting it do.
    private var shown: Shown {
        var shown = Shown(edit: edit, isWhole: isCropping, place: drawnFor)
        if isCropping {
            (shown.edit.crop.aspect, shown.edit.crop.angle, shown.edit.crop.zoom) = (nil, 0, 1)
            (shown.edit.crop.x, shown.edit.crop.y) = (0, 0)
            // These go around what is kept.
            shown.edit.frame = Frame()
            shown.edit.vignette = 0
            shown.edit.effects.leak = 0
            shown.edit.lens.layers.removeAll { !$0.kind.isLight }
        } else if isPlacingLight {
            shown.edit.frame = Frame()
        }
        return shown
    }

    private var source: PhotoSource?
    private var small: CIImage?
    /// The photo that `small` belongs to.
    private var drawnFor = 0
    private var drawing: Task<Void, Never>?
    private var grade: (color: ColorEdit, look: String?, strength: Double, value: Grade)?
    private let context = CIContext()

    init(assets: [PHAsset], looks: LookStore, log: EditLog) {
        self.assets = assets
        self.looks = looks
        self.log = log
    }

    /// The photo's size after its quarter turns, for the places of lights.
    var turnedSize: CGSize {
        let size = small?.extent.size ?? CGSize(width: 3, height: 2)
        return edit.crop.turns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    var hasChanges: Bool { edits.hasChanges(of: assets.count) }

    func open() async {
        guard source == nil else { return }
        let photo: Loaded
        switch await load(0) {
        case .success(let first): photo = first
        case .failure(let failure):
            phase = .failed(failure.text)
            return
        }
        let source = photo.source
        (self.source, small, before, caption) = (source, photo.small, photo.before, photo.caption)
        isChanged = source.isChanged
        if let look = source.edit?.look, looks.cube(look) == nil {
            problem = String(localized: "The look used last time was deleted, so it's not shown.")
        }
        // The list of edits is gone after installing the app again, but the photo still has its own.
        if let edit = source.edit { log.recover(source.asset, edit) }
        take(photo, at: 0)
        sync()
        phase = .ready
        draw()
        if !isMany {
            caption = await PhotoLibrary.caption(of: assets[0].localIdentifier)
            edits.setCaption(caption, at: 0)
        }
        await loadSamples()
    }

    func loadSamples() async {
        guard let small else { return }
        let (tiny, place) = (small.fitted(to: 200), drawnFor)
        for look in looks.looks where sampled[look.id] != place {
            guard let cube = looks.cube(look.id) else { continue }
            let sample = await Self.render(PhotoEdit(), tiny, Grade(PhotoEdit(), look: cube), context)
            // Another photo can be on screen by now.
            guard !Task.isCancelled, place == drawnFor else { return }
            (samples[look.id], sampled[look.id]) = (sample, place)
        }
    }

    func loadLensSamples(first: [LensLayer.Kind] = []) async {
        guard let small else { return }
        let (tiny, place) = (small.fitted(to: 300), drawnFor)
        let plain = Grade(PhotoEdit(), look: nil)
        for kind in first + LensLayer.Kind.allCases where lensSampled[kind] != place {
            guard !Task.isCancelled else { return }
            var edit = PhotoEdit()
            var layer = LensLayer(kind)
            layer.strength = 1
            edit.lens.layers = [layer]
            let sample = await Self.render(edit, tiny, plain, context)
            guard place == drawnFor else { return }
            (lensSamples[kind], lensSampled[kind]) = (sample, place)
        }
    }

    /// Counts the times a photo came back on screen, which can need a new drawing of the same edit.
    private var turn = 0

    /// Draws the newest change, and skips the ones it can't keep up with.
    private func draw(again: Bool = false) {
        if again { turn += 1 }
        countTones()
        guard drawing == nil, small != nil else { return }
        drawing = Task {
            var drawn: (Shown, Int)?
            while drawn?.0 != shown || drawn?.1 != turn, let small {
                let (now, nowTurn) = (shown, turn)
                let grade = await currentGrade()
                if now.isWhole {
                    if let image = await Self.renderWhole(now.edit, small, grade, context), now.place == place { whole = image }
                } else if let image = await Self.render(now.edit, small, grade, context), now.place == place {
                    // Another photo can be on screen by now.
                    picture = image
                    whole = nil
                }
                drawn = (now, nowTurn)
            }
            drawing = nil
            prepareSides()
        }
    }

    private func currentGrade() async -> Grade {
        let edit = self.edit
        if let grade, grade.color == edit.color, grade.look == edit.look, grade.strength == edit.strength { return grade.value }
        let base = edit.look.flatMap(looks.cube)
        let value = await Task.detached(priority: .userInitiated) { Grade(edit, look: base) }.value
        grade = (edit.color, edit.look, edit.strength, value)
        return value
    }

    /// The colors and the look of this edit as one table, to save as a new look.
    func combinedCube() async -> Cube {
        let edit = self.edit
        let base = edit.look.flatMap(looks.cube)
        return await Task.detached(priority: .userInitiated) { Cube(edit.color, look: base, strength: edit.strength) }.value
    }

    nonisolated private static func render(
        _ edit: PhotoEdit, _ image: CIImage, _ grade: Grade, _ context: CIContext
    ) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            let result = edit.apply(to: image, grade: grade)
            return context.createCGImage(result, from: result.extent)
        }.value
    }

    nonisolated private static func renderWhole(
        _ edit: PhotoEdit, _ image: CIImage, _ grade: Grade, _ context: CIContext
    ) async -> Whole? {
        await Task.detached(priority: .userInitiated) { () -> Whole? in
            let result = edit.apply(to: image, grade: grade)
            guard let sharp = context.createCGImage(result, from: result.extent) else { return nil }
            // Small, since a blur hides that, and it moves with every touch.
            let tiny = CIImage(cgImage: sharp).fitted(to: 400)
            let soft = tiny.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: tiny.extent)
            guard let blurred = context.createCGImage(soft, from: tiny.extent) else { return nil }
            return Whole(sharp: sharp, blurred: blurred)
        }.value
    }

    /// Returns whether it worked.
    func save(asCopy: Bool) async -> Bool {
        guard let source else { return false }
        let (edit, grade, context) = (self.edit, await currentGrade(), self.context)
        return await run {
            if asCopy {
                let copy = try await source.saveCopy(edit, grade: grade, with: context)
                await self.log.add(copy, edit)
                await MainActor.run { self.copy = copy }
            } else if edit == PhotoEdit(), source.isChanged {
                try await source.revert()
            } else {
                try await source.save(edit, grade: grade, with: context)
                await self.log.add(source.asset.localIdentifier, edit)
            }
        }
    }

    func revert() async -> Bool {
        guard let source else { return false }
        return await run { try await source.revert() }
    }

    private func run(_ work: @escaping @Sendable () async throws -> Void) async -> Bool {
        phase = .saving
        defer { phase = .ready }
        do {
            // At a lower priority, Photos opens a second connection to its database first, which can take a minute.
            try await Task.detached(priority: .userInitiated, operation: work).value
            return true
        } catch {
            // Photos asks before changing a photo, and saying no isn't a problem.
            if (error as? PHPhotosError)?.code != .userCancelled { problem = error.localizedDescription }
            return false
        }
    }
}
