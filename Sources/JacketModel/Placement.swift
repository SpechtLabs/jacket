import CoreGraphics

public enum Placement {
    /// Whether a window can be used where it is: at least three quarters of its area on one display.
    public static func isReachable(_ window: CGRect, on screens: [CGRect]) -> Bool {
        screens.contains { let seen = $0.intersection(window); return !seen.isNull && seen.width * seen.height >= window.width * window.height * 0.75 }
    }
}
