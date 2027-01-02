import EditKit
import SwiftUI

/// Which curve is being changed.
enum CurveChannel: String, CaseIterable, Identifiable {
    case all = "Light", red = "Red", green = "Green", blue = "Blue"

    var id: Self { self }

    var path: WritableKeyPath<PhotoEdit, Curve> {
        switch self {
        case .all: \.color.curves.all
        case .red: \.color.curves.red
        case .green: \.color.curves.green
        case .blue: \.color.curves.blue
        }
    }

    var color: Color {
        switch self {
        case .all: .white
        case .red: .red
        case .green: .green
        case .blue: Color(red: 0.35, green: 0.6, blue: 1)
        }
    }
}

/// How much of the photo is how bright, in its three colors. Where all of them overlap, it's gray.
struct Histogram: View {
    let tones: Tones

    var body: some View {
        ZStack {
            Hills(heights: tones.red).fill(Color(red: 0.68, green: 0.12, blue: 0.12))
            Hills(heights: tones.green).fill(Color(red: 0.1, green: 0.58, blue: 0.14)).blendMode(.plusLighter)
            Hills(heights: tones.blue).fill(Color(red: 0.1, green: 0.2, blue: 0.68)).blendMode(.plusLighter)
        }
        .compositingGroup()
        .clipShape(.rect(cornerRadius: 4))
        .padding(6)
        .frame(width: 124, height: 62)
        .background(.black.opacity(0.5), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.15), lineWidth: 0.5) }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Histogram")
    }
}

private struct Hills: Shape {
    let heights: [Double]

    func path(in frame: CGRect) -> Path {
        Path { path in
            let step = frame.width / Double(max(1, heights.count - 1))
            path.move(to: CGPoint(x: 0, y: frame.height))
            for (index, height) in heights.enumerated() { path.addLine(to: CGPoint(x: Double(index) * step, y: frame.height * (1 - height))) }
            path.addLine(to: CGPoint(x: frame.width, y: frame.height))
            path.closeSubpath()
        }
    }
}

/// The curve of a photo, with what goes into it behind it, if wanted.
struct PhotoCurve: View {
    let model: EditorModel
    let channel: CurveChannel
    let scale: Double
    var height: Double?
    @AppStorage("showsCurveTones") private var showsTones = false

    private var tones: [Double]? {
        guard showsTones, let tones = model.curveTones else { return nil }
        return switch channel {
        case .all: tones.light
        case .red: tones.red
        case .green: tones.green
        case .blue: tones.blue
        }
    }

    var body: some View {
        CurveGraph(
            curve: Binding { model.edit[keyPath: channel.path] } set: { model.edit[keyPath: channel.path] = $0 },
            channel: channel, tones: tones, scale: scale, height: height
        )
        .task(id: showsTones ? model.curveTonesSource : nil) { if showsTones { await model.countCurveTones() } }
    }
}

/// Shows or hides the histogram behind the curve, for every photo.
struct TonesButton: View {
    @AppStorage("showsCurveTones") private var showsTones = false

    var body: some View {
        Button("Histogram behind the curve", systemImage: "chart.bar.fill") { withAnimation(.snappy) { showsTones.toggle() } }
            .labelStyle(.iconOnly)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(showsTones ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .frame(width: 34, height: 34)
            .background(.black.opacity(0.4), in: .circle)
            .contentShape(.rect.inset(by: -5))
            .buttonStyle(.plain)
            .accessibilityAddTraits(showsTones ? .isSelected : [])
            .sensoryFeedback(.selection, trigger: showsTones)
    }
}

/// The curve over the photo. Touching the line adds a point, dragging moves it, and a double tap takes it away.
struct CurveGraph: View {
    @Binding var curve: Curve
    let channel: CurveChannel
    /// The histogram behind it, or nil without one.
    let tones: [Double]?
    /// Shrinks everything as one, so that nothing moves on its own while the size changes.
    let scale: Double
    /// As wide as there is room, and this high. Nil for a square.
    var height: Double?
    @State private var held: Int?
    /// A finger rarely lands exactly on a point, which must not jump under it.
    @State private var offset = CGSize.zero
    @State private var lastTap: (index: Int, at: Date)?
    @State private var removals = 0

    static let side = 270.0
    /// What a finger needs, however small the curve is.
    private var reach: Double { 30 / scale }

