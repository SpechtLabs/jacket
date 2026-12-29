import CoreGraphics
import PodDevice

/// What an iPod looks like from the front, in millimetres and colours. The app draws it from this.
///
/// The outer sizes are the ones Apple published, the screen sizes follow from diagonal and pixels. Where the screen and
/// the controls sit is measured on pictures and rounded; the colours are picked by eye.
public struct PodLook: Sendable, Equatable {
    /// A colour as 0xRRGGBB.
    public typealias Paint = UInt32

    public enum Shape: Sendable, Equatable {
        /// A flat front in a polished steel back, whose rim shows.
        case plate
        /// One piece of metal, rounded to the sides and cut off at the ends.
        case tube
    }

    /// A wheel or ring: its middle, and the diameters of all of it and of the button inside.
    public struct Wheel: Sendable, Equatable {
        public var centre: CGPoint, diameter: Double, button: Double
        public var frame: CGRect { CGRect(x: centre.x - diameter / 2, y: centre.y - diameter / 2, width: diameter, height: diameter) }
    }

    public enum Controls: Sendable, Equatable {
        /// The buttons are under the wheel, their signs printed on it.
        case clickWheel(Wheel)
        /// Four buttons in a ring around a smaller scroll wheel.
        case ring(Wheel, scroll: Double)
        /// Four round buttons in a row above the wheel.
        case row(y: Double, diameter: Double, pitch: Double, Wheel)
        /// The shuffle's ring: louder and quieter, back and forth, and play in the middle.
        case pad(Wheel)
        case home(Wheel)
        /// The third shuffle has nothing to press, only a clip.
        case clip(CGRect)
        /// Everything happens on the screen.
        case none
    }

    public enum Display: Sendable { case colour, monochrome }
    /// What goes into its bottom end.
    public enum Plug: Sendable { case dock, lightning, none }

    public var size: CGSize, corner: Double, shape = Shape.plate
    /// The frame around the screen and the part of it that lights up. Nil for an iPod without a screen.
    public var window: CGRect?, windowCorner = 1.4, screen: CGRect?, display = Display.colour
    public var controls: Controls
    /// Buttons and switches that stick out at the top: from where to where.
    public var top: [ClosedRange<Double>] = []
    /// Where the first shuffle's cap begins.
    public var seam: Double?
    public var plug = Plug.dock
    public var front: Paint = 0xD9DADC, edge: Paint = 0xF8F8F8, glass: Paint = 0x0A0A0A, wheel: Paint = 0xF8F8F8, sign: Paint = 0x85868A, button: Paint = 0xD9DADC

    /// The sign on the button in the middle of the shuffle's ring, which has the colour of the case.
    public var playSign: Paint {
        let light = 0.299 * Double(button >> 16 & 255) + 0.587 * Double(button >> 8 & 255) + 0.114 * Double(button & 255)
        return light > 200 ? 0x55565A : 0xF4F4F4
    }

    /// The size the screen's content is laid out in, in points; it's scaled to fit.
    public var canvas: CGSize {
        guard let screen else { return .zero }
        let width: Double = screen.height > screen.width ? 240 : 320
        return CGSize(width: width, height: (width * screen.height / screen.width).rounded())
    }

    /// Points per millimetre where a classic would be `height` points tall. Small iPods look small, but not as small as
    /// they are, or nobody could read their screens.
    public func scale(fitting height: Double) -> Double {
        min(height / (103.5 * size.height).squareRoot(), height * 0.66 / size.width)
    }
}

extension PodLook {
    /// The drawing for a generation in one of its colours. Without a colour it's the plain silver or white one.
    public init(_ generation: PodModel.Generation, _ finish: PodModel.Finish? = nil) {
        self.init(shapeOf: generation)
        paint(generation, finish ?? generation.plainFinish)
    }

