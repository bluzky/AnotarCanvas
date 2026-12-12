//
//  CanvasScrollBlocker.swift
//  AnotarCanvas
//
//  The canvas captures scroll and pinch gestures window-wide (see
//  ScrollCaptureNSView). Views floating over the canvas that scroll on their
//  own, like an inspector panel, mark themselves with `.blocksCanvasScroll()`
//  so gestures over them are left to them and don't pan or zoom the canvas.
//

import SwiftUI
import AppKit

/// Invisible marker view; its frame is the area where the canvas ignores gestures.
final class CanvasScrollBlockerNSView: NSView {
    private static let all = NSHashTable<CanvasScrollBlockerNSView>.weakObjects()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            Self.all.add(self)
        } else {
            Self.all.remove(self)
        }
    }

    // Never intercept clicks; this view only marks an area.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether the event happened over a blocker in the event's window.
    static func blocks(_ event: NSEvent) -> Bool {
        guard let eventWindow = event.window else { return false }
        for view in all.allObjects where view.window === eventWindow && !view.isHiddenOrHasHiddenAncestor {
            let point = view.convert(event.locationInWindow, from: nil)
            if view.bounds.contains(point) { return true }
        }
        return false
    }
}

private struct CanvasScrollBlocker: NSViewRepresentable {
    func makeNSView(context: Context) -> CanvasScrollBlockerNSView { CanvasScrollBlockerNSView() }
    func updateNSView(_ nsView: CanvasScrollBlockerNSView, context: Context) {}
}

public extension View {
    /// Stop the canvas from panning or zooming while the pointer is over this view.
    func blocksCanvasScroll() -> some View {
        background(CanvasScrollBlocker())
    }
}
