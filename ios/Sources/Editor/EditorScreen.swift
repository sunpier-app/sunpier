import EditKit
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Looks, light and color, and cropping for one photo of the Library, or for many at once.
struct EditorScreen: View {
    /// Gets the new photo when the edit was saved as a copy.
    private var saved: (String?) -> Void = { _ in }
    /// Changes all photos, once the editor is gone.
    private var savedMany: (ManyEdits) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var model: EditorModel
    @State private var tool = Tool.looks
    /// The layer of the lens that the controls change.
    @State private var layer: UUID?
    /// No effect is chosen, so fingers move and zoom the photo.
    @State private var isLensFree = false
    @State private var lensControl = LensLayer.Control.strength
    @State private var showsOriginal = false
    @State private var asksDiscard = false
    @State private var showsCurves = false
    @State private var hasLargeCurve = false
    @State private var channel = CurveChannel.all
    @AppStorage("showsHistogram") private var showsHistogram = false
    @State private var saves = 0
    @Environment(EditClipboard.self) private var clipboard
    @Environment(\.isWide) private var isWide

    enum Tool: String, CaseIterable {
        case looks = "Looks", adjust = "Adjust", effects = "Effects", lens = "Lens", crop = "Crop", frame = "Frame"

        var symbol: String {
            switch self {
            case .looks: "camera.filters"
            case .adjust: "dial.low"
            case .effects: "sparkles"
            case .lens: "camera.aperture"
            case .crop: "crop.rotate"
            case .frame: "photo.artframe"
            }
        }
    }

    /// Whether the crop's edges can be dragged. A shape that isn't in the list was made that way.
    @State private var isFreeCrop = false
    private var cropsFreely: Bool { isFreeCrop || !CropTool.shapes.contains { $0.aspect == model.edit.crop.aspect } }

    init(asset: PHAsset, looks: LookStore, log: EditLog, saved: @escaping (String?) -> Void) {
        self.saved = saved
        _model = State(initialValue: EditorModel(assets: [asset], looks: looks, log: log))
    }

    init(assets: [PHAsset], looks: LookStore, log: EditLog, savedMany: @escaping (ManyEdits) -> Void) {
        self.savedMany = savedMany
        _model = State(initialValue: EditorModel(assets: assets, looks: looks, log: log))
    }

