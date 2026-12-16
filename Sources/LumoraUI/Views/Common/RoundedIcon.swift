#if os(macOS)
import AppKit

/// Produces a macOS-style rounded-square (squircle-ish) icon from a square logo,
/// so the Dock icon matches the Finder/Desktop app icon exactly.
public enum RoundedIcon {
    public static func make(_ source: NSImage,
                            pixels: CGFloat = 1024,
                            cornerRatio: CGFloat = 0.2237) -> NSImage {
        let size = NSSize(width: pixels, height: pixels)
        let out = NSImage(size: size)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        let rect = NSRect(origin: .zero, size: size)
        let radius = pixels * cornerRatio
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
        source.draw(in: rect, from: NSRect(origin: .zero, size: source.size),
                    operation: .sourceOver, fraction: 1.0)
        out.unlockFocus()
        return out
    }
}
#endif
