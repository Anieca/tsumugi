import AppKit
import SwiftUI
import TsumugiCore

public enum AssistContent: Equatable {
    case hidden
    case ghost(Ghost, markedText: String)
    case candidates([String], selected: Int)
    case correction(from: String, to: String, keysToApply: [String])
    case notice(String)

    public init(view: SessionView) {
        if !view.candidates.isEmpty {
            self = .candidates(view.candidates, selected: view.candidateIndex)
        } else if let g = view.ghost {
            self = .ghost(g, markedText: view.markedText)
        } else {
            self = .hidden
        }
    }

    var isCandidateList: Bool {
        if case .candidates = self { return true }
        return false
    }
}

final class AssistModel: ObservableObject {
    @Published var content = AssistContent.hidden
}

private struct Keycap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

struct GhostPill: View {
    let ghost: Ghost
    let markedText: String

    var body: some View {
        let alreadyTyped = ghost.text.commonPrefix(with: markedText)
        let addedByTab = String(ghost.text.dropFirst(alreadyTyped.count))
        HStack(spacing: 7) {
            Image(systemName: "sparkles")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.accentColor)
            (Text(alreadyTyped).foregroundColor(.secondary) + Text(addedByTab).foregroundColor(.primary))
                .font(.system(size: 14))
                .lineLimit(1)
            Keycap(label: "tab")
        }
        .padding(.leading, 9)
        .padding(.trailing, 7)
        .frame(height: 28)
        .fixedSize()
    }
}

struct CorrectionPill: View {
    let from: String
    let to: String
    let keysToApply: [String]

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "pencil.line")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.orange)
            Text(from)
                .font(.system(size: 14))
                .strikethrough(true, color: .secondary)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(to)
                .font(.system(size: 14))
                .lineLimit(1)
            ForEach(keysToApply, id: \.self) { Keycap(label: $0) }
        }
        .padding(.leading, 9)
        .padding(.trailing, 7)
        .frame(height: 28)
        .fixedSize()
    }
}

struct CandidateList: View {
    let items: [String]
    let selected: Int
    static let pageSize = 9

    var body: some View {
        let page = selected / Self.pageSize
        let start = page * Self.pageSize
        let visible = Array(items[start..<min(items.count, start + Self.pageSize)])
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(visible.enumerated()), id: \.offset) { i, text in
                let isSelected = start + i == selected
                HStack(spacing: 8) {
                    Text("\(i + 1)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color.secondary.opacity(0.8))
                        .frame(width: 12)
                    Text(text)
                        .font(.system(size: 15))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: 16)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isSelected ? Color.accentColor : Color.clear))
            }
            if items.count > Self.pageSize {
                HStack {
                    Spacer()
                    Text("\(selected + 1) / \(items.count)")
                        .font(.system(size: 10, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.top, 3)
                .padding(.bottom, 1)
            }
        }
        .padding(5)
        .frame(minWidth: 140)
        .fixedSize()
    }
}

struct NoticePill: View {
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.orange)
            Text(text)
                .font(.system(size: 13))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .fixedSize()
    }
}

struct AssistRoot: View {
    @ObservedObject var model: AssistModel

    var body: some View {
        switch model.content {
        case .hidden:
            EmptyView()
        case .ghost(let g, let markedText):
            GhostPill(ghost: g, markedText: markedText)
        case .candidates(let items, let selected):
            CandidateList(items: items, selected: selected)
        case .correction(let from, let to, let keysToApply):
            CorrectionPill(from: from, to: to, keysToApply: keysToApply)
        case .notice(let text):
            NoticePill(text: text)
        }
    }
}

public final class AssistPanel {
    private let panel: NSPanel
    private let model = AssistModel()
    private let hosting: NSHostingView<AssistRoot>
    private let effect = NSVisualEffectView()

    public init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hosting = NSHostingView(rootView: AssistRoot(model: model))
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.addSubview(hosting)
        panel.contentView = effect
    }

    public func show(_ content: AssistContent, at caret: NSRect?) {
        guard content != .hidden else {
            hide()
            return
        }
        model.content = content
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        if content.isCandidateList {
            effect.layer?.cornerRadius = 10
        } else {
            effect.layer?.cornerRadius = size.height / 2
        }
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        var origin = panel.frame.origin
        if let caret {
            let screen = NSScreen.screens.first { $0.frame.contains(caret.origin) } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var x = caret.minX - 6
            var y = caret.minY - size.height - 5
            if y < visible.minY { y = caret.maxY + 5 }
            x = max(visible.minX + 4, min(x, visible.maxX - size.width - 4))
            origin = NSPoint(x: x, y: y)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if !panel.isVisible { panel.orderFront(nil) }
    }

    public func hide() {
        if panel.isVisible { panel.orderOut(nil) }
        model.content = .hidden
    }

    public var visibleFrame: NSRect? { panel.isVisible ? panel.frame : nil }

    @MainActor
    private static func framed(_ content: AssistContent, dark: Bool) -> some View {
        let m = AssistModel()
        m.content = content
        let shape = RoundedRectangle(cornerRadius: content.isCandidateList ? 10 : 14, style: .continuous)
        return AssistRoot(model: m)
            .background(dark ? Color(white: 0.17) : Color(white: 0.97))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
    }

    @MainActor
    public func renderVisibleContent(dark: Bool) -> NSImage? {
        guard panel.isVisible else { return nil }
        let v = Self.framed(model.content, dark: dark)
            .environment(\.colorScheme, dark ? .dark : .light)
        let r = ImageRenderer(content: v)
        r.scale = 2
        return r.nsImage
    }

    @MainActor
    public static func writeSnapshotPNG(_ content: AssistContent, dark: Bool, to url: URL) {
        let page = dark ? Color(white: 0.08) : Color.white
        let v = framed(content, dark: dark)
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            .padding(18)
            .background(page)
            .environment(\.colorScheme, dark ? .dark : .light)
        let r = ImageRenderer(content: v)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}