    private init(shapeOf generation: PodModel.Generation) {
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        func wheel(_ x: Double, _ y: Double, _ diameter: Double, _ button: Double) -> Wheel { Wheel(centre: CGPoint(x: x, y: y), diameter: diameter, button: button) }
        switch generation {
        case .first, .second, .firstOrSecond:
            self.init(size: CGSize(width: 61.8, height: 102.1), corner: 3.4, window: box(9.6, 4.6, 42.6, 34.5), screen: box(10.6, 5.6, 40.6, 32.5), display: .monochrome,
                      controls: .ring(wheel(30.9, 70, 52.4, 15), scroll: 41.6), plug: .none)
        case .third:
            self.init(size: CGSize(width: 61, height: 104.1), corner: 6.4, window: box(9.2, 5.2, 42.6, 34.5), screen: box(10.2, 6.2, 40.6, 32.5), display: .monochrome,
                      controls: .row(y: 48.4, diameter: 9.4, pitch: 12.6, wheel(30.5, 76, 38.6, 14)))
        case .fourth, .photo:
            self.init(size: CGSize(width: 61, height: 104.1), corner: 6.4, window: box(9.4, 6.1, 42.2, 34.1), screen: box(10.2, 6.9, 40.6, 32.5), display: generation == .photo ? .colour : .monochrome,
                      controls: .clickWheel(wheel(30.5, 70, 43.6, 14.4)))
        case .fifth, .fifthLate, .fifthAny, .classic2007, .classic2008, .classic2009, .classicAny, .unknown:
            self.init(size: CGSize(width: 61.8, height: 103.5), corner: 5.2, window: box(4.4, 4.4, 53, 40.8), screen: box(5.5, 5.7, 50.8, 38.1),
                      controls: .clickWheel(wheel(30.9, 74, 38.4, 14)))
        case .mini1, .mini2, .miniAny:
            self.init(size: CGSize(width: 50.8, height: 91.4), corner: 0.9, shape: .tube, window: box(8, 5.8, 34.8, 28), screen: box(8.8, 6.6, 33.2, 26.4), display: .monochrome,
                      controls: .clickWheel(wheel(25.4, 62.8, 38.4, 13)))
        case .nano1:
            self.init(size: CGSize(width: 40, height: 90), corner: 3.6, window: box(3.8, 3.9, 32.4, 25.3), screen: box(4.75, 5.1, 30.5, 22.9),
                      controls: .clickWheel(wheel(20, 58.7, 31, 13)))
        case .nano2:
            self.init(size: CGSize(width: 40, height: 90), corner: 0.9, shape: .tube, window: box(3.8, 4.4, 32.4, 25.3), screen: box(4.75, 5.6, 30.5, 22.9),
                      controls: .clickWheel(wheel(20, 58.4, 30.6, 13)))
        case .nano3:
            self.init(size: CGSize(width: 52.3, height: 69.8), corner: 4.8, window: box(3.9, 3.8, 44.5, 32.8), screen: box(5.85, 4.95, 40.6, 30.5),
                      controls: .clickWheel(wheel(26.15, 52.6, 27, 12)))
        case .nano4:
            self.init(size: CGSize(width: 38.7, height: 90.7), corner: 1.6, shape: .tube, window: box(2.9, 3, 32.9, 44), screen: box(4.1, 4.7, 30.5, 40.6),
                      controls: .clickWheel(wheel(19.35, 68, 28.4, 12.4)))
        case .nano5:
            self.init(size: CGSize(width: 38.7, height: 90.7), corner: 1.6, shape: .tube, window: box(2.9, 3, 32.9, 50.2), screen: box(4.4, 4.7, 29.9, 46.8),
                      controls: .clickWheel(wheel(19.35, 71.6, 26, 12)))
        case .nano6:
            self.init(size: CGSize(width: 40.9, height: 37.5), corner: 1.4, shape: .tube, window: box(1.9, 0.6, 37.1, 36.3), windowCorner: 4, screen: box(6.6, 4.9, 27.7, 27.7),
                      controls: .none, top: [1.7...5.5, 10.3...14.3, 29.6...38.2])
        case .nano7:
            self.init(size: CGSize(width: 39.6, height: 76.5), corner: 2.8, window: box(1.6, 1.4, 36.4, 73.7), windowCorner: 1.8, screen: box(4.7, 5.6, 30.2, 54.3),
                      controls: .home(wheel(19.8, 67.4, 9.2, 4.2)), top: [29.4...36.4], plug: .lightning)
        case .shuffle1:
            self.init(size: CGSize(width: 24.9, height: 83.8), corner: 4, controls: .pad(wheel(12.45, 22.4, 21.6, 13.4)), seam: 69.4, plug: .none)
        case .shuffle2:
            self.init(size: CGSize(width: 41.2, height: 27.3), corner: 1, shape: .tube, controls: .pad(wheel(26.2, 14, 22.6, 14.2)), top: [4.6...9.6, 30.6...36.6], plug: .none)
        case .shuffle3:
            self.init(size: CGSize(width: 17.5, height: 45.2), corner: 0.9, shape: .tube, controls: .clip(box(2, 4, 13.5, 37.6)), top: [10.4...14.4], plug: .none)
        case .shuffle4:
            self.init(size: CGSize(width: 31.6, height: 29), corner: 1.4, shape: .tube, controls: .pad(wheel(15.8, 14.6, 24.4, 15.4)), top: [3.2...8.8, 13.6...16.6, 25.2...28], plug: .none)
        }
    }

