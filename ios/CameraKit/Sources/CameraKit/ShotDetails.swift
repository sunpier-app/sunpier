import Foundation

/// How a photo was taken, read from the start of its JPEG or RAW file.
public struct ShotDetails: Equatable, Sendable {
    public private(set) var camera: String?
    public private(set) var lens: String?
    /// In seconds.
    public private(set) var exposure: Double?
    public private(set) var aperture: Double?
    public private(set) var iso: Int?
    /// In millimetres.
    public private(set) var focalLength: Double?
    public private(set) var fullFrameFocalLength: Int?
    /// In stops.
    public private(set) var compensation: Double?
    public private(set) var hasFlash: Bool?
    /// Everything the file says, in groups.
    public private(set) var sections: [Section] = []

    /// Nil when the file says nothing about it.
    public init?(_ data: Data) {
        guard let file = TIFFReader(photo: data) else { return nil }
        let main = file.entries(at: file.number(4, 4))
        camera = Self.name(make: main[0x10F].flatMap(file.text), model: main[0x110].flatMap(file.text))
        let photo = main[0x8769].flatMap(file.integer).map(file.entries) ?? [:]
        func positive(_ tag: Int) -> Double? { photo[tag].flatMap { file.fraction($0) }.flatMap { $0 > 0 ? $0 : nil } }
        exposure = positive(0x829A)
        aperture = positive(0x829D)
        iso = photo[0x8827].flatMap(file.integer)
        focalLength = positive(0x920A)
        fullFrameFocalLength = photo[0xA405].flatMap(file.integer).flatMap { $0 > 0 ? $0 : nil }
        // The first bit says whether it fired. The others say why.
        hasFlash = photo[0x9209].flatMap(file.integer).map { $0 & 1 == 1 }
        compensation = photo[0x9204].flatMap { file.fraction($0) }
        let notes = MakerNotes(photo[0x927C], in: file)
        lens = photo[0xA434].flatMap(file.text)
            ?? notes.lens
            ?? photo[0xA432].flatMap { Self.lens($0, in: file) }
            ?? photo[0x927C].flatMap { Self.nikonLens($0, in: file) }
        if camera == nil, exposure == nil { return nil }
        let place = main[0x8825].flatMap(file.integer).map(file.entries) ?? [:]
        sections = [
            exposureSection(photo, notes, in: file), gearSection(main, photo, notes, in: file),
            pictureSection(photo, notes, in: file), Self.placeSection(place, in: file), Self.ownerSection(main, photo, in: file),
        ].filter { !$0.rows.isEmpty }
    }

    private func exposureSection(_ photo: [Int: TIFFReader.Entry], _ notes: MakerNotes, in file: TIFFReader) -> Section {
        func value(_ tag: Int) -> Int? { photo[tag].flatMap(file.integer) }
        var section = Section("Exposure")
        section.add("Shutter speed", exposure.map(Self.time))
        section.add("Aperture", aperture.map { "ƒ/\(Self.short($0))" })
        section.add("ISO", iso.map(String.init))
        section.add("Exposure compensation", compensation.map(Self.stops))
        section.add("Mode", value(0x8822).flatMap { Self.programs[$0] })
        section.add("Bracketing", value(0xA402) == 2 ? "On" : nil)
        section.add("Metering", value(0x9207).flatMap { Self.meterings[$0] })
        section.add("Flash", value(0x9209).map(Self.flash))
        section.add("Shutter type", notes.shutter)
        section.add("Scene brightness", photo[0x9203].flatMap { file.fraction($0) }.map(Self.stops))
        return section
    }

    private func gearSection(
        _ main: [Int: TIFFReader.Entry], _ photo: [Int: TIFFReader.Entry], _ notes: MakerNotes, in file: TIFFReader
    ) -> Section {
        let focal = focalLength.map { length -> String in
            guard let whole = fullFrameFocalLength else { return "\(Self.short(length)) mm" }
            return String(localized: "\(Self.short(length)) mm (\(whole) mm in full frame)", bundle: .main)
        }
        // Stored as a power of the square root of two.
        let widest = photo[0x9205].flatMap { file.fraction($0) }.map { "ƒ/\(Self.short(pow(2, $0 / 2)))" }
        let distance = photo[0x9206].flatMap { file.fraction($0) }.flatMap { $0 > 0 && $0 < 10000 ? "\(Self.short($0)) m" : nil }
        let range = photo[0xA40C].flatMap(file.integer).flatMap { Self.distances[$0] }
        let zoom = photo[0xA404].flatMap { file.fraction($0) }.flatMap { $0 > 1 ? "\(Self.short($0))×" : nil }
        var section = Section("Camera and lens")
        section.add("Camera", camera)
        section.add("Lens", lens)
        section.add("Focal length", focal)
        section.add("Widest aperture", widest)
        section.add("Focus", notes.focus)
        section.add("Focus distance", distance ?? range)
        section.add("Digital zoom", zoom)
        section.add("Vibration reduction", notes.stabilization)
        section.add("Shutter count", notes.shutterCount.map { $0.formatted() })
        section.add("Firmware", main[0x131].flatMap(file.text))
        section.add("Serial number", photo[0xA431].flatMap(file.text))
        section.add("Lens serial number", photo[0xA435].flatMap(file.text))
        return section
    }