    var body: some View {
        NavigationStack {
            Group {
                if case .failed(let text) = model.phase {
                    ContentUnavailableView("Can't edit this photo", systemImage: "photo.badge.exclamationmark", description: Text(text))
                } else if isWide {
                    Halves {
                        photo.safeAreaInset(edge: .top, spacing: 0) { if model.isMany { PhotoStrip(model: model) } }
                    } second: { isBelow, bar in
                        panel(isBelow: isBelow, bar: bar)
                    }
                } else {
                    photo.overlay(alignment: .bottom) { curve }
                        .safeAreaInset(edge: .top, spacing: 0) { if model.isMany { PhotoStrip(model: model) } }
                        .safeAreaInset(edge: .bottom, spacing: 0) { tools }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .alwaysDark()
        .interactiveDismissDisabled()
        .task { await model.open() }
        .alert("Edit", isPresented: Binding { model.problem != nil } set: { _ in model.problem = nil }) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .sensoryFeedback(.selection, trigger: model.place)
        .sensoryFeedback(.impact, trigger: model.paused)
        .sensoryFeedback(.selection, trigger: model.edit.look)
        .sensoryFeedback(.success, trigger: saves)
        .sensoryFeedback(.success, trigger: clipboard.edit)
        .sensoryFeedback(.error, trigger: model.problem) { _, problem in problem != nil }
        .onChange(of: tool) { model.isCropping = tool == .crop }
        .onChange(of: placesLight) { model.isPlacingLight = placesLight }
        .onChange(of: showsHistogram, initial: true) { model.showsTones = showsHistogram }
    }

    private var chosenLayer: LensLayer? {
        isLensFree ? nil : model.edit.lens.layers.first { $0.id == layer } ?? model.edit.lens.layers.last
    }
    private var placesLight: Bool { light != nil }

    /// Where the chosen layer is. Every layer has its own place.
    private var light: CGPoint? {
        guard tool == .lens, let chosen = chosenLayer, chosen.kind.hasPlace, !chosen.isHidden else { return nil }
        let place = model.edit.crop.place(of: chosen, in: model.turnedSize)
        return CGPoint(x: place.x, y: 1 - place.y)
    }

    /// One finger moves the chosen effect, and two also scale and turn it, as with a sticker.
    private var handled: ((ZoomStage.Handling) -> Void)? {
        guard tool == .lens, let chosen = chosenLayer, !chosen.isHidden else { return nil }
        return { handling in
            guard let index = model.edit.lens.layers.firstIndex(where: { $0.id == chosen.id }) else { return }
            var edit = model.edit
            switch handling {
            case .startsTurning:
                if chosen.kind.controls.contains(.turn) { lensControl = .turn }
                return
            case .startsScaling:
                if chosen.kind.controls.contains(.size) { lensControl = .size }
                return
            case .turned(let degrees): edit.lens.layers[index].turn(by: degrees)
            case .scaled(let factor): edit.lens.layers[index].grow(by: factor)
            case .moved(let right, let up): model.edit.crop.move(&edit.lens.layers[index], right, up, in: model.turnedSize)
            }
            model.edit = edit
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            // A symbol, since "Cancelar" next to "Guardar" doesn't fit on a small iPhone.
            Button("Cancel", systemImage: "xmark", role: .cancel) { if model.isMany ? model.canUndo : model.hasChanges { asksDiscard = true } else { dismiss() } }
                .disabled(model.phase == .saving)
                .confirmationDialog("Discard your changes?", isPresented: $asksDiscard, titleVisibility: .visible) {
                    Button("Discard changes", role: .destructive) { dismiss() }
                }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { withAnimation(.snappy) { model.undo() } }
                .disabled(model.phase != .ready || !model.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { withAnimation(.snappy) { model.redo() } }
                .disabled(model.phase != .ready || !model.canRedo)
            Menu("More", systemImage: "ellipsis") {
                Button("Copy edit", systemImage: "doc.on.doc") { clipboard.copy(model.edit) }
                    .disabled(model.edit == PhotoEdit())
                Button("Paste edit", systemImage: "doc.on.clipboard") {
                    if let edit = clipboard.edit { withAnimation { model.paste(edit) } }
                }
                .disabled(clipboard.edit == nil)
                Divider()
                Toggle("Histogram", systemImage: "chart.bar.fill", isOn: $showsHistogram)
                Divider()
                Button("Clear all changes", systemImage: "eraser") { withAnimation { model.clear() } }
                    .disabled(model.edit == PhotoEdit() && model.paused.isEmpty)
                if model.isChanged, !model.isMany {
                    Button("Go back to the original", systemImage: "arrow.counterclockwise", role: .destructive) { finish { await model.revert() } }
                }
            }
            .disabled(model.phase != .ready)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .confirmationAction) {
            if model.phase == .saving {
                ProgressView()
            } else if model.isMany {
                Button {
                    saves += 1
                    savedMany(model.edits)
                    dismiss()
                } label: {
                    NamedLabel(name: "Save", symbol: "checkmark")
                }
                .buttonStyle(.glassProminent)
                .disabled(model.phase != .ready || model.isSwitching || !model.hasChanges)
            } else {
                Menu {
                    Button("Save to this photo", systemImage: "checkmark") { finish { await model.save(asCopy: false) } }
                    Button("Save as a copy", systemImage: "plus.square.on.square") { finish { await model.save(asCopy: true) } }
                } label: {
                    NamedLabel(name: "Save", symbol: "checkmark")
                }
                .buttonStyle(.glassProminent)
                .disabled(model.phase != .ready || !model.hasChanges)
            }
        }
    }

    /// Over the photo, so that both can be seen together.
    @ViewBuilder private var curve: some View {
        if isOnCurves {
            PhotoCurve(model: model, channel: channel, scale: hasLargeCurve ? 1 : 0.63)
                .overlay(alignment: .bottomTrailing) { TonesButton().offset(x: 42, y: -46) }
                .overlay(alignment: .bottomTrailing) {
                    Button(
                        hasLargeCurve ? "Make the curve smaller" : "Make the curve larger",
                        systemImage: hasLargeCurve ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    ) { withAnimation(.snappy) { hasLargeCurve.toggle() } }
                        .labelStyle(.iconOnly)
                        .contentTransition(.symbolEffect(.replace))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(hasLargeCurve ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.4), in: .circle)
                        .contentShape(.rect.inset(by: -5))
                        .buttonStyle(.plain)
                        .sensoryFeedback(.selection, trigger: hasLargeCurve)
                        .offset(x: 42)
                }
                .padding(.bottom, 10)
                .transition(.opacity)
        }
    }

    private func finish(_ work: @escaping () async -> Bool) {
        Task {
            guard await work() else { return }
            saves += 1
            saved(model.copy)
            dismiss()
        }
    }

    private var browsing: ZoomStage.Browsing? {
        guard model.isMany else { return nil }
        return ZoomStage.Browsing(
            before: model.side(-1), after: model.side(1), canGoBack: model.canMove(-1), canGoOn: model.canMove(1),
            go: { model.show(model.place + $0) }
        )
    }

    /// On a wide display the curve has its own place.
    private var isOnCurves: Bool { !isWide && tool == .adjust && showsCurves && model.phase == .ready }

    /// Reaches behind the buttons and tools, where a zoomed photo and the cut-off part show.
    private var photo: some View {
        GeometryReader { space in
            let covered = space.safeAreaInsets
            // Up a little, so that less of the photo is behind the curve.
            let raised = EdgeInsets(top: covered.top, leading: covered.leading, bottom: covered.bottom + (isOnCurves ? 90 : 0), trailing: covered.trailing)
            ZStack {
                if let whole = model.whole {
                    CropStage(whole: whole, crop: $model.edit.crop, isFree: cropsFreely, covered: covered).transition(.opacity)
                } else if let picture = model.picture {
                    ZoomStage(
                        picture: picture, original: model.before, covered: raised, margin: tool == .lens ? 36 : 0,
                        light: light, handled: handled, browsing: browsing, showsOriginal: $showsOriginal
                    )
                        .transition(.opacity)
                } else {
                    ProgressView().controlSize(.large)
                }
            }
            .frame(
                width: space.size.width + covered.leading + covered.trailing,
                height: space.size.height + covered.top + covered.bottom
            )
            .overlay(alignment: .topLeading) {
                if showsHistogram, tool != .crop, let tones = model.tones {
                    Histogram(tones: tones).padding(.top, covered.top + 8).padding(.leading, covered.leading + 12).transition(.opacity)
                }
            }
            .animation(.snappy, value: showsHistogram)
            .overlay(alignment: .top) {
                if showsOriginal {
                    Text("Original").font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6).glassEffect()
                        .padding(.top, covered.top + 8)
                }
            }
            .offset(x: -covered.leading, y: -covered.top)
        }
        .animation(.easeInOut(duration: 0.2), value: model.whole == nil)
        // A black frame would have no visible edge on black.
        .background(model.edit.frame.color == .black && !model.isCropping ? Color(white: 0.2) : .black)
        .animation(.easeInOut(duration: 0.2), value: model.edit.frame.color)
    }

    /// The chosen tool with everything it has, beside the photo or below it. With a bar at the side, the tools go there too, below the buttons.
    private func panel(isBelow: Bool, bar: Double) -> some View {
        let isAtSide = !isBelow && bar >= 60
        return VStack(spacing: 8) {
            Group {
                switch tool {
                case .looks: LookPicker(model: model, isPanel: true)
                case .adjust: AdjustPanel(model: model, settings: Setting.adjust, channel: $channel, isBelow: isBelow)
                case .effects: AdjustPanel(model: model, settings: Setting.effects, isBelow: isBelow).id(tool)
                case .lens: LensTool(model: model, picked: $layer, isFree: $isLensFree, control: $lensControl, chosen: chosenLayer, isPanel: true)
                case .crop: CropTool(model: model, crop: $model.edit.crop, isFree: Binding { cropsFreely } set: { isFreeCrop = $0 }, isPanel: true)
                case .frame: FrameTool(frame: $model.edit.frame, caption: model.caption)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if !isAtSide { ToolBar(tool: $tool).padding(.horizontal, 12).padding(.bottom, 4) }
        }
        .padding(.top, 12)
        // Nothing to touch lies on the fold.
        .padding(isBelow ? .top : .leading, 8)
        .background { Color.black.ignoresSafeArea() }
        .overlay(alignment: .bottomTrailing) {
            if isAtSide { ToolBar(tool: $tool, isVertical: true).frame(width: 60).offset(x: (bar + 60) / 2).padding(.bottom, 8) }
        }
        .disabled(model.phase != .ready || model.isSwitching)
    }

    private var tools: some View {
        VStack(spacing: 14) {
            Group {
                switch tool {
                case .looks: LooksTool(model: model)
                case .adjust: AdjustTool(model: model, settings: Setting.adjust, showsCurves: $showsCurves, channel: $channel).id(tool)
                case .effects: AdjustTool(model: model, settings: Setting.effects).id(tool)
                case .lens: LensTool(model: model, picked: $layer, isFree: $isLensFree, control: $lensControl, chosen: chosenLayer)
                case .crop: CropTool(model: model, crop: $model.edit.crop, isFree: Binding { cropsFreely } set: { isFreeCrop = $0 })
                case .frame: FrameTool(frame: $model.edit.frame, caption: model.caption)
                }
            }
            .frame(height: 142)
            ToolBar(tool: $tool).padding(.horizontal, 12)
        }
        .padding(.top, 12)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background {
            // Keeps the tools readable over a zoomed photo. It starts where a photo that isn't zoomed ends.
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.75), location: 0.1), .init(color: .black.opacity(0.9), location: 1)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .disabled(model.phase != .ready || model.isSwitching)
    }
}

/// The photos that are being edited together. A tap or a swipe shows how the edit looks on another one.
private struct PhotoStrip: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 6) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 6) {
                        ForEach(model.assets.indices, id: \.self) { place in
                            let isOn = place == model.place
                            Button { model.show(place) } label: {
                                AssetTile(asset: model.assets[place], showsLength: false)
                                    .frame(width: 44, height: 44)
                                    .clipShape(.rect(cornerRadius: 10))
                                    .overlay { if isOn { RoundedRectangle(cornerRadius: 10).strokeBorder(.orange, lineWidth: 2.5) } }
                                    .opacity(isOn ? 1 : 0.6)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo \(place + 1) of \(model.assets.count)")
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.center, for: .alignment)
                .frame(height: 48)
                .onChange(of: model.place) { withAnimation { scroll.scrollTo(model.place, anchor: .center) } }
            }
            Button { model.changesAll.toggle() } label: {
                HStack(spacing: 7) {
                    ZStack {
                        Circle().strokeBorder(.secondary, lineWidth: 1.5).frame(width: 22, height: 22)
                        if model.changesAll { Tick().transition(.scale.combined(with: .opacity)) }
                    }
                    .animation(.snappy(duration: 0.2), value: model.changesAll)
                    Text("Change all \(model.assets.count) photos").foregroundStyle(model.changesAll ? .primary : .secondary)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: model.changesAll)
            .accessibilityAddTraits(model.changesAll ? .isSelected : [])
            .accessibilityHint("Off, changes only go to the photo on screen. Each photo always keeps its own crop.")
        }
        .padding(.vertical, 6)
        .animation(.snappy(duration: 0.2), value: model.place)
        .disabled(model.phase != .ready)
    }
}

