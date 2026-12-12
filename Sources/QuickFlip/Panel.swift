import AppKit
import FlipCore

private func ink(_ v:Int,_ alpha:Double = 1) -> NSColor {
    NSColor(srgbRed:Double(v>>16)/255,green:Double((v>>8)&255)/255,blue:Double(v&255)/255,alpha:alpha)
}

private func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double,_ fill:NSColor, edge:NSColor?=nil) {
    let shape = NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
    fill.setFill()
    shape.fill()
    if let edge { edge.setStroke(); shape.lineWidth = 0.8; shape.stroke() }
}

private let badgeFont = NSFont.systemFont(ofSize:12,weight:.semibold)
private let colors = [0x73C8FF,0xFF97B9,0xEDDB7C,0xB7A1FF,0xA8D879,0xFFC17E,0x6BE0BB]
private let lightColors = [0x015EAC,0xA9265B,0x786005,0x6147AC,0x426600,0x974706,0x006554]

final class ListView: NSView {
    var rows: [(Entry, NSImage?)] = []
    var selected = 0
    var first = 0
    let step = 33.0
    var choose: ((WindowID) -> Void)?
    private var tracking: NSTrackingArea?
    private var hovered: Int? {
        didSet { if oldValue != hovered { needsDisplay = true } }
    }
    private var scrollOffset = 0.0
    private var capacity: Int { max(0,Int((bounds.height - 16) / step)) }

    override var isFlipped:Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero, options:[.activeAlways,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],
                                  owner:self, userInfo:nil)
        addTrackingArea(area)
        tracking = area
    }

    func row(at point: NSPoint) -> Int? {
        guard bounds.insetBy(dx:7.5,dy:8).contains(point) else { return nil }
        let index = first + Int((point.y - 8) / step)
        return rows.indices.contains(index) ? index : nil
    }

    private func hit(_ event: NSEvent) -> Int? {
        row(at:convert(event.locationInWindow,from:nil))
    }

    override func mouseMoved(with event: NSEvent) { hovered = hit(event) }
    override func mouseExited(with event: NSEvent) { hovered = nil }
    override func mouseDown(with event: NSEvent) {
        guard let index = hit(event) else { return }
        choose?(rows[index].0.id)
    }

    override func scrollWheel(with event: NSEvent) {
        guard rows.count > capacity else { return }
        scrollOffset -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : step)
        let change = Int(scrollOffset / step)
        guard change != 0 else { return }
        scrollOffset -= Double(change) * step
        first = min(rows.count - capacity, max(0,first + change))
        hovered = hit(event)
        needsDisplay = true
    }

    func resetPointer() {
        hovered = nil
        scrollOffset = 0
    }
    private let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private func text(_ s:String, _ x:Double, _ center:Double, _ width:Double, _ font:NSFont, _ color:NSColor) {
        let attributes: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:color,.paragraphStyle:paragraph]
        let line = NSAttributedString(string:s,attributes:attributes)
        let height = ceil(line.size().height)
        line.draw(in:NSRect(x:x,y:round(center-height/2),width:width,height:height))
    }

    override func draw(_ dirtyRect:NSRect) {
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let w = bounds.width
        box(0.5,0.5,w-1,bounds.height-1,17,dark ? ink(0x222327):ink(0xFAFAFC),
            edge: dark ? ink(0x55565B):ink(0xC3C4C8))
        for (i,pair) in rows.dropFirst(first).prefix(capacity).enumerated() {
            let (entry,icon) = pair
            let y = 8 + (Double(i)+0.5)*step
            let active = first+i == selected
            if active {
                box(7.5,y-16,w-15,32,9,dark ? ink(0x314969):ink(0xDDEAFE),edge:ink(0x689CEB))
            } else if hovered == first+i {
                box(7.5,y-16,w-15,32,9,NSColor.labelColor.withAlphaComponent(0.09))
            }
            icon?.draw(in:NSRect(x:15,y:y-11,width:22,height:22),from:.zero,operation:.sourceOver,
                       fraction:entry.minimized ? 0.65:1,respectFlipped:true,hints:nil)
            var x = 47.0
            if let profile = entry.label.profile {
                let color = ink((dark ? colors:lightColors)[entry.label.colorIndex])
                let size = min(ceil((profile as NSString).size(withAttributes:[.font:badgeFont]).width),106)
                box(29,y+2,9,9,4.5,color,edge:dark ? ink(0x25262A):.white)
                box(x,y-10,size+16,20,6,color.withAlphaComponent(0.12))
                text(profile,x+8,y,size+1,badgeFont,color)
                x += size+26
            }
            text(entry.label.title,x,y,w-x-19,.systemFont(ofSize:13.5,weight:active ? .semibold:.regular),
                 entry.minimized && !active ? .secondaryLabelColor:.labelColor)
        }
    }
}

final class Panel {
    private let panel: NSPanel
    private let view = ListView()
    var choose: ((WindowID) -> Void)? {
        get { view.choose }
        set { view.choose = newValue }
    }

    init() {
        panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        panel.contentView = view
        panel.isReleasedWhenClosed = false
    }

    func show(_ rows:[Entry], selection:Int, icons:[pid_t:NSImage]) {
        guard !rows.isEmpty, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let count = min(rows.count,18,max(1,Int((area.height-64)/view.step)))
        view.first = max(0,min(selection-count/2,rows.count-count))
        view.selected = selection
        view.resetPointer()
        view.rows = rows.map { ($0,icons[$0.pid]) }
        let width = min(444,area.width-32)
        let height = 16+Double(count)*view.step
        let frame = NSRect(x:round(area.midX-width/2),y:round(area.midY-height/2),width:width,height:height)
        if frame != panel.frame { panel.setFrame(frame,display:false) }
        view.needsDisplay = true
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
        view.rows = []
    }
}
