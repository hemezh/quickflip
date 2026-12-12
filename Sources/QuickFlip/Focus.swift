import AppKit
import Carbon
import FlipCore

// Ask WindowServer to bring just this window forward. Fall back to AppKit
// when this internal API is missing, or the process cannot be resolved.
private typealias GetProcess = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
private typealias Front = @convention(c) (UnsafePointer<ProcessSerialNumber>, UInt32, UInt32) -> OSStatus
private let getProcess = dlsym(NativeKeys.handle,"GetProcessForPID").map { unsafeBitCast($0,to:GetProcess.self) }
private let frontWindow = dlsym(NativeKeys.handle,"_SLPSSetFrontProcessWithOptions").map { unsafeBitCast($0,to:Front.self) }

private func front(_ entry: Entry) {
    var psn = ProcessSerialNumber()
    if getProcess?(entry.pid,&psn) == noErr, frontWindow?(&psn,entry.id,0x200) == noErr { return }
    _ = entry.owner.activate(options:[])
}

final class Focuser {
    private let worker = DispatchQueue(label:"quickflip.focus",qos:.userInteractive)
    private let lock = NSLock()
    private var ticket = 0
    private var pending: (WindowID,Double)?
    private(set) var completed = 0
    private(set) var attempts = 0
    private(set) var lastMS = 0.0
    var changed: (() -> Void)?
    var settled: ((WindowID) -> Void)?
    private(set) var superseded = 0
    private(set) var timeouts = 0
    var refresh: ((pid_t) -> Void)?

    func observe(_ id: WindowID) {
        guard let (waiting,start) = pending, id == waiting else { return }
        pending = nil
        settled?(id)
        lastMS = (CACurrentMediaTime()-start)*1000
        completed += 1
        changed?()
    }

    func focus(_ entry: Entry, released: Double) {
        let generation = lock.withLock { ticket += 1; return ticket }
        if pending != nil { superseded += 1 }
        attempts += 1
        pending = (entry.id,released)
        if entry.owner.isHidden { entry.owner.unhide() }
        if !entry.minimized { front(entry) }
        // AX calls to our own process invoke AppKit directly on the calling
        // thread. External windows are handled remotely by their owning app.
        let queue = entry.pid == getpid() ? DispatchQueue.main : worker
        let current = { self.lock.withLock { self.ticket == generation } }
        let check: (Bool) -> Void = { retry in
            guard current() else { return }
            let win = entry.element
            if entry.minimized && !retry {
                AXUIElementSetAttributeValue(win,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
                guard current() else { return }
                DispatchQueue.main.async { if current() { front(entry) } }
            }
            let app = AXUIElementCreateApplication(entry.pid)
            AXUIElementSetMessagingTimeout(app,0.08)
            if current() { AXUIElementPerformAction(win,kAXRaiseAction as CFString) }
            guard current() else { return }
            var actual = focusedID(app)
            if actual != entry.id && current() {
                AXUIElementSetAttributeValue(win,kAXMainAttribute as CFString,kCFBooleanTrue)
                if current() { AXUIElementPerformAction(win,kAXRaiseAction as CFString) }
                actual = focusedID(app)
            }
            let matched = actual == entry.id
            DispatchQueue.main.async {
                guard current() else { return }
                if matched && entry.owner.isActive { self.observe(entry.id) }
                self.refresh?(entry.pid)
            }
        }
        queue.async { check(false) }
        // Activation and AX focus settle independently. Recheck a late
        // transition without ever waiting on either one in the key handler.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.024) {
            guard current(), self.pending?.1 == released, !entry.owner.isTerminated else { return }
            if !entry.owner.isActive && !entry.minimized {
                _ = entry.owner.activate(options:[])
            }
            queue.async { check(true) }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12) {
            if current(), self.pending?.1 == released { self.refresh?(entry.pid) }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.75) {
            if self.pending?.1 == released {
                self.pending = nil
                self.timeouts += 1
                self.settled?(entry.id)
                self.refresh?(entry.pid)
                self.changed?()
            }
        }
    }
}

final class Switcher {
    let index = WindowIndex()
    let focuser = Focuser()
    private let panel = Panel()
    private var cycle: Cycle?
    private var snapshot: [Entry] = []
    private var delayed: DispatchWorkItem?
    private var visible = false

    init(_ keyboard:Shortcut) {
        panel.choose = { [weak self] id in self?.finish(false, clicked:id) }
        keyboard.begin = { [weak self] in self?.press($0) }
        keyboard.end = { [weak self] in self?.finish($0) }
        index.observedFocus = { [weak self] in self?.focuser.observe($0) }
        focuser.settled = { [weak self] in self?.index.settle($0) }
        focuser.refresh = { [weak self] in self?.index.refresh($0,urgent:true) }
    }

    func press(_ backwards:Bool) {
        if cycle != nil {
            cycle?.advance(backwards:backwards)
            show()
            return
        }
        guard let next = index.cycle(backwards:backwards) else { return }
        cycle = next
        // Only delay painting. No window discovery, IPC or waiting for UI
        // on the way from key release to foreground activation.
        let paint = DispatchWorkItem { [weak self] in self?.show() }
        delayed = paint
        DispatchQueue.main.asyncAfter(deadline:.now()+0.055,execute:paint)
    }

    private func show() {
        guard let cycle, Shortcut.commandHeld else { return }
        if snapshot.isEmpty { snapshot = cycle.ids.compactMap { index.entries[$0] } }
        guard let i = snapshot.firstIndex(where: { $0.id == cycle.selected }) else { return }
        visible = true
        panel.show(snapshot,selection:i,icons:index.icons)
    }

    func finish(_ cancel:Bool, clicked:WindowID? = nil) {
        guard cycle != nil else { return }
        let now = CACurrentMediaTime()
        delayed?.cancel()
        delayed = nil
        let selection = Cycle.consume(&cycle, clicked:clicked)
        if !cancel, let id = selection, let target = index.entries[id] {
            index.promote(id)
            focuser.focus(target,released:now)
        }
        snapshot.removeAll(keepingCapacity:true)
        if visible { panel.hide(); visible = false }
    }
}
