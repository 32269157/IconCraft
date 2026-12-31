import AppKit
import SwiftUI

/// `--scalekeycheck`: the Layout scale field's Up/Down keys (NumberField.arrowStep): 1 % a press, clamped to its range.
/// Drives a real NumberField in a window with key events posted to this app's own event queue.
extension SelfTest {
    static func runScaleKeyCheck() {
        final class Model: ObservableObject { @Published var value = 1.0 }
        struct Harness: View {
            @ObservedObject var model: Model
            var body: some View {
                // As the inspector lays out its rows: the binding reads the snapshot of the value this body was given
                // (`GroupBinder`/`LayerBinder` do the same), and a changed value rebuilds the row (Keyed + equatable).
                let shown = model.value
                Keyed([shown]) {
                    NumberField(value: Binding(get: { shown }, set: { model.value = $0 }), range: 0.01...20, step: 0.005,
                                symbol: "arrow.down.left.and.arrow.up.right", width: 72, arrowStep: 0.01)
                }
                .equatable()
                .frame(width: 120, height: 40)
            }
        }
        let model = Model()
        let host = NSHostingView(rootView: Harness(model: model))
        let window = NSWindow(contentRect: NSRect(x: 240, y: 240, width: 120, height: 40),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        /// Lets SwiftUI and the app's event queue run (posted NSEvents only arrive through NSApplication, not a bare RunLoop).
        func pump(_ seconds: TimeInterval = 0.3) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                while let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(e)
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
        }
        pump(0.6)

        func textField(in v: NSView) -> NSTextField? {
            if let tf = v as? NSTextField { return tf }
            for s in v.subviews { if let f = textField(in: s) { return f } }
            return nil
        }
        guard let tf = textField(in: host) else { print("FAIL: no text field in the hosting view"); exit(1) }

        // Click into the field as a user does (in-app mouse events; no accessibility grant needed).
        let loc = tf.convert(NSPoint(x: tf.bounds.midX, y: tf.bounds.midY), to: nil)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: t, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0) {
                NSApp.postEvent(e, atStart: false)
            }
            pump(0.15)
        }
        pump(0.3)
        if !(window.firstResponder is NSTextView) { window.makeFirstResponder(tf); pump(0.3) }

        func key(_ code: UInt16, chars: String = "") {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: chars,
                                     charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
            NSApp.postEvent(e, atStart: false)
            pump(0.3)
        }

        /// The text the field shows right now (SwiftUI may replace the NSTextField on a redraw; the editor holds the live text).
        func shown() -> String {
            guard let f = textField(in: host) else { return "?" }
            if let ed = f.currentEditor() as? NSTextView, !ed.string.isEmpty { return ed.string }
            return f.stringValue
        }
        var failed = false
        func check(_ what: String, _ ok: Bool, _ detail: String) {
            print("\(ok ? "ok" : "FAIL") \(what): \(detail)")
            if !ok { failed = true }
        }

        print("focus: firstResponder=\(String(describing: window.firstResponder.map { type(of: $0) })), field=\(shown())")
        check("start", abs(model.value - 1.0) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))
        key(126, chars: String(UnicodeScalar(NSUpArrowFunctionKey)!))
        check("Up once", abs(model.value - 1.01) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))
        check("field shows 101", shown() == "101", "shown \(shown())")
        key(126)
        check("Up twice", abs(model.value - 1.02) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))
        check("field shows 102", shown() == "102", "shown \(shown())")
        key(125)
        check("Down once", abs(model.value - 1.01) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))
        check("field shows 101 again", shown() == "101", "shown \(shown())")
        key(126); key(126); key(126)
        check("Up x3 more", abs(model.value - 1.04) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))
        // Range clamp: at the top, Up does not pass 2000 %.
        model.value = 19.995
        pump(0.3)
        key(126)
        check("Up clamps at 20", abs(model.value - 20.0) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))
        // Down at the bottom stays at 1 %.
        model.value = 0.015
        pump(0.3)
        key(125)
        check("Down clamps at 0.01", abs(model.value - 0.01) < 1e-9, String(format: "%.4f (shown %@)", model.value, shown()))

        print(failed ? "scalekeycheck: FAILED" : "scalekeycheck: PASSED")
        exit(failed ? 1 : 0)
    }
}