/// The tools in a floating glass bar, as in Photos. Tap one, or drag the shape behind the chosen one.
private struct ToolBar: View {
    @Binding var tool: EditorScreen.Tool
    var isVertical = false
    /// Where the finger is while it drags the shape. Nil the rest of the time, also when the system takes the touch away.
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var finger: CGFloat?
    /// Along the bar.
    @State private var length: CGFloat = 0

    private let tools = EditorScreen.Tool.allCases
    private var share: CGFloat { length / CGFloat(tools.count) }

    private func picked(at place: CGFloat) -> EditorScreen.Tool {
        guard share > 0 else { return tool }
        return tools[min(max(Int(place / share), 0), tools.count - 1)]
    }

    var body: some View {
        let shown = finger.map(picked(at:)) ?? tool
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let place = finger.map { min(max($0 - share / 2, 0), length - share) } ?? share * CGFloat(tools.firstIndex(of: tool) ?? 0)
        layout {
            ForEach(tools, id: \.self) { item in
                let isOn = item == shown
                Button { withAnimation(.snappy) { tool = item } } label: {
                    VStack(spacing: 1) {
                        Image(systemName: item.symbol).font(.system(size: 20, weight: .medium)).frame(height: 24)
                        Text(item.rawValue.translated).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    // As wide as the screen allows, so that the chosen one is a pill and not a circle.
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue.translated)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .background(alignment: isVertical ? .top : .leading) {
            Capsule().fill(.fill.secondary)
                .frame(width: isVertical ? nil : share, height: isVertical ? share : nil)
                .scaleEffect(finger == nil ? 1 : 1.08)
                .offset(x: isVertical ? 0 : place, y: isVertical ? place : 0)
        }
        .onGeometryChange(for: CGFloat.self) { isVertical ? $0.size.height : $0.size.width } action: { length = $0 }
        .highPriorityGesture(DragGesture(minimumDistance: 6)
            .updating($finger) { drag, finger, transaction in
                transaction.animation = .snappy(duration: 0.15)
                finger = isVertical ? drag.location.y : drag.location.x
            }
            // The tool changes when the finger lets go, as in Apple's bars.
            .onEnded { drag in withAnimation(.snappy) { tool = picked(at: isVertical ? drag.location.y : drag.location.x) } })
        .sensoryFeedback(.selection, trigger: shown)
        .padding(4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// The edge of what is kept, and lines to line things up with while it moves.
struct CropGuides: View {
    let crop: Crop
    /// How many parts the lines cut each side into. Nil while nothing moves.
    @State private var parts: Int?

    var body: some View {
        ZStack {
            // Dark below white, to be seen on any photo.
            ForEach([3, 9], id: \.self) { count in
                ZStack {
                    GridLines(parts: count).stroke(.black.opacity(0.3), lineWidth: 1.5)
                    GridLines(parts: count).stroke(.white.opacity(count == 3 ? 0.85 : 0.6), lineWidth: count == 3 ? 0.8 : 0.5)
                }
                .opacity(parts == count ? 1 : 0)
            }
            Rectangle().strokeBorder(.white, lineWidth: 1)
            Corners().stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .square)).padding(-2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: crop) { old, new in
            if old.angle != new.angle || old.vertical != new.vertical || old.horizontal != new.horizontal {
                show(9)
            } else if old.zoom != new.zoom || old.x != new.x || old.y != new.y {
                show(3)
            }
        }
        .task(id: crop) {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { parts = nil } }
        }
    }

    private func show(_ count: Int) {
        if parts != count { withAnimation(.easeOut(duration: 0.15)) { parts = count } }
    }
}

private struct GridLines: Shape {
    let parts: Int

    func path(in frame: CGRect) -> Path {
        Path { path in
            for line in 1..<parts {
                let share = Double(line) / Double(parts)
                path.move(to: CGPoint(x: frame.minX + frame.width * share, y: frame.minY))
                path.addLine(to: CGPoint(x: frame.minX + frame.width * share, y: frame.maxY))
                path.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * share))
                path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * share))
            }
        }
    }
}