    private mutating func paint(_ generation: PodModel.Generation, _ finish: PodModel.Finish) {
        let isDark = [.black, .u2, .slate, .graphite, .spaceGray].contains(finish.colour)
        front = Self.front(generation, finish)
        button = front
        edge = isDark ? 0x77787C : 0xF8F8F8
        if finish.colour == .black { wheel = 0x141415; sign = 0xD6D6D8 }
        switch generation {
        case .first, .second, .firstOrSecond, .third:
            wheel = 0xEDEEEF; button = 0xF6F6F6; sign = 0x8E8F93; edge = 0xC9CACD; glass = 0x6E716E
        case .fourth, .photo, .fifth, .fifthLate, .fifthAny, .nano1:
            // Plastic: a grey wheel on the white ones, signs in white.
            if display == .monochrome { glass = isDark ? 0x050505 : 0x7E817E }
            wheel = isDark ? 0x343537 : 0xCBCCCF; sign = isDark ? 0xE4E4E6 : 0xFDFDFD; button = isDark ? 0x121213 : 0xF9F9F9
            if finish.colour == .u2 { wheel = 0xB3141D; sign = 0xF3DADB }
            if !isDark { edge = 0xD2D3D6 }
        case .mini1, .mini2, .miniAny:
            wheel = 0xF1F2F3; button = 0xF6F7F7; glass = 0x6E716E
            // On the second mini the signs have the colour of the case.
            if generation == .mini2, let own: Paint = [.blue: 0x3F8DB5, .pink: 0xCC6F97, .green: 0x7DA83F][finish.colour] { sign = own }
        case .nano3: if !isDark { edge = 0xC4C6CA }
        case .nano7:
            // White around the screen, except on the dark ones.
            glass = isDark ? 0x0A0A0A : 0xF7F7F7; edge = isDark ? 0x8C8D91 : 0xF0F0F0; button = glass; sign = isDark ? 0x77787C : 0xB9BABD; wheel = glass
        case .shuffle1:
            wheel = 0xE3E4E6; button = 0xFAFAFA; sign = 0x9C9DA1; edge = 0xD8D9DC
        case .shuffle2:
            wheel = 0xF6F6F7; sign = 0x8A8B8F
        case .shuffle3:
            // The clip is polished steel on all of them.
            wheel = 0xE6E7E9; button = 0x3A3B3E
        case .shuffle4:
            // Silver, slate and space gray came with a black ring.
            let hasBlackRing = isDark || finish.colour == .silver
            wheel = hasBlackRing ? 0x121213 : 0xFAFAFA; sign = hasBlackRing ? 0xF2F2F2 : 0x8A8B8F
        default: break
        }
    }

