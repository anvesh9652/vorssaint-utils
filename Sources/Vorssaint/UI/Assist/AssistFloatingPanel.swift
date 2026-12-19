// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import SwiftUI

/// Store the top edge separately so streaming content never becomes a size preference.
class AssistFloatingPanel: NSPanel, NSWindowDelegate {
    private var key = ""
    private var anchor = NSPoint.zero
    private var resizing = false
    private var initialHeight: CGFloat = 0
    private var requestedHeight: CGFloat = 0
    private var automatic = false
    private var fitting = false
    override var canBecomeKey: Bool { true }

    func restore(_ key: String, on fallback: NSScreen, size: CGSize, minimum: CGSize, automatic: Bool) {
        self.key = key
        self.automatic = automatic
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: key + ".anchor").map(NSPointFromString)
        let screen = saved.flatMap { point in NSScreen.screens.first { $0.frame.contains(CGPoint(x: point.x + 1, y: point.y - 1)) } } ?? fallback
        let area = screen.visibleFrame
        let stored = defaults.string(forKey: key + "Size").map(NSSizeFromString) ?? .zero
        requestedHeight = stored.height
        let width = min(area.width, max(minimum.width, stored.width > 0 ? stored.width : size.width))
        let height = min(area.height, max(minimum.height, requestedHeight > 0 ? requestedHeight : size.height))
        anchor = saved ?? CGPoint(x: area.midX - width / 2,
                                  y: area.midY + (automatic ? min(240, area.height * 0.32) : height / 2))
        contentMinSize = CGSize(width: min(area.width, minimum.width), height: min(area.height, minimum.height))
        isMovable = true
        let target = AssistPanelSize.placed(topLeft: anchor, size: CGSize(width: width, height: height), within: area)
        setFrame(target, display: false)
        delegate = self
    }

    func windowDidMove(_ notification: Notification) {
        if !fitting && !inLiveResize && !resizing && isVisible { rememberPosition() }
    }

    private func rememberPosition() {
        anchor = CGPoint(x: frame.minX, y: frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: key + ".anchor")
    }

    func windowWillStartLiveResize(_ notification: Notification) { beginResize() }
    func windowDidEndLiveResize(_ notification: Notification) { finishResize() }

    func beginResize() {
        initialHeight = frame.height
        resizing = true
    }

    func finishResize() {
        if !automatic || frame.height != initialHeight { requestedHeight = frame.height }
        resizing = false
        saveSize()
        rememberPosition()
    }

    private func saveSize() {
        let size = CGSize(width: frame.width, height: requestedHeight)
        UserDefaults.standard.set(NSStringFromSize(size), forKey: key + "Size")
    }

    private var contentHeight: CGFloat = 106

    func resumeFitting() {
        requestedHeight = 0
        saveSize()
        fitContent(contentHeight)
    }

    func fitContent(_ height: CGFloat) {
        contentHeight = height
        guard !inLiveResize, !resizing, let area = screen?.visibleFrame else { return }
        fitting = true
        defer { fitting = false }
        let minimum = min(max(106, ceil(height) + 2), 230, area.height)
        if contentMinSize.height != minimum { contentMinSize.height = minimum }
        let target = requestedHeight > 0 ? requestedHeight : min(ceil(height) + 2, 560)
        let size = CGSize(width: frame.width, height: max(minimum, target))
        let rect = AssistPanelSize.placed(topLeft: anchor, size: size, within: area)
        if rect != frame { setFrame(rect, display: true) }
    }
}

/// Explicit hit targets keep dragging independent of SwiftUI text selection and scroll views.
struct AssistGrip: NSViewRepresentable {
    var resize = false

    final class Handle: NSView {
        var resize = false
        private var start = NSPoint.zero
        private var original = NSRect.zero
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: resize ? .crosshair : .openHand)
        }
        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? AssistFloatingPanel else { return }
            guard resize else { panel.performDrag(with: event); return }
            start = NSEvent.mouseLocation
            original = panel.frame
            panel.beginResize()
        }
        override func mouseDragged(with event: NSEvent) {
            guard resize, let panel = window as? AssistFloatingPanel, let screen = panel.screen else { return }
            let point = NSEvent.mouseLocation
            let area = screen.visibleFrame
            let width = max(panel.contentMinSize.width, min(area.maxX - original.minX, original.width + point.x - start.x))
            let height = max(panel.contentMinSize.height, min(original.maxY - area.minY, original.height + start.y - point.y))
            panel.setFrame(NSRect(x: original.minX, y: original.maxY - height, width: width, height: height), display: true)
        }
        override func mouseUp(with event: NSEvent) {
            if resize { (window as? AssistFloatingPanel)?.finishResize() }
        }
    }

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.resize = resize
        view.toolTip = resize ? "Drag to resize" : "Drag to move"
        return view
    }

    func updateNSView(_ view: Handle, context: Context) {}
}

extension View {
    func assistWindowHandles() -> some View {
        overlay(alignment: .top) {
            Capsule().fill(.secondary.opacity(0.42)).frame(width: 34, height: 3)
                .frame(maxWidth: .infinity).frame(height: 14).overlay(AssistGrip()).padding(.horizontal, 26)
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.down.right").font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary).frame(width: 20, height: 20)
                .overlay(AssistGrip(resize: true)).padding(.trailing, 2).padding(.bottom, 2)
        }
    }
}
