import AppKit

/// Presentation geometry is not the model hit-test geometry. Consume pointer input
/// rather than accidentally activate a different control. A new gesture can dismiss
/// the transition; the initiating event is never replayed against another location.
final class MotionTransitionShieldView: NSView {
    var onInterrupt: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map {
            NSPasteboard.PasteboardType($0)
        })
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onInterrupt?() }
    override func mouseDragged(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) { onInterrupt?() }
    override func rightMouseDragged(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) { onInterrupt?() }
    override func otherMouseDragged(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) { onInterrupt?() }
    override func magnify(with event: NSEvent) { onInterrupt?() }
    override func swipe(with event: NSEvent) { onInterrupt?() }
    // A drag entering an in-flight transition reveals the real target; this overlay never
    // claims acceptance of any file URLs, promises, or mutating operations.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onInterrupt?()
        return []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
}
