import FlipCore
#if !STANDALONE
import XCTest
#else
class XCTestCase {}
func XCTAssertEqual<T:Equatable>(_ a:T,_ b:T, line: Int = #line) {
    precondition(a == b, "Expected \(b), got \(a) on line \(line)")
}
func XCTAssertNil<T>(_ a:T?, line: Int = #line) {
    precondition(a == nil, "Expected nil on line \(line)")
}
@main
struct TestRunner {
    static func main() {
        let tests = CoreTests()
        tests.testProfiles()
        tests.testClaudeProfiles()
        tests.testInstantToggle()
        tests.testSnapshot()
        tests.testClickSelection()
        tests.testQueuedTaps()
        tests.testHeldAndCancelled()
        tests.testStaleFocusAndFailure()
        print("PASS: profiles, 10,000 alternating selections, snapshot, click selection, reverse cycling, 1,000 queued taps, cancellation and delayed focus")
    }
}
#endif

final class CoreTests: XCTestCase {
    func testProfiles() {
        func chrome(_ t: String) -> Label { Label(title:t, app:"Chrome", bundle:"com.google.Chrome") }
        let suffix = " - Google Chrome – "
        let inbox = chrome("Inbox" + suffix + "Alex (example.org)")
        XCTAssertEqual(inbox.title, "Inbox")
        XCTAssertEqual(inbox.profile, "example.org")
        XCTAssertEqual(chrome("Page" + suffix + "Alex").profile, "Alex")
        XCTAssertEqual(chrome("Page" + suffix + "Alex (Home)").profile, "Alex (Home)")
        XCTAssertEqual(chrome("Test - Google Chrome").title, "Test")
        XCTAssertEqual(chrome("edited - Google Chrome – draft" + suffix + "Work").title, "edited - Google Chrome – draft")
        XCTAssertNil(Label(title:"Inbox" + suffix + "Work", app:"Notes",bundle:"com.apple.Notes").profile)
        XCTAssertEqual(chrome("").title,"Chrome")
    }

    func testClaudeProfiles() {
        let personal = ClaudeProfile.name(arguments:["Claude"])
        let work = ClaudeProfile.name(arguments:["Claude", "--user-data-dir=/Users/test/Library/Application Support/Claude Profiles/Work/Desktop"])
        XCTAssertEqual(personal, "Personal")
        XCTAssertEqual(work, "Work")
        XCTAssertEqual(ClaudeProfile.name(arguments:["--user-data-dir", "/tmp/Other Team/Desktop/"]), "Other Team")
        XCTAssertEqual(ClaudeProfile.name(arguments:["--user-data-dir=/tmp/Research"]), "Research")
        XCTAssertEqual(ClaudeProfile.name(arguments:["--user-data-dir=/Users/test/Library/Application Support/Claude"]), "Personal")
        XCTAssertNil(ClaudeProfile.name(arguments:["--user-data-dir"]))
        XCTAssertNil(ClaudeProfile.name(arguments:["--user-data-dir="]))
        let first = Label(title:"Claude",app:"Claude",bundle:ClaudeProfile.bundleID,claudeProfile:personal)
        let second = Label(title:"Claude",app:"Claude",bundle:ClaudeProfile.bundleID,claudeProfile:work)
        XCTAssertEqual(first.title,second.title)
        XCTAssertEqual(first.profile,"Personal")
        XCTAssertEqual(second.profile,"Work")
        XCTAssertEqual(first.colorIndex == second.colorIndex,false)
        XCTAssertNil(Label(title:"Claude",app:"Notes",bundle:"com.apple.Notes",claudeProfile:work).profile)
    }

    func testInstantToggle() {
        var list = Recency()
        list.reconcile([1,2,3])
        for i in 0..<10000 {
            let fast = Cycle(list.ids, backwards:false, currentIsFirst:true)!
            XCTAssertEqual(fast.selected, i % 2 == 0 ? 2 : 1)
            list.focus(fast.selected)
        }
    }

