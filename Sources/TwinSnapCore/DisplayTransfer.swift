import CoreGraphics

public enum DisplayTransfer {
    public static func apply(_ target: CGRect, from current: CGRect, in destination: CGRect,
                             readFrame: () -> CGRect?, setFrame: (CGRect) -> Bool,
                             setPosition: (CGPoint) -> Bool) -> CGRect? {
        if target.size == current.size {
            _ = setPosition(target.origin)
        } else {
            _ = setFrame(target)
        }

        // AX can reject the resize after the position has already changed.
        guard let actual = readFrame() else { return nil }
        guard !destination.contains(actual) else { return actual }
        let fittedOrigin = Geometry.clamp(CGRect(origin:target.origin,size:actual.size),to:destination).origin
        guard abs(actual.minX-fittedOrigin.x) > 1 || abs(actual.minY-fittedOrigin.y) > 1 else { return actual }
        _ = setPosition(fittedOrigin)
        return readFrame()
    }
}
