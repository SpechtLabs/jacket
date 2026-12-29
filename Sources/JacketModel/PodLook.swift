import CoreGraphics
import PodDevice

/// What an iPod looks like from the front, in millimetres and colours. The app draws it from this.
///
/// Sizes are the ones Apple published. The places of screen and controls are measured by eye and rounded.
public struct PodLook: Sendable, Equatable {
    /// A colour as 0xRRGGBB.
    public typealias Paint = UInt32

    public enum Shape: Sendable, Equatable {
        /// A flat front with a polished edge around it.
        case plate
    }

    /// A wheel or ring: its middle, and the diameters from the outside in.
    public struct Wheel: Sendable, Equatable {
        public var centre: CGPoint, diameter: Double, button: Double
        public var frame: CGRect { CGRect(x: centre.x - diameter / 2, y: centre.y - diameter / 2, width: diameter, height: diameter) }
    }

    public enum Controls: Sendable, Equatable {
        /// The buttons are under the wheel, their signs printed on it.
        case clickWheel(Wheel)
    }

    public var size: CGSize, corner: Double, shape = Shape.plate
    /// The dark frame around the screen and the part of it that lights up. Nil for an iPod without a screen.
    public var window: CGRect?, screen: CGRect?
    public var controls: Controls
    public var front: Paint, edge: Paint, wheel: Paint, sign: Paint, button: Paint
}

extension PodLook {
    /// The drawing for a generation in one of its colours. Without a colour it's the plain silver or white one.
    public init(_ generation: PodModel.Generation, _ finish: PodModel.Finish? = nil) {
        let finish = finish ?? generation.plainFinish, isBlack = finish.colour == .black
        // The black of 2007 was darker than the one from 2008 on.
        let isEarly = generation.candidates.contains(.classic2007) && generation != .classicAny
        self.init(size: CGSize(width: 61.8, height: 103.5), corner: 5.2,
                  window: CGRect(x: 4.4, y: 4.4, width: 53, height: 40.8), screen: CGRect(x: 5.5, y: 5.7, width: 50.8, height: 38.1),
                  controls: .clickWheel(Wheel(centre: CGPoint(x: 30.9, y: 74), diameter: 38.4, button: 14)),
                  front: isBlack ? isEarly ? 0x29292B : 0x3A3B3E : 0xD9DADC, edge: isBlack ? 0x77787C : 0xF8F8F8,
                  wheel: isBlack ? 0x141415 : 0xF8F8F8, sign: isBlack ? 0xD6D6D8 : 0x85868A, button: isBlack ? isEarly ? 0x2C2C2E : 0x3E3F42 : 0xD9DADC)
    }
}

extension PodModel.Generation {
    /// The colour to draw when the real one isn't known.
    public var plainFinish: PodModel.Finish {
        let all = finishes
        return all.last { $0.colour == .silver } ?? all.first { $0.colour == .white } ?? PodModel.Finish(.silver)
    }
}
