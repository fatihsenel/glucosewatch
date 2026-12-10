import CoreGraphics

/// Sizing of the big number on the hero page's dial. Kept here, outside the
/// view, so the logic tests can check it.
enum DialNumber {
    /// The number's font size: as designed, but small enough that the digits
    /// fit between the insets. Worked out here because minimumScaleFactor
    /// doesn't shrink text that has a numericText content transition.
    static func size(designed: CGFloat, text: String, width: CGFloat) -> CGFloat {
        // Rounded heavy digits are about 0.62 em wide; "." and "," about 0.3.
        let ems = text.reduce(0.0) { $0 + (".,".contains($1) ? 0.3 : 0.62) }
        guard ems > 0, width > 0 else { return designed }
        return max(12, min(designed, (width / ems).rounded(.down)))
    }

    /// The width the number may fill. Only the ring styles are measured: there
    /// the dial is a fixed square. The plain styles (Number, Glance) have no
    /// dial, so the measured width is the number's own width, and sizing the
    /// number from it looped forever (build 18 froze at 100% CPU and watchOS
    /// killed it). They keep their designed size.
    static func room(plain: Bool, dialSide: CGFloat, outer: CGFloat, inset: CGFloat) -> CGFloat {
        plain ? .infinity : dialSide - 2 * outer - 2 * inset
    }
}