private struct Corners: Shape {
    func path(in frame: CGRect) -> Path {
        let length = min(22, frame.width / 4, frame.height / 4)
        return Path { path in
            for (x, inX) in [(frame.minX, length), (frame.maxX, -length)] {
                for (y, inY) in [(frame.minY, length), (frame.maxY, -length)] {
                    path.move(to: CGPoint(x: x + inX, y: y))
                    path.addLine(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x, y: y + inY))
                }
            }
        }
    }
}

private struct Setting: Identifiable {
    let name: String
    let symbol: String
    let path: WritableKeyPath<PhotoEdit, Double>
    var range = -1.0...1.0
    var id: String { name }

    @MainActor static let effects = [
        Setting(name: "Haze", symbol: "cloud.fog", path: \.effects.haze),
        Setting(name: "Glow", symbol: "sparkles", path: \.effects.glow, range: 0...1),
        Setting(name: "Halation", symbol: "lightbulb", path: \.effects.halation, range: 0...1),
        Setting(name: "Light leak", symbol: "sun.horizon", path: \.effects.leak, range: 0...1),
        Setting(name: "Grain", symbol: "circle.dotted", path: \.effects.grain, range: 0...1),
        Setting(name: "Vignette", symbol: "camera.filters", path: \.vignette),
    ]

