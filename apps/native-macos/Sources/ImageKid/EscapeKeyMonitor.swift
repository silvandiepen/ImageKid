import SwiftUI

struct EscapeKeyMonitor: NSViewRepresentable {
    let onEscape: () -> Void
    let onDelete: () -> Bool
    let onCommit: () -> Bool
    /// Handle an arrow key as a step (-1, 0 or 1 per axis, y down) and whether
    /// Shift is held; return true if consumed.
    var onArrow: ((_ dx: Int, _ dy: Int, _ shift: Bool) -> Bool)? = nil
    /// Handle a plain character key (no command modifier); return true if consumed.
    var onKey: ((String) -> Bool)? = nil

    func makeNSView(context: Context) -> EscapeKeyMonitorView {
        let view = EscapeKeyMonitorView()
        view.onEscape = onEscape
        view.onDelete = onDelete
        view.onCommit = onCommit
        view.onKey = onKey
        view.onArrow = onArrow
        return view
    }

    func updateNSView(_ nsView: EscapeKeyMonitorView, context: Context) {
        nsView.onEscape = onEscape
        nsView.onDelete = onDelete
        nsView.onCommit = onCommit
        nsView.onKey = onKey
        nsView.onArrow = onArrow
    }
}

final class EscapeKeyMonitorView: NSView {
    var onEscape: (() -> Void)?
    var onDelete: (() -> Bool)?
    var onCommit: (() -> Bool)?
    var onKey: ((String) -> Bool)?
    var onArrow: ((Int, Int, Bool) -> Bool)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.onEscape?()
                return nil
            }

            if event.keyCode == 51 || event.keyCode == 117 {
                guard !self.isEditingText else { return event }
                return self.onDelete?() == true ? nil : event
            }

            if event.keyCode == 36 || event.keyCode == 76 {
                guard !self.isEditingText else { return event }
                return self.onCommit?() == true ? nil : event
            }

            // Arrow keys, plain or with Shift — unless a text field or a list has them.
            if let step = Self.arrowStep(for: event.keyCode), let onArrow = self.onArrow,
               !self.isEditingText, !self.isNavigatingList,
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
               onArrow(step.dx, step.dy, event.modifierFlags.contains(.shift)) {
                return nil
            }

            // Plain character keys (e.g. brush shortcuts x, [, ]), no ⌘.
            if let onKey = self.onKey, !self.isEditingText,
               !event.modifierFlags.contains(.command),
               let chars = event.charactersIgnoringModifiers, !chars.isEmpty,
               onKey(chars) {
                return nil
            }

            return event
        }
    }

    private static func arrowStep(for keyCode: UInt16) -> (dx: Int, dy: Int)? {
        switch keyCode {
        case 123: (-1, 0)
        case 124: (1, 0)
        case 125: (0, 1)
        case 126: (0, -1)
        default: nil
        }
    }

    /// A list or table (the Files and Layers panels) uses the arrows to move its selection.
    private var isNavigatingList: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder is NSTableView || responder is NSOutlineView || responder is NSCollectionView
    }

    private var isEditingText: Bool {
        guard let responder = window?.firstResponder else { return false }
        if responder is NSTextView { return true }
        if responder is NSTextField { return true }
        return false
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