    var body: some View {
        GeometryReader { space in
            let size = space.size
            ZStack {
                if let tones { Hills(heights: tones).fill(channel.color.opacity(0.28)).transition(.opacity) }
                Grid(parts: 4).stroke(.white.opacity(0.25), lineWidth: 0.5 / scale)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height))
                    path.addLine(to: CGPoint(x: size.width, y: 0))
                }
                .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1 / scale, dash: [4, 4]))
                line(in: size).stroke(channel.color, style: StrokeStyle(lineWidth: 2.5 / scale, lineCap: .round, lineJoin: .round))
                ForEach(Array(curve.points.enumerated()), id: \.offset) { index, point in
                    let width = (held == index ? 20 : 14) / scale
                    Circle()
                        .fill(held == index ? AnyShapeStyle(channel.color) : AnyShapeStyle(.black))
                        .strokeBorder(channel.color, lineWidth: 2 / scale)
                        .frame(width: width, height: width)
                        .position(place(point, in: size))
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 1)
            .contentShape(.rect.inset(by: -14 / scale))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag($0, in: size) }
                    .onEnded { end($0) }
            )
        }
        .padding(14)
        .background(height == nil ? AnyShapeStyle(.black.opacity(0.4)) : AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 20))
        .frame(width: height == nil ? Self.side : nil, height: height ?? Self.side)
        .scaleEffect(scale)
        .frame(width: height == nil ? Self.side * scale : nil, height: height ?? Self.side * scale)
        .sensoryFeedback(.selection, trigger: held)
        .sensoryFeedback(.impact, trigger: removals)
        .accessibilityElement()
        .accessibilityLabel("\(channel.rawValue.translated) curve")
        .accessibilityValue("\(curve.points.count) points")
        // Without seeing the line, brighter and darker middle tones are what most curves are for.
        .accessibilityAdjustableAction { direction in
            guard let index = curve.points.firstIndex(where: { abs($0.x - 0.5) < 0.03 }) ?? curve.add(at: 0.5) else { return }
            let point = curve.points[index]
            curve.move(index, to: .init(point.x, point.y + (direction == .increment ? 0.05 : -0.05)))
        }
    }

    private struct Grid: Shape {
        let parts: Int

        func path(in frame: CGRect) -> Path {
            Path { path in
                for part in 0...parts {
                    let share = Double(part) / Double(parts)
                    path.move(to: CGPoint(x: frame.width * share, y: 0))
                    path.addLine(to: CGPoint(x: frame.width * share, y: frame.height))
                    path.move(to: CGPoint(x: 0, y: frame.height * share))
                    path.addLine(to: CGPoint(x: frame.width, y: frame.height * share))
                }
            }
        }
    }

    private func line(in size: CGSize) -> Path {
        let places = (0...100).map { Double($0) / 100 }
        return Path { path in
            path.addLines(zip(places, curve.values(at: places)).map { place(.init($0, $1), in: size) })
        }
    }

    private func place(_ point: Curve.Point, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
    }

    private func nearest(to finger: CGPoint, in size: CGSize) -> Int? {
        let distances = curve.points.map { point -> Double in
            let place = place(point, in: size)
            return hypot(place.x - finger.x, place.y - finger.y)
        }
        guard let closest = distances.min(), closest < reach else { return nil }
        return distances.firstIndex(of: closest)
    }

    private func drag(_ touch: DragGesture.Value, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        if held == nil {
            guard let index = nearest(to: touch.startLocation, in: size) ?? curve.add(at: touch.startLocation.x / size.width) else { return }
            let place = place(curve.points[index], in: size)
            // A new point goes to the finger, and one that was there stays until the finger moves.
            offset = CGSize(width: place.x - touch.startLocation.x, height: place.y - touch.startLocation.y)
            if abs(offset.height) > reach { offset = .zero }
            held = index
        }
        guard let held, touch.translation != .zero || offset == .zero else { return }
        curve.move(held, to: .init((touch.location.x + offset.width) / size.width, 1 - (touch.location.y + offset.height) / size.height))
    }

    private func end(_ touch: DragGesture.Value) {
        defer { held = nil }
        guard let held, hypot(touch.translation.width, touch.translation.height) < 8 / scale else { return lastTap = nil }
        if let lastTap, lastTap.index == held, Date.now.timeIntervalSince(lastTap.at) < 0.45, curve.canRemove(held) {
            curve.remove(held)
            self.lastTap = nil
            removals += 1
        } else {
            lastTap = (held, .now)
        }
    }
}

/// Picks the curve, below the photo.
struct CurveChannels: View {
    let edit: PhotoEdit
    @Binding var channel: CurveChannel
    /// Only where the row has room. Otherwise it's beside the curve.
    var hasTonesButton = false
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(CurveChannel.allCases) { item in
                let isChanged = edit[keyPath: item.path] != Curve()
                Button { channel = item } label: {
                    Circle()
                        .fill(item.color.gradient)
                        .frame(width: 24, height: 24)
                        .padding(4)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 2).opacity(channel == item ? 1 : 0) }
                        .overlay(alignment: .topTrailing) { Circle().fill(.tint).frame(width: 8, height: 8).opacity(isChanged ? 1 : 0) }
                        .frame(width: 40, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue.translated)
                .accessibilityAddTraits(channel == item ? .isSelected : [])
            }
            Spacer()
            if hasTonesButton { TonesButton() }
            ViewThatFits(in: .horizontal) {
                Button("Reset curve", action: reset).fixedSize()
                Button("Reset curve", systemImage: "arrow.counterclockwise", action: reset).labelStyle(.iconOnly)
            }
            .font(.subheadline.weight(.medium))
            .disabled(edit[keyPath: channel.path] == Curve())
        }
        .frame(height: 32)
        .padding(.horizontal)
    }
}
