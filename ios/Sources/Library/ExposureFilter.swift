import SwiftUI

/// How a photo was taken, in numbers that can be filtered by.
enum ExposureNumber: String, CaseIterable {
    case iso = "ISO", aperture = "Aperture", shutter = "Shutter speed", compensation = "Exposure compensation", focalLength = "Focal length"

    /// As photographers write it. Files can say ƒ/2.8 as 2.83, and 1/60 s as 1/59.7.
    func value(of exposure: PhotoLibrary.Exposure) -> Double? {
        switch self {
        case .iso: exposure.iso.flatMap { $0 > 0 ? Double($0) : nil }
        case .aperture: exposure.aperture.flatMap { $0 > 0 ? ($0 * 10).rounded() / 10 : nil }
        case .shutter: exposure.seconds.flatMap { $0 > 0 ? $0 < 0.3 ? 1 / (1 / $0).rounded() : ($0 * 10).rounded() / 10 : nil }
        // Cameras count in thirds or halves.
        case .compensation: exposure.compensation.map { ($0 * 6).rounded() / 6 }
        case .focalLength: exposure.focalLength.flatMap { $0 >= 1 ? $0.rounded() : nil }
        }
    }

    /// Such as "ISO 200–800".
    func name(_ range: ClosedRange<Double>) -> String {
        let (low, high) = (number(range.lowerBound), number(range.upperBound))
        let numbers = low == high ? low : self == .compensation ? "\(low) – \(high)" : "\(low)–\(high)"
        return switch self {
        case .iso: "ISO \(numbers)"
        case .aperture: "ƒ/\(numbers)"
        case .shutter: "\(numbers) s"
        case .compensation: "\(numbers) EV"
        case .focalLength: "\(numbers) mm"
        }
    }

    private func number(_ value: Double) -> String {
        if self == .shutter, value < 0.3 { return "1/\(Int((1 / value).rounded()))" }
        // ISO without the dot of thousands, as on cameras.
        let text = value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
        return self == .compensation && value > 0 ? "+\(text)" : text
    }
}

/// Two knobs for the lowest and the highest. They stop at every number there is a photo of.
struct RangeSlider: View {
    private enum Knob { case lowest, highest }

    let number: ExposureNumber
    let stops: [Double]
    /// Nil takes every photo, also the ones that don't say.
    @Binding var range: ClosedRange<Double>?
    @State private var held: Knob?

    private let size = CGSize(width: 34, height: 24)
    private var last: Int { stops.count - 1 }
    private var low: Int { range.flatMap { range in stops.firstIndex { $0 >= range.lowerBound } } ?? 0 }
    private var high: Int { max(low, range.flatMap { range in stops.lastIndex { $0 <= range.upperBound } } ?? last) }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(number.rawValue.translated)
                Spacer()
                Text(number.name(stops[low]...stops[high])).monospacedDigit().foregroundStyle(range == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .font(.subheadline.weight(.medium))
            .accessibilityHidden(true)
            GeometryReader { frame in
                let step = (frame.size.width - size.width) / Double(last)
                ZStack(alignment: .leading) {
                    Capsule().fill(.fill).frame(height: 6)
                    Capsule().fill(.tint).frame(width: Double(high - low) * step + size.width, height: 6).offset(x: Double(low) * step)
                    knob(.lowest).offset(x: Double(low) * step)
                    knob(.highest).offset(x: Double(high) * step)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(SidewaysPan { start, now in
                    func stop(at x: Double) -> Double { (x - size.width / 2) / step }
                    // When both are in one place, the way the finger goes decides.
                    let isNearLow = low == high ? now < start : abs(stop(at: start) - Double(low)) < abs(stop(at: start) - Double(high))
                    let knob = held ?? (isNearLow ? .lowest : .highest)
                    held = knob
                    move(knob, to: Int(stop(at: now).rounded()))
                } ended: {
                    held = nil
                })
            }
            .frame(height: 32)
        }
    }

    private func knob(_ knob: Knob) -> some View {
        let value = stops[knob == .lowest ? low : high]
        return Capsule().fill(.white)
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .frame(width: size.width, height: size.height)
            .scaleEffect(held == knob ? 1.15 : 1)
            .animation(.snappy, value: held)
            .accessibilityElement()
            .accessibilityLabel(knob == .lowest ? Text("\(number.rawValue.translated), lowest") : Text("\(number.rawValue.translated), highest"))
            .accessibilityValue(number.name(value...value))
            .accessibilityAdjustableAction { direction in
                move(knob, to: (knob == .lowest ? low : high) + (direction == .increment ? 1 : -1))
            }
    }

    private func move(_ knob: Knob, to stop: Int) {
        let (newLow, newHigh) = knob == .lowest ? (min(max(stop, 0), high), high) : (low, max(min(stop, last), low))
        range = newLow == 0 && newHigh == last ? nil : stops[newLow]...stops[newHigh]
    }
}

/// Only starts sideways, so that a list with sliders still scrolls from everywhere.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Where the finger went down, and where it is.
    let moved: (Double, Double) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            let x = context.converter.localLocation.x
            moved(x - (context.converter.localTranslation?.x ?? 0), x)
        default: ended()
        }
    }
}
