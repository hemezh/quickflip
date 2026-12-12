import CoreGraphics
import Foundation
import Carbon
import FlipCore

/// This run loop handles only shortcut transitions. No window queries,
/// AppKit work or event objects cross to the main queue.
final class TabListener {
    private var stream = TabSequence()
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private var tabDown = false
    private var escapeDown = false
    private var watchdog: Timer?
    private let delivery: (TabSequence.Action) -> Void

    init(delivery: @escaping (TabSequence.Action) -> Void) {
        self.delivery = delivery
    }

    func start() -> Bool {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, ptr in
                guard let ptr else { return Unmanaged.passUnretained(event) }
                let listener = Unmanaged<TabListener>.fromOpaque(ptr).takeUnretainedValue()
                return listener.handle(type,event) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        port = tap
        let ready = DispatchSemaphore(value:0)
        let thread = Thread { [self] in
            let runLoop = CFRunLoopGetCurrent()!
            let source = CFMachPortCreateRunLoopSource(nil,tap,0)!
            loop = runLoop
            CFRunLoopAddSource(runLoop,source,.defaultMode)
            CGEvent.tapEnable(tap:tap,enable:true)
            ready.signal()
            CFRunLoopRun()
            CFMachPortInvalidate(tap)
        }
        thread.name = "QuickFlip shortcuts"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return CGEvent.tapIsEnabled(tap:tap)
    }

    func stop() {
        guard let loop else { return }
        CFRunLoopPerformBlock(loop,CFRunLoopMode.defaultMode.rawValue) { [self] in
            if let port { CGEvent.tapEnable(tap:port,enable:false) }
            watchdog?.invalidate()
            CFRunLoopStop(loop)
        }
        CFRunLoopWakeUp(loop)
    }

    private func send(_ input: TabSequence.Input) {
        guard let action = stream.receive(input) else { return }
        // Recover if the OS drops a modifier event during a focus change.
        // The timer is local to this thread and never runs while idle.
        if stream.held {
            if watchdog == nil {
                watchdog = Timer.scheduledTimer(withTimeInterval:0.025,repeats:true) { [weak self] _ in
                    if !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) {
                        self?.send(.release)
                    }
                }
            }
        } else {
            watchdog?.invalidate()
            watchdog = nil
        }
        DispatchQueue.main.async { [delivery] in delivery(action) }
    }

    private func handle(_ type:CGEventType, _ event:CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            send(.escape)
            tabDown = false
            escapeDown = false
            if let port { CGEvent.tapEnable(tap:port,enable:true) }
            return false
        }
        if type == .flagsChanged {
            if stream.held && !event.flags.contains(.maskCommand) { send(.release) }
            return false
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard code == kVK_Tab || code == kVK_Escape else { return false }
        if type == .keyUp {
            if stream.held && !event.flags.contains(.maskCommand) { send(.release) }
            if code == kVK_Tab { defer { tabDown = false }; return tabDown }
            defer { escapeDown = false }
            return escapeDown
        }
        guard type == .keyDown else { return false }
        if code == kVK_Escape {
            guard stream.held else {
                escapeDown = false
                return false
            }
            escapeDown = true
            send(.escape)
            return true
        }
        let flags = event.flags
        guard flags.contains(.maskCommand),
              flags.intersection([.maskAlternate,.maskControl]).isEmpty else {
            tabDown = false
            return false
        }
        tabDown = true
        send(.tab(backwards:flags.contains(.maskShift)))
        return true
    }
}
