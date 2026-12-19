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
    private var outsideClick: Any?
    private var activation: NSObjectProtocol?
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
        let height = min(area.height, max(minimum.height, !automatic && requestedHeight > 0 ? requestedHeight : size.height))
        anchor = saved ?? CGPoint(x: area.midX - width / 2,
                                  y: area.midY + (automatic ? min(240, area.height * 0.32) : height / 2))
        contentMinSize = CGSize(width: min(area.width, minimum.width), height: min(area.height, minimum.height))
        isMovable = true
        let target = AssistPanelSize.placed(topLeft: anchor, size: CGSize(width: width, height: height), within: area)
        setFrame(target, display: false)
        delegate = self
        observeOutsideInteraction()
    }

    // Nonactivating panels leave the source app active for selection capture.
    // Clicking back into that same app produces no activation notification.
    private func observeOutsideInteraction() {
        outsideClick = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.isVisible, event.windowNumber != self.windowNumber,
                  !AssistiveKeyboard.ownsCocoaPoint(NSEvent.mouseLocation) else { return }
            self.cancelOperation(nil)
        }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  app.bundleIdentifier != AssistiveKeyboard.bundleID else { return }
            MainActor.assumeIsolated {
                guard let self, self.isVisible else { return }
                self.cancelOperation(nil)
            }
        }
    }

    override func orderOut(_ sender: Any?) {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        outsideClick = nil
        activation = nil
        super.orderOut(sender)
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
        if automatic { fitContent(contentHeight) }
    }

    private func saveSize() {
        let size = CGSize(width: frame.width, height: requestedHeight)
        UserDefaults.standard.set(NSStringFromSize(size), forKey: key + "Size")
    }

    private var contentHeight: CGFloat = 80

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
        let minimum = min(max(80, ceil(height) + 2), 230, area.height)
        if contentMinSize.height != minimum { contentMinSize.height = minimum }
        // Manual height caps growth. Never fill unused space in a new or short conversation.
        let target = min(ceil(height) + 2, requestedHeight > 0 ? requestedHeight : 560)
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
            AssistGrip(resize: true).frame(width: 14, height: 14)
        }
    }
}
