import AppKit
import MarkdownKit
import MurmurCore
import MurmurUI
import SwiftUI

/// The block menu, as a floating panel rather than a system menu.
///
/// An `NSMenu` was the cheap way to get this working, and it behaved like a right-click
/// menu: no visible query, no way to see what you had typed, and the wrong shape for
/// something that appears mid-sentence. This is the shape people expect from a slash
/// command, and it keeps the text view's focus so typing keeps filtering.
@MainActor
final class SlashMenu {
    private let panel: NSPanel
    private let model = SlashMenuModel()

    /// What the caret was sitting on when the menu opened, so a pick can replace it.
    private(set) var slashRange = NSRange(location: 0, length: 0)
    /// Tracked here rather than read from the panel.
    ///
    /// `panel.isVisible` stopped matching reality as soon as AppKit hid the panel on its
    /// own, and the editor then believed the menu was still up: every later slash took
    /// the "already showing" path, computed a query against a stale range, and hid it
    /// again. The menu opened exactly once per launch.
    private(set) var isShowing = false
    var blocks: [MarkdownBlock] { model.blocks }
    var selected: MarkdownBlock? { model.selected }

    init(pick: @escaping (MarkdownBlock) -> Void) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        // Left up when the app deactivates, and taken down deliberately instead. AppKit
        // hiding it without telling anyone is what got the state out of step.
        panel.hidesOnDeactivate = false

        model.pick = pick
        panel.contentView = NSHostingView(rootView: SlashMenuView(model: model))
    }

    /// Opens under the caret. `anchor` is in screen coordinates.
    func show(at anchor: NSPoint, replacing slash: NSRange) {
        slashRange = slash
        model.query = ""
        model.selection = 0

        let height = model.panelHeight
        // Flipped above the caret when there is no room below, so the menu is never
        // half off the bottom of the screen.
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main
        let bottom = (screen?.visibleFrame.minY ?? 0)
        let fitsBelow = anchor.y - height - 8 > bottom
        let origin = NSPoint(
            x: anchor.x,
            y: fitsBelow ? anchor.y - height - 6 : anchor.y + 22)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: 300, height: height)),
                       display: false)
        panel.orderFrontRegardless()
        isShowing = true
        Log.event("slash.shown", [
            "frame": "\(Int(panel.frame.minX)),\(Int(panel.frame.minY)) \(Int(panel.frame.width))x\(Int(panel.frame.height))",
            "visible": "\(panel.isVisible)",
        ])
    }

    func hide() {
        panel.orderOut(nil)
        isShowing = false
    }

    /// The characters typed after the slash. Setting it re-filters and resizes.
    func update(query: String) {
        model.query = query
        model.selection = min(model.selection, max(model.blocks.count - 1, 0))
        var frame = panel.frame
        let height = model.panelHeight
        // Grown from the same edge it was anchored on, so the list does not crawl away
        // from the caret as it shortens.
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }

    func moveSelection(by delta: Int) {
        guard !model.blocks.isEmpty else { return }
        let count = model.blocks.count
        model.selection = (model.selection + delta + count) % count
    }

    func commitSelection() {
        guard let block = model.selected else { return }
        model.pick(block)
    }
}

@MainActor
private final class SlashMenuModel: ObservableObject {
    @Published var query = ""
    @Published var selection = 0
    var pick: (MarkdownBlock) -> Void = { _ in }

    var blocks: [MarkdownBlock] { MarkdownBlock.matching(query) }
    var selected: MarkdownBlock? {
        blocks.indices.contains(selection) ? blocks[selection] : nil
    }

    /// Sized to its contents, up to a limit, so a short list is not a tall empty box.
    var panelHeight: CGFloat {
        let rows = CGFloat(min(max(blocks.count, 1), 7))
        return rows * 34 + 62
    }
}

private struct SlashMenuView: View {
    @ObservedObject var model: SlashMenuModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.blocks.isEmpty ? "No matches" : "Basic blocks")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(model.blocks.enumerated()), id: \.element.id) { index, block in
                            SlashRow(block: block, isSelected: index == model.selection)
                                .id(block.id)
                                .contentShape(Rectangle())
                                .onTapGesture { model.pick(block) }
                        }
                    }
                }
                // Follows the keyboard, or arrowing past the seventh row would select
                // something the user cannot see.
                .onChange(of: model.selection) { _, new in
                    guard model.blocks.indices.contains(new) else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(model.blocks[new].id, anchor: .center)
                    }
                }
            }

            Divider()
            HStack(spacing: 6) {
                Text("Close menu").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Text("esc")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 300)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 1))
        )
    }
}

private struct SlashRow: View {
    let block: MarkdownBlock
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: block.symbol)
                .font(.system(size: 13))
                .frame(width: 20)
                .foregroundStyle(.secondary)
            Text(block.name).font(.system(size: 13))
            Spacer(minLength: 8)
            if !block.hint.isEmpty {
                Text(block.hint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(isSelected ? Color.primary.opacity(0.08) : .clear)
    }
}
