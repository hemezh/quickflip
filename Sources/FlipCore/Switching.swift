import Foundation

public enum ClaudeProfile {
    public static let bundleID = "com.anthropic.claudefordesktop"

    // The default Claude data directory is the personal instance. Custom
    // profiles use either <profile> or <profile>/Desktop for Electron data.
    public static func name(arguments: [String]) -> String? {
        let flag = "--user-data-dir"
        var path: String?
        for (index, argument) in arguments.enumerated() {
            if argument == flag {
                guard index + 1 < arguments.count else { return nil }
                path = arguments[index + 1]
            } else if argument.hasPrefix(flag + "=") {
                path = String(argument.dropFirst(flag.count + 1))
            }
        }
        guard let path else { return "Personal" }
        guard path.hasPrefix("/") else { return nil }
        let dir = URL(fileURLWithPath: path, isDirectory:true).standardizedFileURL
        if dir.path.hasSuffix("/Library/Application Support/Claude") { return "Personal" }
        let folder = dir.lastPathComponent == "Desktop" ? dir.deletingLastPathComponent() : dir
        guard folder.path != "/", !folder.lastPathComponent.isEmpty else { return nil }
        return folder.lastPathComponent
    }
}

public struct Label: Equatable {
    public let title: String
    public let profile: String?

    public init(title raw: String, app: String, bundle: String, claudeProfile: String? = nil) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var badge = bundle == ClaudeProfile.bundleID ? claudeProfile : nil
        if bundle == "com.google.Chrome" || bundle.hasPrefix("com.google.Chrome.") {
            for divider in [" - Google Chrome – ", " - Google Chrome - ", " – Google Chrome – "] {
                if let range = text.range(of: divider, options: .backwards) {
                    let suffix = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    guard !suffix.isEmpty else { continue }
                    badge = suffix
                    // Prefer a short, recognizable account domain when Chrome includes one.
                    if suffix.last == ")", let start = suffix.range(of: " (", options: .backwards) {
                        let domain = suffix[start.upperBound...].dropLast()
                        if domain.contains("."), !domain.contains(" ") { badge = String(domain) }
                    }
                    text = String(text[..<range.lowerBound])
                    break
                }
            }
            if badge == nil, text.hasSuffix(" - Google Chrome") {
                text.removeLast(" - Google Chrome".count)
            }
        }
        self.title = text.isEmpty ? app : text
        self.profile = badge
    }

    public var colorIndex: Int {
        // Swift's built-in hash is randomized per launch.
        Int((profile ?? "").utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 } % 7)
    }
}

// Only the front of the list changes on a successful focus. Keep the cycle
// snapshot fixed until release, even as the background index refreshes.
public struct Recency {
    public private(set) var ids: [UInt32] = []
    public init() {}
    public mutating func reconcile(_ incoming: [UInt32]) {
        let valid = Set(incoming)
        ids.removeAll { !valid.contains($0) }
        var seen = Set(ids)
        for id in incoming where seen.insert(id).inserted { ids.append(id) }
    }
    public mutating func focus(_ id: UInt32) {
        guard ids.first != id else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
    }
}

public struct Cycle {
    public let ids: [UInt32]
    public private(set) var index: Int
    public var selected: UInt32 { ids[index] }
    public init?(_ ids: [UInt32], backwards: Bool, currentIsFirst: Bool) {
        guard !ids.isEmpty else { return nil }
        self.ids = ids
        index = backwards ? ids.count - 1 : (currentIsFirst ? 1 % ids.count : 0)
    }
    // Both a click and Command-up can arrive for one cycle. Consume it
    // before changing focus so the second event cannot switch again.
    public static func consume(_ cycle: inout Cycle?, clicked: UInt32? = nil) -> UInt32? {
        guard let active = cycle else { return nil }
        cycle = nil
        if let clicked { return active.ids.contains(clicked) ? clicked : nil }
        return active.selected
    }

    public mutating func advance(backwards: Bool) {
        index = (index + (backwards ? ids.count - 1 : 1)) % ids.count
    }
}

// Feed key transitions in hardware order. A release starts a new cycle even
// when the next press is already queued by the time the UI thread wakes up.
public struct TabSequence {
    public enum Action: Equatable { case step(backwards: Bool), commit, cancel }
    public enum Input { case tab(backwards: Bool), release, escape }
    public private(set) var held = false
    public init() {}
    public mutating func receive(_ input: Input) -> Action? {
        switch input {
        case .tab(let backwards):
            held = true
            return .step(backwards: backwards)
        case .release:
            guard held else { return nil }
            held = false
            return .commit
        case .escape:
            guard held else { return nil }
            held = false
            return .cancel
        }
    }
}

// The last requested window is authoritative until macOS catches up or
// the request expires. An observer may temporarily see the old window or
// an app's default window while another window is being raised.
public struct FocusOrder {
    public private(set) var recency = Recency()
    private var pending: UInt32?
    public init() {}

    public mutating func reconcile(_ incoming: [UInt32], initial: Bool = false) {
        if initial && pending == nil { recency = Recency() }
        recency.reconcile(incoming)
        if let id = pending, !recency.ids.contains(id) { pending = nil }
    }

    public mutating func request(_ id: UInt32) {
        pending = id
        recency.focus(id)
    }

    public mutating func expire(_ id: UInt32) {
        if pending == id { pending = nil }
    }

    @discardableResult
    public mutating func observe(_ id: UInt32) -> Bool {
        if let pending, pending != id { return false }
        pending = nil
        recency.focus(id)
        return true
    }

    public func cycle(backwards: Bool, active: UInt32?) -> Cycle? {
        var list = recency
        if let current = pending ?? active, list.ids.contains(current) {
            list.focus(current)
            return Cycle(list.ids, backwards: backwards, currentIsFirst: true)
        }
        return Cycle(list.ids, backwards: backwards, currentIsFirst: false)
    }
}