    @MainActor static let adjust = [
        Setting(name: "Exposure", symbol: "plusminus.circle", path: \.color.exposure),
        Setting(name: "Contrast", symbol: "circle.lefthalf.filled", path: \.color.contrast),
        Setting(name: "Highlights", symbol: "sun.max", path: \.color.highlights),
        Setting(name: "Shadows", symbol: "moon", path: \.color.shadows),
        Setting(name: "Whites", symbol: "circle", path: \.color.whites),
        Setting(name: "Blacks", symbol: "circle.fill", path: \.color.blacks),
        Setting(name: "Warmth", symbol: "thermometer.medium", path: \.color.warmth),
        Setting(name: "Tint", symbol: "drop.halffull", path: \.color.tint),
        Setting(name: "Vibrance", symbol: "wand.and.sparkles", path: \.color.vibrance),
        Setting(name: "Saturation", symbol: "paintpalette", path: \.color.saturation),
        Setting(name: "Clarity", symbol: "circle.hexagongrid", path: \.clarity),
        Setting(name: "Sharpness", symbol: "triangle", path: \.sharpness, range: 0...1),
    ]
}

/// Every slider of a tool at once, for a wide display. With curves, the curve stays in sight while the sliders scroll.
private struct AdjustPanel: View {
    let model: EditorModel
    let settings: [Setting]
    /// Nil for tools without curves.
    var channel: Binding<CurveChannel>?
    /// Low and wide, so the curve is beside the sliders.
    let isBelow: Bool