    /// The case. The same name wasn't the same colour in every year.
    private static func front(_ generation: PodModel.Generation, _ finish: PodModel.Finish) -> Paint {
        let own: [PodModel.Colour: Paint] = switch generation {
        // The black of 2007 was darker than the one from 2008 on.
        case .classic2007: [.black: 0x29292B]
        case .classic2008, .classic2009, .classicAny: [.black: 0x3A3B3E]
        case .mini1, .miniAny: [.gold: 0xD3C08B, .blue: 0xA3C3DB, .green: 0xB5CE9A, .pink: 0xDFB0C2]
        case .mini2: [.blue: 0x6BB0D3, .green: 0xA9D368, .pink: 0xE79ABD]
        case .nano2: [.black: 0x242426, .blue: 0x2E9FD0, .green: 0x8CC24A, .pink: 0xE55C9F, .red: 0xBF1230]
        case .nano3: [.black: 0x303032, .blue: 0x98D1E4, .green: 0x9AD0B4, .pink: 0xDE74A6, .red: 0xBF1230]
        case .nano4: [.black: 0x37383A, .purple: 0x6A4BB8, .blue: 0x158AC2, .green: 0x74B31B, .yellow: 0xEFCB10, .orange: 0xE07E14, .pink: 0xDC3A9B, .red: 0xC4142F]
        case .nano5: [.silver: 0xB9BBBF, .black: 0x1F1F21, .purple: 0x563A9F, .blue: 0x0C74B4, .green: 0x1F8541, .yellow: 0xE2C91F, .orange: 0xE59638, .pink: 0xE0559F, .red: 0xB80F29]
        case .nano6: [.graphite: 0x5F626B, .blue: 0x78ADDF, .green: 0xA9C765, .orange: 0xE8A93F, .pink: 0xE97EB4, .red: 0xC91A33]
        case .nano7: finish.year == 2015 ? [.gold: 0xE7D2C0, .pink: 0xE8467F, .blue: 0x1F7FD0, .spaceGray: 0x85868A, .red: 0xD21A33]
            : [.slate: 0x37383B, .spaceGray: 0x85868A, .pink: 0xF58A8A, .yellow: 0xE6DF3E, .green: 0x6FCFA6, .blue: 0x3DBBE4, .purple: 0xC48FC4, .red: 0xD21A33]
        case .shuffle2: switch finish.year {
            case 2006: [.pink: 0xE665A2, .orange: 0xEE8322, .green: 0x99C93C, .blue: 0x3F9CD6]
            case 2007: [.blue: 0xA6D3E2, .green: 0xACD6B4, .purple: 0xB6A8D4, .red: 0xBF1230]
            default: [.pink: 0xDD4C96, .blue: 0x2489C6, .green: 0x86BD32, .red: 0xBF1230, .gold: 0xD6BE79]
            }
        case .shuffle3: [.black: 0x37383A, .green: 0xA6CC5C, .blue: 0x5FAAD8, .pink: 0xE886B2, .steel: 0xCFD1D4]
        case .shuffle4: switch finish.year {
            case 2010: [.pink: 0xE665A2, .orange: 0xEE9F33, .green: 0xA1C945, .blue: 0x55A5DB]
            case 2015: [.gold: 0xE7D2C0, .pink: 0xE8467F, .blue: 0x1F7FD0, .spaceGray: 0x85868A, .red: 0xD21A33]
            default: [.slate: 0x37383B, .spaceGray: 0x85868A, .pink: 0xF58A8A, .yellow: 0xE6DF3E, .green: 0x6FCFA6, .blue: 0x3DBBE4, .purple: 0xC48FC4, .red: 0xD21A33]
            }
        default: [:]
        }
        return own[finish.colour] ?? ([.white: 0xF7F7F6, .silver: 0xD9DADC, .black: 0x161617, .u2: 0x161617][finish.colour] ?? 0xD9DADC)
    }
}

extension PodModel.Generation {
    /// The colour to draw when the real one isn't known.
    public var plainFinish: PodModel.Finish {
        let all = finishes
        return all.last { $0.colour == .silver } ?? all.first { $0.colour == .white } ?? PodModel.Finish(.silver)
    }
}