    func testClickSelection() {
        let ids = (1...30).map(UInt32.init)
        for clicked in ids {
            var cycle = Cycle(ids, backwards:false, currentIsFirst:true)
            XCTAssertEqual(Cycle.consume(&cycle, clicked:clicked),clicked)
            XCTAssertNil(Cycle.consume(&cycle)) // Command released after click
        }
        var invalid = Cycle(ids, backwards:false, currentIsFirst:true)
        XCTAssertNil(Cycle.consume(&invalid, clicked:99))
        XCTAssertNil(Cycle.consume(&invalid))
        var keyboard = Cycle(ids, backwards:false, currentIsFirst:true)
        XCTAssertEqual(Cycle.consume(&keyboard),2)
    }

    func testSnapshot() {
        var list = Recency()
        list.reconcile([10,11,12,11])
        var cycle = Cycle(list.ids, backwards:false,currentIsFirst:true)!
        list.focus(12)
        list.reconcile([10,12,13])
        XCTAssertEqual(list.ids, [12,10,13])
        XCTAssertEqual(cycle.selected,11)
        cycle.advance(backwards:false)
        XCTAssertEqual(cycle.selected,12)
        cycle.advance(backwards:false)
        XCTAssertEqual(cycle.selected,10)
        cycle.advance(backwards:true)
        XCTAssertEqual(cycle.selected,12)
        XCTAssertEqual(Cycle([5,8,1],backwards:true,currentIsFirst:true)?.selected,1)
        XCTAssertEqual(Cycle([5,8],backwards:false,currentIsFirst:false)?.selected,5)
        XCTAssertEqual(Cycle([1],backwards:false,currentIsFirst:true)?.selected,1)
        XCTAssertNil(Cycle([],backwards:false,currentIsFirst:false))
    }

    func testQueuedTaps() {
        // The UI does not run until after ALL 1,000 chords are released.
        var stream = TabSequence()
        var queued: [TabSequence.Action] = []
        for _ in 0..<1000 {
            queued.append(stream.receive(.tab(backwards: false))!)
            queued.append(stream.receive(.release)!)
            XCTAssertNil(stream.receive(.release))
        }
        var order = FocusOrder()
        order.reconcile([11,22,33])
        var cycle: Cycle?
        var commits = 0
        for action in queued {
            switch action {
            case .step(let reverse):
                XCTAssertNil(cycle)
                cycle = order.cycle(backwards:reverse, active:11)
            case .commit:
                let selected = cycle!.selected
                XCTAssertEqual(selected,commits % 2 == 0 ? 22 : 11)
                order.request(selected)
                // A delayed AX scan still reports the window we just left.
                XCTAssertEqual(order.observe(selected == 22 ? 11 : 22),false)
                cycle = nil
                commits += 1
            case .cancel: preconditionFailure()
            }
        }
        XCTAssertEqual(commits,1000)
    }

    func testHeldAndCancelled() {
        var stream = TabSequence()
        XCTAssertNil(stream.receive(.escape))
        XCTAssertEqual(stream.receive(.tab(backwards:false)),.step(backwards:false))
        XCTAssertEqual(stream.receive(.tab(backwards:true)),.step(backwards:true))
        XCTAssertEqual(stream.receive(.escape),.cancel)
        XCTAssertNil(stream.receive(.release))
        XCTAssertEqual(stream.receive(.tab(backwards:false)),.step(backwards:false))
        XCTAssertEqual(stream.receive(.release),.commit)
        XCTAssertEqual(stream.held,false)
    }

    func testStaleFocusAndFailure() {
        var order = FocusOrder()
        order.reconcile([1,2,3])
        order.request(2)
        XCTAssertEqual(order.observe(1),false)
        XCTAssertEqual(order.observe(3),false)
        XCTAssertEqual(order.cycle(backwards:false, active:1)?.selected,1)
        XCTAssertEqual(order.observe(2),true)
        XCTAssertEqual(order.recency.ids,[2,1,3])
        order.request(1)
        order.expire(2)
        XCTAssertEqual(order.observe(2),false)
        order.expire(1)
        XCTAssertEqual(order.observe(2),true)
        XCTAssertEqual(order.cycle(backwards:false,active:2)?.selected,1)
        order.request(3)
        order.reconcile([1,2])
        XCTAssertEqual(order.observe(1),true)
        XCTAssertEqual(order.cycle(backwards:false,active:1)?.selected,2)
        XCTAssertEqual(order.cycle(backwards:false,active:2)?.selected,1)
    }
}
