import AppKit
import SwiftUI

enum PopoverResizeEdge {
    case bottomRight
    case bottomLeft
    case bottom
}

/// Native AppKit drag handle using global screen coordinates (`NSEvent.mouseLocation`)
/// so resizing an `NSPopover` never jitters as its frame updates.
struct PopoverResizeHandle: NSViewRepresentable {
    let edge: PopoverResizeEdge
    let currentSize: () -> NSSize
    let onResize: (NSSize) -> Void
    let onResetSize: () -> Void

    func makeNSView(context: Context) -> ResizeHandleNSView {
        let view = ResizeHandleNSView()
        view.edge = edge
        view.currentSizeProvider = currentSize
        view.onResize = onResize
        view.onResetSize = onResetSize
        return view
    }

    func updateNSView(_ nsView: ResizeHandleNSView, context: Context) {
        nsView.edge = edge
        nsView.currentSizeProvider = currentSize
        nsView.onResize = onResize
        nsView.onResetSize = onResetSize
    }
}

final class ResizeHandleNSView: NSView {
    var edge: PopoverResizeEdge = .bottomRight
    var currentSizeProvider: (() -> NSSize)?
    var onResize: ((NSSize) -> Void)?
    var onResetSize: (() -> Void)?

    private var dragStartMouse: NSPoint?
    private var dragStartSize: NSSize?

    override func resetCursorRects() {
        discardCursorRects()
        let cursor: NSCursor
        switch edge {
        case .bottom:
            cursor = .resizeUpDown
        case .bottomRight, .bottomLeft:
            cursor = .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onResetSize?()
            return
        }
        dragStartMouse = NSEvent.mouseLocation
        dragStartSize = currentSizeProvider?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouse, let startSize = dragStartSize else { return }
        let currentMouse = NSEvent.mouseLocation

        // macOS screen Y grows upward, so dragging downward increases height
        let deltaY = startMouse.y - currentMouse.y
        let deltaX = currentMouse.x - startMouse.x

        var newWidth = startSize.width
        let newHeight = startSize.height + deltaY

        switch edge {
        case .bottomRight:
            newWidth = startSize.width + deltaX
        case .bottomLeft:
            newWidth = startSize.width - deltaX
        case .bottom:
            break
        }

        onResize?(NSSize(width: newWidth, height: newHeight))
    }

    override func mouseUp(with event: NSEvent) {
        dragStartMouse = nil
        dragStartSize = nil
    }
}

struct ResizeGripIndicator: View {
    var body: some View {
        Canvas { context, size in
            let color = Color.secondary.opacity(0.55)
            let offsets: [CGFloat] = [3, 7, 11]
            for offset in offsets {
                var path = Path()
                path.move(to: CGPoint(x: size.width - offset, y: size.height - 1))
                path.addLine(to: CGPoint(x: size.width - 1, y: size.height - offset))
                context.stroke(path, with: .color(color), lineWidth: 1.1)
            }
        }
        .frame(width: 14, height: 14)
        .allowsHitTesting(false)
    }
}
