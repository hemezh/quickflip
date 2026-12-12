import AppKit
import Carbon
import FlipCore

// WindowServer resolves these two shortcuts before Carbon hotkeys. Never
// edit symbolic-hotkey plists. Return the shortcuts on quit or process death.
enum NativeKeys {
    typealias Setter = @convention(c) (Int32, Bool) -> Int32
    typealias Getter = @convention(c) (Int32) -> Bool
    static let handle = UnsafeMutableRawPointer(bitPattern:-2)
    static let set = dlsym(handle,"CGSSetSymbolicHotKeyEnabled").map { unsafeBitCast($0,to:Setter.self) }
    static let get = dlsym(handle,"CGSIsSymbolicHotKeyEnabled").map { unsafeBitCast($0,to:Getter.self) }
    static let keys: [Int32] = [1,2]
    static func restore() {
        for key in keys { _ = set?(key,true) }
    }

    // A tiny blocking reader. A clean exit sends a byte. A crash closes
    // the pipe with no byte, so the helper puts the stock switcher back.
    static func waitForParent() {
        if FileHandle.standardInput.readData(ofLength:1).isEmpty { restore() }
    }
}

private let signature: OSType = 0x51464C50
private func handleKey(_ next: EventHandlerCallRef?, _ event: EventRef?, _ ptr: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let ptr else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                            nil,MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr, key.signature == signature
    else { return OSStatus(eventNotHandledErr) }
    Unmanaged<Shortcut>.fromOpaque(ptr).takeUnretainedValue().press(key.id)
    return noErr
}

final class Shortcut {
    private var listener: TabListener?
    private(set) var steps = 0
    private(set) var releases = 0
    var mode: String { listener == nil ? "Carbon" : "event" }
    private var handler: EventHandlerRef?
    private var refs: [EventHotKeyRef] = []
    private var escape: EventHotKeyRef?
    private var ticker: DispatchSourceTimer?
    private var lifeline: FileHandle?
    private var guardian: Process?
    private(set) var active = false
    var begin: ((Bool) -> Void)?
    var end: ((Bool) -> Void)?

    func start() -> String? {
        if active { return nil }
        guard NativeKeys.get != nil, NativeKeys.set != nil else { return "This macOS version lacks shortcut support" }
        guard NativeKeys.keys.allSatisfy({ NativeKeys.get?($0) == true }) else { return "Another switcher owns ⌘Tab" }
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard), eventKind:UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(),handleKey,1,&spec,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard status == noErr else { return "Keyboard handler failed (\(status))" }
        let pipe = Pipe()
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--restore-on-crash"]
        child.standardInput = pipe
        do { try child.run() } catch { stop(); return "Could not start shortcut recovery" }
        guardian = child
        lifeline = pipe.fileHandleForWriting
        for key in NativeKeys.keys {
            guard NativeKeys.set?(key,false) == 0, NativeKeys.get?(key) == false else {
                stop(); return "Could not reserve ⌘Tab"
            }
        }
        let input = TabListener { [weak self] action in
            guard let self, self.active else { return }
            switch action {
            case .step(let reverse):
                self.steps += 1
                self.begin?(reverse)
            case .commit:
                self.releases += 1
                self.end?(false)
            case .cancel:
                self.end?(true)
            }
        }
        if input.start() {
            listener = input
            active = true
            return nil
        }
        input.stop()
        // A system configuration can deny an event tap but allow Carbon.
        for id in [UInt32(1),2] {
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(kVK_Tab),UInt32(cmdKey | (id == 2 ? shiftKey : 0)),
                           EventHotKeyID(signature:signature,id:id),GetApplicationEventTarget(),
                           UInt32(kEventHotKeyNoOptions),&ref)
            guard result == noErr, let ref else { stop(); return "Shortcut in use (\(result))" }
            refs.append(ref)
        }
        active = true
        return nil
    }

    static var commandHeld: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
    }

    func press(_ id: UInt32) {
        if id == 3 { finish(cancel:true); return }
        steps += 1
        begin?(id == 2)
        // A quick tap may have ended before Carbon delivered the press.
        if !Self.commandHeld { finish(cancel:false); return }
        guard ticker == nil else { return }
        RegisterEventHotKey(UInt32(kVK_Escape),UInt32(cmdKey),EventHotKeyID(signature:signature,id:3),
                            GetApplicationEventTarget(),0,&escape)
        // No polling while idle. Read modifier state only, never typed text.
        let source = DispatchSource.makeTimerSource(flags:.strict,queue:.main)
        source.schedule(deadline:.now(),repeating:.milliseconds(2),leeway:.microseconds(200))
        source.setEventHandler { [weak self] in
            if !Self.commandHeld { self?.finish(cancel:false) }
        }
        ticker = source
        source.resume()
    }

    func finish(cancel: Bool) {
        if !cancel { releases += 1 }
        ticker?.cancel()
        ticker = nil
        if let escape { UnregisterEventHotKey(escape); self.escape = nil }
        end?(cancel)
    }

    func stop() {
        listener?.stop()
        listener = nil
        finish(cancel:true)
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        if let lifeline {
            NativeKeys.restore()
            try? lifeline.write(contentsOf:Data([1]))
            try? lifeline.close()
            self.lifeline = nil
        }
        guardian = nil
        active = false
    }
}
