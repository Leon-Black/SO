#if os(macOS)
import AppKit

final class EscapeClosableWindow: NSWindow {
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53, modifiers.isEmpty {
            doCommand(by: #selector(cancelOperation(_:)))
            return
        }
        super.keyDown(with: event)
    }
}
#endif
