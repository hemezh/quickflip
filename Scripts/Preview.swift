import AppKit
import FlipCore

// Render the real list view using fixtures only. No desktop capture or window access.
@main
enum Preview {
    static func main() throws {
        _ = NSApplication.shared
        let fixture: [(String, String, String?)] = [
            ("Slack","Threads",nil),
            ("Google Chrome","Inbox - Google Chrome – Cedar",nil),
            ("Claude","Claude","Cedar"),
            ("Google Chrome","Inbox - Google Chrome – Orbit",nil),
            ("Claude","Claude","Orbit"),
            ("Finder","Downloads",nil)
        ]
        let view = ListView(frame:NSRect(x:0,y:0,width:444,height:16+fixture.count*33))
        view.selected = 1
        for (name,title,profile) in fixture {
            let bundle = name == "Claude" ? ClaudeProfile.bundleID : (name == "Google Chrome" ? "com.google.Chrome" : "")
            let path = name == "Finder" ? "/System/Library/CoreServices/Finder.app" :
                       name == "Terminal" ? "/System/Applications/Utilities/Terminal.app" : "/Applications/\(name).app"
            let entry = Entry(id:UInt32(view.rows.count + 1),pid:0,element:AXUIElementCreateSystemWide(),owner:.current,
                              label:Label(title:title,app:name,bundle:bundle,claudeProfile:profile),
                              minimized:false)
            view.rows.append((entry,NSWorkspace.shared.icon(forFile:path)))
        }
        for row in fixture.indices {
            for x in [24.0, 68.0, 220.0, 432.0] {
                precondition(view.row(at:NSPoint(x:x,y:Double(24+33*row))) == row)
            }
        }
        precondition(view.row(at:NSPoint(x:40,y:7)) == nil)
        precondition(view.row(at:NSPoint(x:40,y:view.bounds.height-2)) == nil)
        precondition(view.row(at:NSPoint(x:2,y:30)) == nil)
        view.first = 3
        precondition(view.row(at:NSPoint(x:40,y:24)) == 3)
        view.first = 0
        for (mode,name) in [(NSAppearance.Name.darkAqua,"dark"),(.aqua,"light")] {
            view.appearance = NSAppearance(named:mode)
            let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(view.bounds.width)*2,
                pixelsHigh:Int(view.bounds.height)*2,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
                isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            image.size = view.bounds.size
            let context = NSGraphicsContext(bitmapImageRep:image)!
            NSGraphicsContext.current = NSGraphicsContext(cgContext:context.cgContext,flipped:true)
            context.cgContext.translateBy(x:0,y:view.bounds.height)
            context.cgContext.scaleBy(x:1,y:-1)
            view.effectiveAppearance.performAsCurrentDrawingAppearance { view.draw(view.bounds) }
            try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/\(name).png"))
        }
    }
}
