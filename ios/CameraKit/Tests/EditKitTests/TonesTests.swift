import CoreImage
import Testing

@testable import EditKit

struct TonesTests {
    private func gray(_ value: Float, _ count: Int = 100) -> [SIMD3<Float>] { Array(repeating: SIMD3(repeating: value), count: count) }
    private func peak(_ list: [Double]) -> Int { list.firstIndex(of: list.max()!)! }

    @Test func darkIsOnTheLeftAndBrightOnTheRight() {
        #expect(peak(Tones(gray(0.1)).red) == 6)
        #expect(peak(Tones(gray(0.9)).red) == 57)
    }

    @Test func eachColorHasItsOwn() {
        let tones = Tones(Array(repeating: SIMD3(0.9, 0.5, 0.1), count: 100))
        #expect(peak(tones.red) == 57)
        #expect(peak(tones.green) == 32)
        #expect(peak(tones.blue) == 6)
    }

    @Test func editsMoveIt() throws {
        let context = CIContext()
        let photo = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 200))
        func middle(_ edit: PhotoEdit) throws -> Int {
            peak(try #require(Tones(of: edit.apply(to: photo, grade: Grade(edit, look: nil)), with: context)).green)
        }
        var bright = PhotoEdit()
        bright.color.exposure = 0.5
        var curved = PhotoEdit()
        curved.color.curves.all = Curve((0, 0), (0.5, 0.2), (1, 1))
        #expect(try middle(bright) > middle(PhotoEdit()))
        #expect(try middle(curved) < middle(PhotoEdit()))
    }

    @Test func aBurntOutSkyDoesNotFlattenTheRest() {
        let tones = Tones(gray(1, 10000) + gray(0.4, 100))
        #expect(tones.red[25] == 1)
        #expect(tones.red.allSatisfy { (0...1).contains($0) })
    }
}

struct CurveTonesTests {
    private func gray(_ value: Float, _ count: Int = 100) -> [SIMD3<Float>] { Array(repeating: SIMD3(repeating: value), count: count) }
    private func peak(_ list: [Double]) -> Int { list.firstIndex(of: list.max()!)! }

    @Test func darkIsOnTheLeftAndBrightOnTheRight() {
        #expect(peak(CurveTones(gray(0.1), after: ColorEdit()).light) == 6)
        #expect(peak(CurveTones(gray(0.9), after: ColorEdit()).light) == 57)
    }

    @Test func theLightCurveMovesOnlyTheColors() {
        var color = ColorEdit()
        color.curves.all = Curve((0, 0), (0.5, 0.8), (1, 1))
        let tones = CurveTones(gray(0.5), after: color)
        #expect(peak(tones.light) == 32)
        #expect(peak(tones.red) > 48)
        // A color's own curve doesn't move what it gets.
        color.curves.red = Curve((0, 0), (0.5, 0.2), (1, 1))
        #expect(CurveTones(gray(0.5), after: color) == tones)
    }

    @Test func slidersMoveIt() {
        var color = ColorEdit()
        color.exposure = 0.5
        #expect(peak(CurveTones(gray(0.4), after: color).light) > peak(CurveTones(gray(0.4), after: ColorEdit()).light))
    }

    @Test func aBurntOutSkyDoesNotFlattenTheRest() {
        let tones = CurveTones(gray(1, 10000) + gray(0.4, 100), after: ColorEdit())
        #expect(tones.light[25] == 1)
        #expect(tones.light.allSatisfy { (0...1).contains($0) })
    }
}
