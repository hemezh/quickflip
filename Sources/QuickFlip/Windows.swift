import AppKit
import FlipCore

typealias WindowID = CGWindowID

// AX does not expose the stable WindowServer identifier as a public attribute.
private typealias GetID = @convention(c) (AXUIElement, UnsafeMutablePointer<WindowID>) -> AXError
private let getID = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map {
    unsafeBitCast($0, to: GetID.self)
}

func windowID(_ element: AXUIElement) -> WindowID? {
    var id: WindowID = 0
    guard getID?(element, &id) == .success, id != 0 else { return nil }
    return id
}

func readAX(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

func focusedID(_ app: AXUIElement) -> WindowID? {
    guard let value = readAX(app, kAXFocusedWindowAttribute),
          CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return windowID(value as! AXUIElement)
}

extension ClaudeProfile {
    // Called only for Claude Desktop, on the scanner queue. Read argv up
    // to argc, never parse the environment or persist the arguments.
    static func name(pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = Int(ARG_MAX)
        var bytes = [UInt8](repeating:0, count:size)
        guard sysctl(&mib,3,&bytes,&size,nil,0) == 0, size > 4 else { return nil }
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as:Int32.self) })
        var data = bytes[4..<size]
        guard count > 0, let end = data.firstIndex(of:0) else { return nil }
        // The executable path and NUL padding precede argv[0].
        data = data[(end+1)...].drop(while: { $0 == 0 })
        var args: [String] = []
        for _ in 0..<count {
            guard let end = data.firstIndex(of:0) else { return nil }
            args.append(String(decoding:data[..<end],as:UTF8.self))
            data = data[(end+1)...]
        }
        return name(arguments:args)
    }
}

struct Entry {
    let id: WindowID
    let pid: pid_t
    let element: AXUIElement
    let owner: NSRunningApplication
    let label: Label
    let minimized: Bool
}

private func axChanged(_ observer: AXObserver, _ element: AXUIElement,
                       _ notice: CFString, _ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let index = Unmanaged<WindowIndex>.fromOpaque(context).takeUnretainedValue()
    var pid: pid_t = 0
    if AXUIElementGetPid(element, &pid) == .success {
        index.refresh(pid, urgent: true)
    }
}

final class WindowIndex {
    private let scanner = DispatchQueue(label:"quickflip.index",qos:.userInitiated)
    private var observers: [pid_t: AXObserver] = [:]
    private var pending = Set<pid_t>()
    private var dirty = Set<pid_t>()
    private var timer: Timer?
    private var tokens: [NSObjectProtocol] = []
    private var firstLoad = true
    private var initialOrder: [WindowID:Int] = [:]
    private var focusVersion = 0
    private(set) var entries: [WindowID:Entry] = [:]
    private var order = FocusOrder()
    private(set) var icons: [pid_t:NSImage] = [:]
    var changed: (() -> Void)?
    var observedFocus: ((WindowID) -> Void)?