    var body: some View {
        let layout = isBelow ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            if let channel {
                VStack(spacing: 8) {
                    PhotoCurve(model: model, channel: channel.wrappedValue, scale: 1, height: 210)
                        .padding(.horizontal)
                    CurveChannels(edit: model.edit, channel: channel, hasTonesButton: true) { model.edit[keyPath: channel.wrappedValue.path] = Curve() }
                }
            }
            ScrollView {
                VStack(spacing: 4) {
                    if channel != nil { AutoSlider(model: model, showsName: true) }
                    ForEach(settings) { LabeledSlider(model: model, name: $0.name, path: $0.path, range: $0.range, showsName: true) }
                }
                .padding(.bottom)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// The name of a slider in a list of them.
private struct SliderName: View {
    let name: String

    var body: some View {
        Text(name.translated).font(.subheadline).lineLimit(1).minimumScaleFactor(0.75).frame(width: 92, alignment: .leading).accessibilityHidden(true)
    }
}

private struct AdjustTool: View {
    let model: EditorModel
    let settings: [Setting]
    /// Nil for tools without curves.
    var showsCurves: Binding<Bool>?
    var channel: Binding<CurveChannel>?
    @State private var picked: String?

    private var isOnCurves: Bool { showsCurves?.wrappedValue == true }
    private var chosen: String? { isOnCurves ? nil : picked ?? settings[0].name }
    private var isOnAuto: Bool { chosen == "Auto" }

    /// Turns it on, and with another tap off. Coming from another tool only shows its slider.
    private func tapAuto() {
        let wasOnAuto = isOnAuto
        picked = "Auto"
        showsCurves?.wrappedValue = false
        if model.autoAmount == nil { model.setAuto(1) } else if wasOnAuto { model.setAuto(nil) }
    }

    private func tile(_ name: String, _ symbol: String, isOn: Bool, isPaused: Bool, isChanged: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.title3)
                .opacity(isPaused ? 0.35 : 1)
                .frame(width: 46, height: 46)
                .background(isOn ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.fill.tertiary), in: .circle)
                .overlay(alignment: .topTrailing) {
                    if isPaused {
                        Circle().strokeBorder(.tint, lineWidth: 1.5).frame(width: 8, height: 8)
                    } else if isChanged {
                        Circle().fill(.tint).frame(width: 8, height: 8)
                    }
                }
            Text(name.translated).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(width: 64)
        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
    }

    var body: some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    if let showsCurves {
                        Button { withAnimation(.snappy) { tapAuto() } } label: {
                            tile("Auto", "wand.and.stars", isOn: isOnAuto, isPaused: false, isChanged: model.autoAmount ?? 0 > 0)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOnAuto ? .isSelected : [])
                        .accessibilityValue(model.autoAmount == nil ? "Off".translated : "On".translated)
                        .sensoryFeedback(.selection, trigger: model.autoAmount == nil)
                        Button { withAnimation(.snappy) { showsCurves.wrappedValue = true } } label: {
                            tile("Curves", "point.topleft.down.to.point.bottomright.curvepath", isOn: isOnCurves, isPaused: false, isChanged: model.edit.color.curves != Curves())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOnCurves ? .isSelected : [])
                    }
                    ForEach(settings) { setting in
                        let isOn = chosen == setting.name
                        let isPaused = model.paused[setting.path] != nil
                        Button {
                            picked = setting.name
                            withAnimation(.snappy) { showsCurves?.wrappedValue = false }
                        } label: {
                            tile(setting.name, setting.symbol, isOn: isOn, isPaused: isPaused, isChanged: model.edit[keyPath: setting.path] != 0)
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture(count: 2).onEnded { model.togglePause(setting.path) })
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)
            if let channel, isOnCurves {
                CurveChannels(edit: model.edit, channel: channel) { model.edit[keyPath: channel.wrappedValue.path] = Curve() }
            } else if isOnAuto {
                AutoSlider(model: model)
            } else if let setting = settings.first(where: { $0.name == chosen }) {
                LabeledSlider(model: model, name: setting.name, path: setting.path, range: setting.range)
            }
        }
    }
}

/// How much of Auto is used. In the middle is what it found best.
private struct AutoSlider: View {
    let model: EditorModel
    var showsName = false
    @State private var isTouched = false