    private func pictureSection(_ photo: [Int: TIFFReader.Entry], _ notes: MakerNotes, in file: TIFFReader) -> Section {
        func value(_ tag: Int) -> Int? { photo[tag].flatMap(file.integer) }
        var section = Section("Picture")
        if let style = notes.style { section.add(style.name, style.value) }
        section.add("Dynamic range", notes.dynamicRange)
        section.add("White balance", notes.whiteBalance ?? value(0xA403).flatMap { [0: "Auto", 1: "Manual"][$0] })
        section.add("Light source", value(0x9208).flatMap { Self.lights[$0] })
        section.add("Contrast", value(0xA408).flatMap { Self.contrasts[$0] })
        section.add("Saturation", value(0xA409).flatMap { Self.saturations[$0] })
        section.add("Sharpness", value(0xA40A).flatMap { Self.contrasts[$0] })
        section.add("Scene", value(0xA406).flatMap { Self.scenes[$0] })
        section.add("Quality", notes.quality)
        section.add("Color space", value(0xA001).flatMap { [1: "sRGB", 65535: "Other than sRGB"][$0] })
        return section
    }

    private static func placeSection(_ place: [Int: TIFFReader.Entry], in file: TIFFReader) -> Section {
        var section = Section("Location")
        if let north = degrees(place[2], place[1], in: file), let east = degrees(place[4], place[3], in: file) {
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(5))
            section.add("Coordinates", "\(north.formatted(format)), \(east.formatted(format))")
        }
        section.add("Altitude", place[6].flatMap { file.fraction($0) }.map { "\(short($0)) m" })
        return section
    }

    private static func ownerSection(
        _ main: [Int: TIFFReader.Entry], _ photo: [Int: TIFFReader.Entry], in file: TIFFReader
    ) -> Section {
        var section = Section("Owner")
        section.add("Photographer", main[0x13B].flatMap(file.text))
        section.add("Camera owner", photo[0xA430].flatMap(file.text))
        section.add("Copyright", main[0x8298].flatMap(file.text))
        return section
    }

    /// The line photographers look for first, such as 1/50 s, ƒ/7.1, ISO 8000, 32 mm.
    public var summary: [String] {
        [
            exposure.map(Self.time), aperture.map { "ƒ/\(Self.short($0))" }, iso.map { "ISO \($0)" },
            focalLength.map { "\(Self.short($0)) mm" },
        ].compactMap(\.self)
    }

    private static func time(_ seconds: Double) -> String {
        seconds < 0.3 ? "1/\(Int((1 / seconds).rounded())) s" : "\(short(seconds)) s"
    }

    /// Makers write names like "NIKON CORPORATION" and "NIKON D5300", or "Panasonic" and "DMC-GX8".
    static func name(make: String?, model: String?) -> String? {
        guard let model else { return nil }
        guard let maker = make?.split(separator: " ").first.map(String.init) else { return model }
        // Everyone says "iPhone", not "Apple iPhone".
        if maker == "Apple" { return model }
        var short = model
        for start in ["\(maker) ", "DMC-", "DC-"] where short.lowercased().hasPrefix(start.lowercased()) {
            short.removeFirst(start.count)
        }
        let brand = Brand.allCases.first { $0.name.lowercased() == maker.lowercased() }
        return "\(brand?.name ?? maker) \(short)"
    }

    /// Four numbers: shortest and longest length, then the widest aperture at each.
    private static func lens(_ entry: TIFFReader.Entry, in file: TIFFReader) -> String? {
        let numbers = (0..<4).map { file.fraction(entry, $0) ?? 0 }
        guard entry.count == 4, numbers[0] > 0, numbers[1] > 0 else { return nil }
        func range(_ low: Double, _ high: Double) -> String { low == high ? short(low) : "\(short(low))–\(short(high))" }
        let lengths = "\(range(numbers[0], numbers[1])) mm"
        return numbers[2] > 0 && numbers[3] > 0 ? "\(lengths) ƒ/\(range(numbers[2], numbers[3]))" : lengths
    }

    /// The D5300 only names its lens in Nikon's own part of the file, which is a small TIFF file itself.
    private static func nikonLens(_ entry: TIFFReader.Entry, in file: TIFFReader) -> String? {
        let part = file.data(entry)
        guard part.starts(with: Array("Nikon\0".utf8)), let notes = TIFFReader(part.dropFirst(10)) else { return nil }
        return notes.entries(at: notes.number(4, 4))[0x84].flatMap { lens($0, in: notes) }
    }
}