    func start() {
        let ws = NSWorkspace.shared
        let center = ws.notificationCenter
        for event in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                      NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                      NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didWakeNotification] {
            tokens.append(center.addObserver(forName:event,object:nil,queue:.main) { [weak self] note in
                guard let self else { return }
                if let a = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    if event == NSWorkspace.didTerminateApplicationNotification { self.remove(a.processIdentifier) }
                    else if a.activationPolicy == .regular { self.refresh(a.processIdentifier,urgent:true) }
                } else { self.rescan() }
            })
        }
        if let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], 0) as? [[String:Any]] {
            for (position,row) in info.enumerated() {
                if let id = row[kCGWindowNumber as String] as? UInt32 { initialOrder[id] = position }
            }
        }
        rescan()
        timer = Timer.scheduledTimer(withTimeInterval:5,repeats:true) { [weak self] _ in self?.rescan() }
        timer?.tolerance = 1
    }

    private func rescan() {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        for a in apps.sorted(by: { $0.isActive && !$1.isActive }) {
            refresh(a.processIdentifier,urgent:false)
        }
        if firstLoad {
            scanner.async { DispatchQueue.main.async {
                self.firstLoad = false
                self.initialOrder.removeAll()
                self.changed?()
            }}
        }
    }

    private func remove(_ pid: pid_t) {
        if let obs = observers.removeValue(forKey:pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        }
        icons[pid] = nil
        entries = entries.filter { $0.value.pid != pid }
        order.reconcile(Array(entries.keys))
        changed?()
    }

    // All AX IPC runs off the main thread. Coalesce notifications per app.
    func refresh(_ pid: pid_t, urgent: Bool) {
        guard let owner = NSRunningApplication(processIdentifier:pid),
              owner.activationPolicy == .regular, !owner.isTerminated else { return }
        guard pending.insert(pid).inserted else {
            if urgent { dirty.insert(pid) }
            return
        }
        if icons[pid] == nil { icons[pid] = owner.icon }
        let name = owner.localizedName ?? "Window"
        let bundle = owner.bundleIdentifier ?? ""
        let version = focusVersion
        var newObserver: AXObserver?
        if observers[pid] == nil, AXObserverCreate(pid,axChanged,&newObserver) == .success, let obs = newObserver {
            observers[pid] = obs
            CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(obs),.commonModes)
        }
        let obs = newObserver
        let previous = entries.filter { $0.value.pid == pid }
        scanner.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app,0.09)
            if let obs {
                let ptr = Unmanaged.passUnretained(self).toOpaque()
                for key in [kAXFocusedWindowChangedNotification,kAXWindowCreatedNotification,
                            kAXWindowMiniaturizedNotification,kAXWindowDeminiaturizedNotification,
                            kAXUIElementDestroyedNotification,kAXTitleChangedNotification] {
                    AXObserverAddNotification(obs,app,key as CFString,ptr)
                }
            }
            // Every window belonging to this process shares its profile.
            let profile = bundle == ClaudeProfile.bundleID
                ? (previous.values.first?.label.profile ?? ClaudeProfile.name(pid:pid)) : nil
            let focus = focusedID(app)
            let rows = (readAX(app,kAXWindowsAttribute) as? [AXUIElement])?.compactMap { win -> Entry? in
                guard let id = windowID(win) else { return nil }
                AXUIElementSetMessagingTimeout(win,0.09)
                var values: CFArray?
                let keys = [kAXTitleAttribute,kAXSubroleAttribute,kAXMinimizedAttribute,kAXSizeAttribute]
                guard AXUIElementCopyMultipleAttributeValues(win,keys as CFArray,[],&values) == .success,
                      let props = values as? [Any], props.count == keys.count else { return previous[id] }
                let subrole = props[1] as? String ?? ""
                if ["AXFloatingWindow","AXSystemFloatingWindow","AXSystemDialog","AXPopover"].contains(subrole) { return nil }
                let title = props[0] as? String ?? ""
                if title.isEmpty && subrole == "AXUnknown" { return nil }
                if CFGetTypeID(props[3] as CFTypeRef) == AXValueGetTypeID() {
                    var size = CGSize.zero
                    if AXValueGetValue(props[3] as! AXValue,.cgSize,&size), size.width < 50 || size.height < 30 { return nil }
                }
                return Entry(id:id,pid:pid,element:win,owner:owner,
                             label:Label(title:title,app:name,bundle:bundle,claudeProfile:profile),minimized:props[2] as? Bool ?? false)
            }
            DispatchQueue.main.async {
                self.pending.remove(pid)
                guard !owner.isTerminated else { return }
                if let rows {
                    self.entries = self.entries.filter { $0.value.pid != pid }
                    for row in rows { self.entries[row.id] = row }
                    var ids = Array(self.entries.keys)
                    if self.firstLoad {
                        ids.sort { (self.initialOrder[$0] ?? Int.max, $0) < (self.initialOrder[$1] ?? Int.max, $1) }
                    }
                    self.order.reconcile(ids,initial:self.firstLoad)
                    if version == self.focusVersion, owner.isActive, let focus, self.entries[focus] != nil,
                       self.order.observe(focus) {
                        self.observedFocus?(focus)
                    }
                    self.changed?()
                }
                if self.dirty.remove(pid) != nil { self.refresh(pid,urgent:true) }
            }
        }
    }

    func cycle(backwards: Bool) -> Cycle? {
        // The most recent window of the actual active app can be second
        // while a workspace activation notification is still in flight.
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let active = order.recency.ids.first { entries[$0]?.pid == frontPID }
        return order.cycle(backwards:backwards, active:active)
    }

    func promote(_ id: WindowID) {
        focusVersion += 1
        order.request(id)
    }

    func settle(_ id: WindowID) {
        // Discard scans begun before focus settled, even when they belong
        // to the same app as the new window.
        focusVersion += 1
        order.expire(id)
    }
}
