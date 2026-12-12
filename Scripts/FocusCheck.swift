import AppKit
import FlipCore

// Opt-in interactive smoke test. This fixture targets only its own two windows.
// It exercises the shipping Focuser without global shortcut ownership.
@main
final class FocusCheck: NSObject, NSApplicationDelegate {
    private let focuser = Focuser()
    private var input = TabSequence()
    private var order = FocusOrder()
    private var windows: [NSWindow] = []
    private var labels: [NSTextField] = []
    private var samples: [Double] = []
    private var target = 0
    private var started = 0.0
    private var running = false
    private var entries:[Entry] = []

    static func main() {
        let app = NSApplication.shared
        let check = FocusCheck()
        app.delegate = check
        app.setActivationPolicy(.regular)
        withExtendedLifetime(check) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        for i in 0..<2 {
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:380,height:104),
                                   styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.title = "QuickFlip check \(i+1)"
            window.isReleasedWhenClosed = false
            let status = NSTextField(labelWithString:"Two-window focus test")
            status.frame = NSRect(x:14,y:56,width:356,height:26)
            labels.append(status)
            let run = NSButton(title:"Run",target:self,action:#selector(start))
            run.frame = NSRect(x:14,y:12,width:90,height:32)
            let quit = NSButton(title:"Quit",target:NSApp,action:#selector(NSApplication.terminate(_:)))
            quit.frame = NSRect(x:118,y:12,width:90,height:32)
            for v in [status,run,quit] as [NSView] { window.contentView?.addSubview(v) }
            window.center()
            window.setFrameOrigin(NSPoint(x:window.frame.minX + (i == 0 ? -202 : 202),y:window.frame.minY))
            window.makeKeyAndOrderFront(nil)
            windows.append(window)
        }
        NSApp.activate()
        NotificationCenter.default.addObserver(self,selector:#selector(changed(_:)),name:NSWindow.didBecomeKeyNotification,object:nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { self.start() }
    }

    private func display(_ text:String) { labels.forEach { $0.stringValue = text } }

    @objc func start() {
        guard !running else { return }
        let pid = getpid()
        let app = AXUIElementCreateApplication(pid)
        if let elements = readAX(app,kAXWindowsAttribute) as? [AXUIElement] {
            entries = windows.compactMap { win in
                let id = UInt32(win.windowNumber)
                guard let ax = elements.first(where:{ windowID($0) == id }) else { return nil }
                return Entry(id:id,pid:pid,element:ax,owner:.current,
                             label:Label(title:win.title,app:"Test",bundle:""),minimized:false)
            }
        }
        guard entries.count == 2 else { display("Own AX windows unavailable"); return }
        order = FocusOrder()
        order.reconcile(entries.map(\.id))
        running = true
        samples = []
        started = 0

        display("Checking focus…")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
            self.windows[0].makeKeyAndOrderFront(nil)
            self.target = 1
            DispatchQueue.main.asyncAfter(deadline:.now()+0.1) {
                self.step()
            }
        }
    }

    private func step() {
        guard running else { return }
        let stepNumber = samples.count
        started = CACurrentMediaTime()
        let from = entries[1-target].id
        guard input.receive(.tab(backwards:false)) == .step(backwards:false),
              let cycle = order.cycle(backwards:false,active:from),
              input.receive(.release) == .commit,
              cycle.selected == entries[target].id else {
            display("Incorrect target after \(stepNumber) switches")
            running = false
            return
        }
        order.request(cycle.selected)
        order.observe(from) // Deliberately late update for the preceding window.
        focuser.focus(entries[target],released:started)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.75) {
            if self.running && self.samples.count == stepNumber {
                let active = NSApp.isActive
                let key = self.windows.firstIndex(where: { $0.isKeyWindow }) ?? -1
                let main = self.windows.firstIndex(where: { $0.isMainWindow }) ?? -1
                self.display("n=\(stepNumber) active=\(active) key=\(key) main=\(main) want=\(self.target)")
                self.running = false
            }
        }
    }

    @objc func changed(_ notification:Notification) {
        guard running, started > 0, let win = notification.object as? NSWindow,win == windows[target] else { return }
        samples.append((CACurrentMediaTime()-started)*1000)
        order.observe(entries[target].id)
        target = 1-target
        if samples.count == 100 {
            running = false
            let s = samples.sorted()
            display(String(format:"100 switches · median %.1f ms · p95 %.1f ms",(s[49]+s[50])/2,s[94]))
        } else {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.030) { self.step() }
        }
    }
}