    private static let magnet = Magnet(range: 0...2, usual: 1)
    private var amount: Double { model.autoAmount ?? 0 }

    var body: some View {
        HStack(spacing: 14) {
            if showsName { SliderName(name: "Auto") }
            Slider(value: Binding { Self.magnet.place(of: amount) } set: { model.setAuto(Self.magnet.value(at: $0)) }, in: 0...2) {
                Text("Auto")
            } onEditingChanged: { isTouched = $0 }
            .sensoryFeedback(.selection, trigger: amount == 1) { _, isUsual in isUsual && isTouched }
            Button(model.autoAmount == nil ? "Off".translated : (amount * 100).formatted(.number.precision(.fractionLength(0)))) { model.setAuto(1) }
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
                .accessibilityLabel("Set \("Auto".translated) back")
        }
        .frame(height: showsName ? 40 : 32)
        .padding(.horizontal)
    }
}

private struct CropTool: View {
    let model: EditorModel
    @Binding var crop: Crop
    @Binding var isFree: Bool
    /// With room for all three sliders.
    var isPanel = false
    @State private var slant = Slant.straighten

    private enum Slant: String, CaseIterable {
        case straighten = "Straighten", vertical = "Vertical", horizontal = "Horizontal"

        var symbol: String {
            switch self {
            case .straighten: "level"
            case .vertical: "trapezoid.and.line.vertical"
            case .horizontal: "trapezoid.and.line.horizontal"
            }
        }

        var path: WritableKeyPath<PhotoEdit, Double> {
            switch self {
            case .straighten: \.crop.angle
            case .vertical: \.crop.vertical
            case .horizontal: \.crop.horizontal
            }
        }
    }

    static let shapes: [(name: String, aspect: Double?)] = [
        ("Original", nil), ("Square", 1), ("4:5", 4.0 / 5), ("9:16", 9.0 / 16), ("3:4", 3.0 / 4),
        ("16:9", 16.0 / 9), ("3:2", 3.0 / 2),
    ]

    var body: some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    action("Turn right", "rotate.right") { withAnimation { if isFree { crop.turnWithFrame() } else { crop.turns = (crop.turns + 1) % 4 } } }
                    action("Flip", "arrow.left.and.right.righttriangle.left.righttriangle.right") { crop.isFlipped.toggle() }
                    Divider().frame(height: 18).padding(.horizontal, 6)
                    ForEach(Self.shapes, id: \.name) { shape in
                        ChoiceButton(name: shape.name, isOn: !isFree && crop.aspect == shape.aspect) { pick(shape.aspect) }
                        if shape.aspect == nil { ChoiceButton(name: "Free", isOn: isFree) { isFree = true } }
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)
            if isPanel {
                ForEach(Slant.allCases, id: \.self) { slider($0) }
            } else {
                HStack(spacing: 2) {
                    ForEach(Slant.allCases, id: \.self) { item in
                        ChoiceButton(name: item.rawValue, symbol: item.symbol, isOn: slant == item) { slant = item }
                    }
                }
                slider(slant)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: crop.turns)
        .sensoryFeedback(.impact(weight: .light), trigger: crop.isFlipped)
        .sensoryFeedback(.selection, trigger: isFree)
        // Dragging the edges changes the shape all the time, and has its own feedback.
        .sensoryFeedback(.selection, trigger: crop.aspect) { _, _ in !isFree }
    }

    private func slider(_ slant: Slant) -> some View {
        let isAngle = slant == .straighten
        return LabeledSlider(model: model, name: slant.rawValue, path: slant.path, range: isAngle ? -20...20 : -1...1, unit: isAngle ? "°" : "", showsName: isPanel)
    }

    private func pick(_ aspect: Double?) {
        // A free crop's size and place belong to its own shape.
        if isFree { (crop.zoom, crop.x, crop.y) = (1, 0, 0) }
        crop.aspect = aspect
        isFree = false
    }

    private func action(_ name: LocalizedStringKey, _ symbol: String, work: @escaping () -> Void) -> some View {
        Button(action: work) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 42, height: 40).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// A border, its shape, and how the photo was taken.
private struct FrameTool: View {
    @Binding var frame: Frame
    /// Nil when the photo's file doesn't say.
    let caption: Frame.Caption?