/// Reads the tables that hold EXIF details, and never past the end.
struct TIFFReader {
    struct Entry {
        let type: Int
        let count: Int
        let offset: Int
        /// The number itself, for entries small enough to hold it.
        let inline: Int
    }

    private static let sizes = [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8]
    private let bytes: [UInt8]
    let isLittle: Bool

    init?(_ data: Data) {
        bytes = [UInt8](data.prefix(65536))
        isLittle = bytes.starts(with: [0x49, 0x49])
        guard isLittle || bytes.starts(with: [0x4D, 0x4D]) else { return nil }
    }

    /// For tables without the usual start, such as Fujifilm's.
    init(littleEndian data: Data) {
        bytes = [UInt8](data)
        isLittle = true
    }

    /// Tables from further into a file.
    init?(_ data: Data, isLittle: Bool) {
        guard !data.isEmpty else { return nil }
        bytes = [UInt8](data)
        self.isLittle = isLittle
    }

    /// A RAW file is one itself, and a JPEG has one inside.
    init?(photo data: Data) {
        if data.dropFirst(4).starts(with: Array("ftyp".utf8)) {
            // A HEIC also names its parts "Exif", so only the one followed by a table counts.
            let starts = ["Exif\0\0MM\0*", "Exif\0\0II*\0"].compactMap { data.range(of: Data($0.utf8))?.lowerBound }
            guard let start = starts.min() else { return nil }
            self.init(data[(start + 6)...])
            return
        }
        guard data.isJPEG else {
            self.init(data)
            return
        }
        guard let exif = data.prefix(65536).range(of: Data("Exif\0\0".utf8)) else { return nil }
        self.init(data[exif.upperBound...])
    }

    func number(_ offset: Int, _ size: Int) -> Int {
        guard offset >= 0, offset + size <= bytes.count else { return 0 }
        let part = bytes[offset..<offset + size]
        return (isLittle ? Array(part.reversed()) : Array(part)).reduce(0) { $0 << 8 | Int($1) }
    }

    func entries(at start: Int) -> [Int: Entry] {
        var found: [Int: Entry] = [:]
        for index in 0..<number(start, 2) {
            let place = start + 2 + 12 * index
            guard place + 12 <= bytes.count else { break }
            let (type, count) = (number(place + 2, 2), number(place + 4, 4))
            let fits = count * (Self.sizes[type] ?? 1) <= 4
            found[number(place, 2)] = Entry(
                type: type, count: count, offset: fits ? place + 8 : number(place + 8, 4),
                inline: number(place + 8, type == 3 ? 2 : 4)
            )
        }
        return found
    }

    func integer(_ entry: Entry) -> Int? {
        guard [3, 4].contains(entry.type), entry.count > 0 else { return nil }
        return number(entry.offset, entry.type == 3 ? 2 : 4)
    }

    func integers(_ entry: Entry) -> [Int] {
        guard entry.type == 4, entry.count < 16 else { return [] }
        return (0..<entry.count).map { number(entry.offset + 4 * $0, 4) }
    }

    /// Nil when some of it lies beyond the part that was read.
    func value(of entry: Entry) -> Data? {
        guard let size = Self.sizes[entry.type], entry.offset + size * entry.count <= bytes.count else { return nil }
        return Data(bytes[entry.offset..<entry.offset + size * entry.count])
    }

    func fraction(_ entry: Entry, _ index: Int = 0) -> Double? {
        guard [5, 10].contains(entry.type), index < entry.count else { return nil }
        func part(_ offset: Int) -> Double {
            let value = number(offset, 4)
            return entry.type == 10 ? Double(Int32(truncatingIfNeeded: value)) : Double(value)
        }
        let bottom = part(entry.offset + 8 * index + 4)
        return bottom == 0 ? nil : part(entry.offset + 8 * index) / bottom
    }

    func data(_ entry: Entry) -> Data {
        guard entry.offset < bytes.count else { return Data() }
        return Data(bytes[entry.offset..<min(bytes.count, entry.offset + entry.count)])
    }

    func text(_ entry: Entry) -> String? {
        guard entry.type == 2 else { return nil }
        let text = String(decoding: data(entry).prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
