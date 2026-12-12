import AppKit
import FlipCore

if CommandLine.arguments.contains("--restore-on-crash") {
    NativeKeys.waitForParent()
    exit(0)
}

final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let shortcut = Shortcut()
    private lazy var switcher = Switcher(shortcut)
    private var item: NSStatusItem!
    private var started = false
    private var state = "Starting"
    private var paused = false
    private var signals: [DispatchSourceSignal] = []
    private var monitor: Timer?
    private var lastReport = ""
    private var stopped = false
    private let reportURL = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("org.quickflip.switcher-status.json")

    func applicationDidFinishLaunching(_ notification:Notification) {
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName:"rectangle.2.swap",accessibilityDescription:"QuickFlip")
            ?? NSImage(systemSymbolName:"square.on.square",accessibilityDescription:"QuickFlip")
        item.button?.toolTip = "QuickFlip"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        for signum in [SIGTERM,SIGINT,SIGHUP] {
            signal(signum,SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal:signum,queue:.main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
        signal(SIGPIPE,SIG_IGN)
        switcher.index.changed = { [weak self] in self?.report() }
        switcher.focuser.changed = { [weak self] in self?.report() }
        update()
        if !AXIsProcessTrusted() { requestAccess() }
        monitor = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in self?.update() }
        monitor?.tolerance = 0.15
    }

    func update() {
        guard !stopped else { return }
        defer { report() }
        guard AXIsProcessTrusted() else {
            if shortcut.active { shortcut.stop() }
            state = "Needs Device Control"
            return
        }
        if !started { started = true; switcher.index.start() }
        if paused { state = "Paused"; return }
        if shortcut.active { state = "⌘Tab active"; return }
        let conflicts = ["com.lwouis.alt-tab-macos","com.contextsformac.Contexts"]
        if let app = conflicts.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier:$0).first }).first {
            state = "Waiting for \(app.localizedName ?? "other switcher") to quit"
            return
        }
        guard !switcher.index.entries.isEmpty else { state = "Finding windows"; return }
        state = shortcut.start() ?? "⌘Tab active"
    }

    func report() {
        let index = switcher.index
        let focus = switcher.focuser
        let status = "\(state) · \(index.entries.count) windows"

        // Aggregate diagnostics only. No names, titles, input or profile data.
        let fields:[String:Any] = [
            "pid":ProcessInfo.processInfo.processIdentifier, "status":state,
            "windows":index.entries.count, "profiles":index.entries.values.filter { $0.label.profile != nil }.count,
            "claudeProfiles":Set(index.entries.values.compactMap {
                $0.owner.bundleIdentifier == ClaudeProfile.bundleID ? $0.label.profile : nil
            }).count,
            "source":shortcut.mode, "steps":shortcut.steps, "releases":shortcut.releases,
            "superseded":focus.superseded, "timeouts":focus.timeouts,
            "requested":focus.attempts, "confirmed":focus.completed, "lastObservedMs":(focus.lastMS*10).rounded()/10
        ]
        guard let data = try? JSONSerialization.data(withJSONObject:fields,options:.sortedKeys),
              let key = String(data:data,encoding:.utf8), key != lastReport else { return }
        item.button?.toolTip = "QuickFlip · " + status
        lastReport = key
        let url = reportURL
        writer.async { try? data.write(to:url,options:.atomic) }
    }
    private let writer = DispatchQueue(label:"quickflip.status",qos:.utility)

    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        func add(_ text:String,_ action:Selector? = nil) {
            let row = NSMenuItem(title:text,action:action,keyEquivalent:"")
            row.target = self
            menu.addItem(row)
        }
        add("QuickFlip  ·  " + state)
        add("\(switcher.index.entries.count) windows")
        let f = switcher.focuser
        if f.completed > 0 { add(String(format:"Last focus observed in %.1f ms",f.lastMS)) }
        menu.addItem(.separator())
        if !AXIsProcessTrusted() { add("Open Device Control…",#selector(requestAccess)) }
        else { add(paused ? "Resume QuickFlip" : "Pause QuickFlip",#selector(toggle)) }
        add("Quit QuickFlip",#selector(quit))
    }

    @objc func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc func toggle() {
        paused.toggle()
        if paused { shortcut.stop() }
        update()
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification:Notification) {
        stopped = true
        shortcut.stop()
        writer.sync { try? FileManager.default.removeItem(at:reportURL) }
    }
}

let app = NSApplication.shared
let delegate = Application()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