    private static let shapes: [(name: String, aspect: Double?)] = [("Photo", nil), ("4:5", 4.0 / 5), ("Square", 1), ("9:16", 9.0 / 16)]

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 2) {
                ChoiceButton(name: "None", isOn: frame.color == nil) { frame = Frame() }
                ChoiceButton(name: "White", isOn: frame.color == .white) { frame.color = .white }
                ChoiceButton(name: "Black", isOn: frame.color == .black) { frame.color = .black }
            }
            HStack(spacing: 2) {
                ForEach(Self.shapes, id: \.name) { shape in
                    ChoiceButton(name: shape.name, isOn: frame.color != nil && frame.aspect == shape.aspect) { frame.aspect = shape.aspect }
                }
            }
            .disabled(frame.color == nil)
            Toggle("Camera and settings", isOn: Binding { frame.caption != nil } set: { frame.caption = $0 ? caption : nil })
                .disabled(frame.color == nil || caption == nil && frame.caption == nil)
                .padding(.horizontal, 24)
        }
        .sensoryFeedback(.selection, trigger: frame.color)
        .sensoryFeedback(.selection, trigger: frame.aspect)
    }
}

/// A slider with its name and number. Tapping the number sets it back, and a double tap on the slider turns it off and on.
struct LabeledSlider: View {
    let model: EditorModel
    let name: String
    let path: WritableKeyPath<PhotoEdit, Double>
    let range: ClosedRange<Double>
    var unit = ""
    /// Where it starts, and goes back to.
    var usual = 0.0
    /// Whether a double tap turns it off. Otherwise that sets it back.
    var canPause = true
    /// In a list of sliders, which all look the same.
    var showsName = false

    /// Tapping nudges a slider a little. These undo that when it was a double tap.
    @State private var touched: (value: Double, at: Date)?
    @State private var quietUntil = Date.distantPast
    @State private var toggles = 0
    @State private var isTouched = false
    /// Where the finger holds the knob. Moving it from there would make it hit the end, and vibrate, over and over.
    @State private var held: Double?

    private var magnet: Magnet { Magnet(range: range, usual: usual) }
    private var isUsual: Bool { model.edit[keyPath: path] == usual }
    private var isPaused: Bool { model.paused[path] != nil }

    private func slide(to value: Double) {
        guard Date.now > quietUntil else { return }
        let nudge = 0.03 * (range.upperBound - range.lowerBound)
        if isPaused, abs(value - model.edit[keyPath: path]) < nudge { return }
        model.set(path, to: value)
    }

    private func toggle() {
        (isTouched, held) = (false, nil)
        guard canPause else {
            model.set(path, to: usual)
            (touched, quietUntil, toggles) = (nil, .now + 0.3, toggles + 1)
            return
        }
        if !isPaused, let touched, Date.now.timeIntervalSince(touched.at) < 1 { model.set(path, to: touched.value) }
        model.togglePause(path)
        touched = nil
        quietUntil = .now + 0.3
        // A slider ignores a new value while it's being touched, so a new one takes its place.
        toggles += 1
    }

    private var number: String {
        if isPaused { return "Off".translated }
        let value = model.edit[keyPath: path]
        let shown = unit.isEmpty ? value * 100 : value
        return (shown > 0.5 && range.lowerBound < 0 ? "+" : "") + shown.formatted(.number.precision(.fractionLength(0))) + unit
    }

    var body: some View {
        HStack(spacing: 14) {
            if showsName { SliderName(name: name) }
            Slider(value: Binding { held ?? magnet.place(of: model.edit[keyPath: path]) } set: {
                if isTouched { held = $0 }
                slide(to: magnet.value(at: $0))
            }, in: range) {
                Text(name.translated)
            } onEditingChanged: { isTouched in
                self.isTouched = isTouched
                guard isTouched else {
                    held = nil
                    // The knob stops under the finger, so a new slider puts it on the usual value.
                    // Not after a tap, or while turned off, since a new slider forgets the first of two taps.
                    if isUsual, !isPaused, let touched, Date.now.timeIntervalSince(touched.at) > 0.3 { toggles += 1 }
                    return
                }
                // The first of two taps has the value from before both.
                if let touched, Date.now.timeIntervalSince(touched.at) < 0.6 { return }
                touched = (model.edit[keyPath: path], .now)
            }
            .id(toggles)
            .simultaneousGesture(TapGesture(count: 2).onEnded(toggle))
            .sensoryFeedback(.selection, trigger: isUsual) { _, isUsual in isUsual && isTouched }
            Button(number) { if isPaused { model.togglePause(path) } else { model.set(path, to: usual) } }
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
                .accessibilityLabel(isPaused ? "Turn \(name.translated) on" : "Set \(name.translated) back")
        }
        .frame(height: showsName ? 40 : 32)
        .padding(.horizontal)
    }
}
