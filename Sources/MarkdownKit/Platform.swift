#if canImport(AppKit)
import AppKit
public typealias PlatformFont = NSFont
public typealias PlatformColor = NSColor
#else
import UIKit
public typealias PlatformFont = UIFont
public typealias PlatformColor = UIColor
#endif

/// The three label colours, under one name on both platforms.
///
/// AppKit and UIKit agree on what these mean and disagree on what they are called, which
/// is the only thing standing between one Markdown renderer and two.
public enum PlatformInk {
    public static var label: PlatformColor {
        #if canImport(AppKit)
        .labelColor
        #else
        .label
        #endif
    }

    public static var secondary: PlatformColor {
        #if canImport(AppKit)
        .secondaryLabelColor
        #else
        .secondaryLabel
        #endif
    }

    public static var tertiary: PlatformColor {
        #if canImport(AppKit)
        .tertiaryLabelColor
        #else
        .tertiaryLabel
        #endif
    }

    public static var code: PlatformColor { .systemPink }

    /// What the system paints a link, so a note agrees with every other app about which
    /// words can be clicked.
    public static var link: PlatformColor {
        #if canImport(AppKit)
        .linkColor
        #else
        .link
        #endif
    }
}
