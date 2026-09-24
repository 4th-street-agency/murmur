import SwiftUI

/// The app's visual tokens, in one place.
///
/// Every value here is defined for both appearances rather than hardcoded light, because
/// the reference this is modelled on is a light design and lifting its colours literally
/// would produce an unreadable app at night.
enum Theme {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    /// The window's ground: a warm off-white, not pure grey.
    static let canvas = adaptive(
        light: NSColor(red: 0.961, green: 0.957, blue: 0.945, alpha: 1),
        dark: NSColor(red: 0.109, green: 0.106, blue: 0.102, alpha: 1)
    )

    /// The sheet of content that floats on the canvas.
    static let card = adaptive(
        light: NSColor(white: 1, alpha: 1),
        dark: NSColor(red: 0.153, green: 0.149, blue: 0.145, alpha: 1)
    )

    /// Grouped rows and quiet controls.
    static let inset = adaptive(
        light: NSColor(red: 0.961, green: 0.957, blue: 0.945, alpha: 1),
        dark: NSColor(red: 0.184, green: 0.180, blue: 0.176, alpha: 1)
    )

    static let hairline = adaptive(
        light: NSColor(white: 0, alpha: 0.08),
        dark: NSColor(white: 1, alpha: 0.10)
    )

    /// How far the content sheet sits inside the window.
    ///
    /// Nested rounded corners only look right when the inner radius is the outer radius
    /// minus the gap between them. Any other pairing makes the two curves run at different
    /// rates, and the eye reads the corner as a mistake even when it cannot say why.
    ///
    /// The window's own radius is drawn by the window server and cannot be read back, so
    /// rather than guess at it and hope, the sheet is inset only along the edges it shares
    /// with the window, and squared off there. Its rounded corners are the ones that face
    /// into the layout, where there is nothing to disagree with.
    static let sheetInset: CGFloat = 10
    static let cardRadius: CGFloat = 14
    static let groupRadius: CGFloat = 10
    static let rowRadius: CGFloat = 8

    /// Page titles are serif. It is the one typographic move that makes a utility window
    /// read as a considered product rather than a preferences dialog.
    static func pageTitle() -> Font { .system(size: 32, weight: .regular, design: .serif) }
    static func sectionTitle() -> Font { .system(size: 20, weight: .regular, design: .serif) }
}

/// The black pill that carries the one primary action on a page.
///
/// Sized for the pointer rather than for the text: this is the one control on a page a
/// user reaches for without reading, so it is worth more room than its label needs. The
/// whole capsule is the target, not just the glyphs inside it.
struct PrimaryPill: ButtonStyle {
    /// A disabled button has to look disabled.
    ///
    /// A `ButtonStyle` draws the same thing either way unless it asks. This one did not,
    /// so a button that could not be pressed looked exactly like one that could, and
    /// pressing it did nothing with nothing to explain why.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor).opacity(isEnabled ? 1 : 0.6))
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(
                Capsule().fill(Color.primary.opacity(
                    !isEnabled ? 0.28 : (configuration.isPressed ? 0.78 : 1)))
            )
            .contentShape(Capsule())
    }
}

/// The same pill, outlined rather than filled.
///
/// For the action beside a primary one. Same height, same radius, same padding, so the two
/// sit on a line together without one of them looking like a mistake; only the weight of
/// the ink says which is which.
struct SecondaryPill: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color.primary.opacity(
                !isEnabled ? 0.35 : (configuration.isPressed ? 0.55 : 0.85)))
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.06 : 0))
                    // Its own border rather than `Theme.hairline`, which is drawn to
                    // separate rows inside a panel and is too faint to read as the edge of
                    // a control sitting next to a solid black one.
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.22), lineWidth: 1))
            )
            .contentShape(Capsule())
    }
}

/// Rounds only the corners that face into the layout.
///
/// A corner that meets the window's own rounded edge is left square: two curves of
/// different radii meeting is what makes a corner look wrong, and a square corner tucked
/// inside a rounded one simply disappears.
struct InnerCorners: Shape {
    var radius: CGFloat
    var corners: RectCorner

    struct RectCorner: OptionSet {
        let rawValue: Int
        static let topLeading = RectCorner(rawValue: 1 << 0)
        static let topTrailing = RectCorner(rawValue: 1 << 1)
        static let bottomLeading = RectCorner(rawValue: 1 << 2)
        static let bottomTrailing = RectCorner(rawValue: 1 << 3)
    }

    func path(in rect: CGRect) -> Path {
        Path(
            roundedRect: rect,
            cornerRadii: RectangleCornerRadii(
                topLeading: corners.contains(.topLeading) ? radius : 0,
                bottomLeading: corners.contains(.bottomLeading) ? radius : 0,
                bottomTrailing: corners.contains(.bottomTrailing) ? radius : 0,
                topTrailing: corners.contains(.topTrailing) ? radius : 0
            )
        )
    }
}

/// A page heading: serif title on the left, one action on the right.
struct PaneHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        // Side by side when it fits, stacked when it does not. A serif page title and a
        // pill button cannot share a line in a narrow window, and the pane is meant to be
        // parked beside something else.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                heading
                Spacer(minLength: 16)
                trailing()
            }
            VStack(alignment: .leading, spacing: 12) {
                heading
                trailing()
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.pageTitle())
            if let subtitle {
                Text(subtitle)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Text tabs with an underline indicator, as the reference uses above a list.
struct UnderlineTabs<Tab: Hashable & Identifiable>: View {
    let tabs: [Tab]
    let label: (Tab) -> String
    @Binding var selection: Tab

    var body: some View {
        HStack(spacing: 22) {
            ForEach(tabs) { tab in
                let active = selection == tab
                Button { selection = tab } label: {
                    VStack(spacing: 7) {
                        Text(label(tab))
                            .font(.system(size: 14, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.primary : Color.secondary)
                        // The rule stays in place when inactive, so switching tabs does
                        // not shift the row.
                        Rectangle()
                            .fill(active ? Color.primary : Color.clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            Spacer()
        }
    }
}

/// A settings group: a titled block of rows in one rounded container.
struct SettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            VStack(spacing: 0) { content() }
                .background(Theme.inset)
                // Clipped, not merely backed. A row that fills its width paints its own
                // background over the container's rounded corner unless the container
                // cuts it, which shows as a square corner sitting inside a round one.
                .clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius))
        }
    }
}

/// One settings row: what it is and why on the left, the control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    var showsDivider = true
    @ViewBuilder let control: () -> Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                control().labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            if showsDivider {
                Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 16)
            }
        }
    }
}

/// A list of rows inside one bordered container, the shape the reference uses for
/// dictionary and snippet entries.
struct BorderedList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(Theme.card)
            // Clip before the border, so a selected row's fill cannot escape the corner.
            .clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.groupRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
    }
}
