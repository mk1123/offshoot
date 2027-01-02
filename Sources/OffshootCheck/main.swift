import AppKit
import OffshootStyle
import OffshootCore
@testable import OffshootUI

// Drives the real window with key events on made-up notes and saves screenshots to output/.
// Usage: .build/debug/OffshootCheck, which stays invisible, or scripts/check.sh, which takes over the screen and keyboard. With --notes <folder>, only times the app on a copy of a real folder.

let front = CommandLine.arguments.contains("--front")
let realNotes = CommandLine.arguments.firstIndex(of: "--notes").map { URL(fileURLWithPath: CommandLine.arguments[$0 + 1]) }
let app = NSApplication.shared
app.setActivationPolicy(front ? .regular : .prohibited) // macOS never brings a prohibited app to the front
/// The checks copy and paste on a clipboard of their own, and make no sound.
extension NSPasteboard {
    static let forChecks = NSPasteboard(name: .init("offshoot-check-\(getpid())"))
    @objc class func checksGeneral() -> NSPasteboard { forChecks }
}
method_exchangeImplementations(class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general))!, class_getClassMethod(NSPasteboard.self, #selector(NSPasteboard.checksGeneral))!)
Beep.isOn = false
let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let output = project.appendingPathComponent("output")
Theme.loadFonts(from: project.appendingPathComponent("Resources/Fonts"))
let folder = realNotes ?? FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-check-\(UUID().uuidString)")
let suite = "offshoot-check-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
var failures = 0
setlinebuf(stdout)

func check(_ what: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
    if !passed { failures += 1 }
    print(passed ? "ok    \(what)" : "FAIL  \(what)  \(detail())")
}
func finish() -> Never {
    print(failures == 0 ? "all checks passed" : "\(failures) checks failed")
    defaults.removePersistentDomain(forName: suite)
    if realNotes == nil { try? FileManager.default.removeItem(at: folder) }
    exit(failures == 0 ? 0 : 1)
}
func time(_ work: () -> Void) -> Double { let start = CACurrentMediaTime(); work(); return (CACurrentMediaTime() - start) * 1000 }

if realNotes == nil {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let samples = [
        "202408010138 Why running calms me": "---\nuid: [[202408010138]]\ntags: #running #calm\n---\n\n# Why running calms me\n\nI notice the noise stops around the second mile. It might be the rhythm, or that nobody can reach me.\n\nThis is close to what I wrote in [[202408010139]].\n",
        "202408010139 Long showers": "---\nuid: [[202408010139]]\ntags: #calm\n---\n\n# Long showers\n\nThe other place where nobody can reach me.\n",
        "202407120900 Things I never regret": "---\nuid: [[202407120900]]\ntags: #lists\n---\n\n# Things I never regret\n\n- Going for a **short** walk\n- Calling *home*\n- [ ] Writing it down\n\n> The days are long but the years are short.\n\n## Later\n\nSee https://example.com and `zettel`.\n",
        "202406010800 Weekly plan": "# Weekly plan\n\nRun twice. #work\n", "202405010800 Letters": "# Letters\n\nTo nobody in particular.\n",
        "202404010800 Board games": "# Board games\n\nAzul, Root, Brass.\n", "202403010800 Morning pages": "# Morning pages\n\nThree pages, by hand.\n",
    ]
    for (name, text) in samples { try text.write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
}
var workspace: Workspace!
let launch = time { workspace = try! Workspace(folder: folder, defaults: defaults) }
app.mainMenu = AppMenu.make(for: workspace)
var window: NSWindow { workspace.window }
if front { app.finishLaunching(); window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true) }
else { window.setFrameOrigin(NSPoint(x: -4000, y: 0)); window.orderFrontRegardless() }

/// Someone may be using this Mac, so without --front every window is invisible and out of the mouse's way, and the run ends if it still gets in front.
func stayBehind() {
    guard !front else { return }
    for window in app.windows where window.alphaValue != 0 || !window.ignoresMouseEvents { window.alphaValue = 0; window.ignoresMouseEvents = true }
    if app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { print("FAIL  the checks came to the front, so they stopped"); exit(2) }
}
let watching = front ? [] : [NSWindow.willBeginSheetNotification, NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification].map {
    NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { _ in stayBehind() }
}
stayBehind()

func wait(_ seconds: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
func event(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                     context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
}
func menuItem(_ event: NSEvent) -> NSMenuItem? {
    app.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.first {
        $0.keyEquivalent.lowercased() == event.charactersIgnoringModifiers?.lowercased() && $0.keyEquivalentModifierMask == event.modifierFlags.intersection([.command, .shift, .option, .control])
    }
}
/// macOS reads a shortcut with Shift from the physical key, so these need their real codes.
let keyCodes: [String: UInt16] = ["f": 3, "h": 4, "j": 38, "k": 40, "l": 37, "p": 35, "x": 7, "e": 14, "z": 6, "d": 2, "s": 1, "o": 31, "t": 17, "m": 46, "i": 34]
func press(_ characters: String, code: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = []) {
    let code = code == 0 ? keyCodes[characters] ?? 0 : code
    var event = event(modifiers.contains(.shift) ? characters.uppercased() : characters, code, modifiers)
    if modifiers == [.command, .shift] || modifiers == [.option, .shift], code != 0, let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: true) {
        // Menus only match Shift shortcuts on events shaped like the keyboard's own.
        key.flags = modifiers.contains(.command) ? [.maskCommand, .maskShift] : [.maskAlternate, .maskShift]
        event = NSEvent(cgEvent: key) ?? event
    }
    if !modifiers.isEmpty {
        // Without keyboard focus (a locked screen), macOS sends Undo, Copy and the like nowhere, so they are sent to the view here.
        if !window.isKeyWindow, let item = menuItem(event), item.target == nil, let action = item.action {
            _ = window.firstResponder?.tryToPerform(action, with: item)
            return wait()
        }
        if app.mainMenu!.performKeyEquivalent(with: event) { return wait() }
    }
    window.sendEvent(event)
    wait(0.004)
}
func enter(_ modifiers: NSEvent.ModifierFlags = []) { press("\r", code: 36, modifiers) }
func type(_ text: String) { for character in text { character == "\n" ? enter() : press(String(character)) } }
func tab() { press("\t", code: 48) }
func focusText() { window.makeFirstResponder(workspace.focused.text); wait(0.05) }
func escape() { press("\u{1B}", code: 53) }
func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

// Types each search in a file ({"key": "search"}) with the real service, on the copy of a folder given with --notes, and saves the answers.
if let place = CommandLine.arguments.firstIndex(of: "--related") {
    let searches = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[place + 1])))
    let key = try String(contentsOf: project.appendingPathComponent("Phone/Key/typesafe-key"), encoding: .utf8)
    workspace.close()
    workspace = try Workspace(folder: folder, defaults: defaults, related: RelatedSearch(key: key)); app.mainMenu = AppMenu.make(for: workspace)
    window.setFrameOrigin(NSPoint(x: -4000, y: 0)); window.orderFrontRegardless()
    workspace.showSearch(nil); wait(1)
    var results: [String: [String: Any]] = [:]
    for (name, query) in searches.sorted(by: { $0.key < $1.key }) {
        let typing = time { workspace.bar.query = query; workspace.bar.onChange?() }
        let atOnce = workspace.list.notes.count
        let end = Date().addingTimeInterval(4)
        while workspace.related.state == .searching, Date() < end { wait(0.01) }
        results[name] = ["p": workspace.related.answers, "ms": workspace.related.duration * 1000, "state": "\(workspace.related.state)", "typing": typing, "atOnce": atOnce, "found": workspace.related.found.mapValues(\.sentence)]
        if query.hasSuffix("?") { workspace.selectNext(nil); shoot("90-question-\(name)"); shoot("90-question-\(name)-light", dark: false) }
        if ["ai", "speed"].contains(name) { shoot("60-related-\(name)"); shoot("60-related-\(name)-light", dark: false) }
        wait(1)
    }
    try JSONSerialization.data(withJSONObject: results).write(to: output.appendingPathComponent("search/app.json"))
    finish()
}

// --thoughts <title>... with --notes <copy>: pictures of real notes with what is linked to them.
if let at = CommandLine.arguments.firstIndex(of: "--thoughts") {
    for (number, title) in CommandLine.arguments[(at + 1)...].enumerated() {
        workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.3)
        shoot("110-note-\(number)", dark: false)
        print("      open the panel: \(Int(time { workspace.toggleLinked(nil) })) ms, again: \(Int(time { workspace.refreshSides() })) ms, thoughts: \(workspace.focused.side?.sheet.rows.filter(\.isChoice).count ?? 0)"); wait(0.3)
        shoot("111-linked-\(number)", dark: false)
        if let side = workspace.focused.side { side.field.stringValue = "deci"; side.onFind?(); wait(0.2); shoot("112-find-\(number)", dark: false); side.field.stringValue = "" }
        focusText(); let key = time { type("a") }; print("      one key with the panel open: \(Int(key)) ms"); press("z", [.command])
        workspace.toggleLinked(nil); wait(0.1)
    }
    finish()
}
// --sources with --notes <copy>: opens every passage kept in the notes at its source, and says whether it is found there.
if CommandLine.arguments.contains("--sources") {
    var quotes: [(String, Quote)] = []
    for note in workspace.store.find("", order: .created) {
        let kept = workspace.store.thoughts(in: note.file).flatMap { $0.thought?.behind ?? [] }.compactMap { if case .quote(let quote) = $0 { quote } else { nil } } + workspace.store.loose(in: note.file)
        for quote in kept where !quotes.contains(where: { $0.1 == quote }) { quotes.append((note.title, quote)) }
    }
    for (title, quote) in quotes {
        guard let url = quote.url, let address = URL(string: WebPage.plain(url)) else { print("      no address: \(title.prefix(40))"); continue }
        let page = WebPane(url: address); page.frame = window.contentView!.bounds; window.contentView!.addSubview(page)
        var isMissing = false; page.mark([quote.text]); page.go(toQuote: quote.text) { isMissing = true }
        var isFound = false; let end = Date().addingTimeInterval(14)
        while !isFound, !isMissing, Date() < end {
            wait(0.4)
            if let pdf = page.pdf { isFound = pdf.find(quote.text) != nil } else { var done = false; page.call("return offshoot.marked().length") { isFound = ($0 as? Int ?? 0) > 0; done = true }; let stop = Date().addingTimeInterval(2); while !done, Date() < stop { wait(0.05) } }
        }
        print(isFound ? "found " : "ABSENT", page.pdf == nil ? "page" : "pdf ", title.prefix(38), "|", address.host() ?? "", "|", quote.text.prefix(45).replacingOccurrences(of: "\n", with: " "))
        page.removeFromSuperview()
    }
    finish()
}
if realNotes != nil {
    wait(0.5)
    check("opens \(workspace.store.count) notes in \(Int(launch)) ms", launch < 1500)
    workspace.showSearch(nil)
    var keys: [Double] = []
    for character in "running (calm OR music) !work" { keys.append(time { window.sendEvent(event(String(character), 0, [])); window.displayIfNeeded() }) }
    keys.sort()
    check("search keys: median \(Int(keys[keys.count / 2])) ms, slowest \(Int(keys.last!)) ms", keys.last! < 60)
    escape(); wait(0.2)
    var steps: [Double] = []
    for _ in 0..<60 { steps.append(time { workspace.selectNext(nil); window.displayIfNeeded() }) }
    steps.sort()
    check("stepping through notes: median \(Int(steps[30])) ms, slowest \(Int(steps.last!)) ms", steps.last! < 100)
    let longest = workspace.store.find("", order: .created).max { $0.text.count < $1.text.count }!
    workspace.focused.text.window?.makeFirstResponder(workspace.focused.text)
    workspace.textView(workspace.focused.text, openLink: longest.id ?? longest.title, beside: false)
    wait(0.2)
    var typing: [Double] = []
    for character in "typing in the longest note" { typing.append(time { window.sendEvent(event(String(character), 0, [])); window.displayIfNeeded() }) }
    typing.sort()
    check("typing in the longest note (\(longest.text.count) characters): median \(Int(typing[13])) ms, slowest \(Int(typing.last!)) ms", typing.last! < 33)
    let view = workspace.focused.text
    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))
    workspace.showVersions(nil); enter(); wait(0.1)
    var versions: [Double] = []
    for character in "typing a version" { versions.append(time { window.sendEvent(event(String(character), 0, [])); window.displayIfNeeded() }) }
    versions.sort()
    check("typing a version in the longest note: median \(Int(versions[8])) ms, slowest \(Int(versions.last!)) ms", versions.last! < 60)
    escape(); press("i", [.command, .shift]); wait(0.5)
    view.setSelectedRange(NSRange(location: Markdown.bodyStart(of: view.string) + 2, length: 0)); wait(0.2)
    var whole: [Double] = [] // with the drawing, which marks the version
    for character in "typing in a new version of it all" { whole.append(time { window.sendEvent(event(String(character), 0, [])); window.displayIfNeeded(); CATransaction.flush() }); wait(0.02) }
    whole.sort()
    check("typing in a new version of the whole longest note, beside the old one: median \(Int(whole[16])) ms, plain \(Int(typing[13])) ms", workspace.focused.side?.mode == .wording && whole[16] < typing[13] + 8)
    escape(); wait(0.1)
    if let at = CommandLine.arguments.firstIndex(of: "--show") {
        for (number, title) in CommandLine.arguments[(at + 1)...].enumerated() {
            workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.3)
            shoot("30-note-\(number)"); shoot("30-note-\(number)-light", dark: false)
        }
    }
    let searches = app.mainMenu!.items.first { $0.submenu?.title == "Searches" }?.submenu?.items ?? []
    check("The Archive's saved searches are in the menu", !searches.isEmpty)
    for item in searches {
        workspace.runSavedSearch(item)
        print("      \(item.title) [\(item.representedObject ?? "")]: \(workspace.list.notes.count) notes, key '\(item.keyEquivalent)' modifiers \(item.keyEquivalentModifierMask.rawValue)")
    }
    let again = time { workspace.reload() }
    check("checking the folder for changes: \(Int(again)) ms", again < 100)
    finish()
}

// --site <address>...: quotes a paragraph from real pages, in the made-up notes folder.
if let at = CommandLine.arguments.firstIndex(of: "--site") {
    for (number, address) in CommandLine.arguments[(at + 1)...].enumerated() {
        func js(_ script: String) -> Any? { var out: Any?, done = false; workspace.focused.web?.call(script) { out = $0; done = true }; let end = Date().addingTimeInterval(6); while !done, Date() < end { wait(0.05) }; return out }
        workspace.openPage(URL(string: address)!); wait(9)
        let picked = js("const p = [...document.querySelectorAll('p')].filter(p => p.innerText.length > 120 && p.checkVisibility())[1]; const r = document.createRange(); if (p) { p.scrollIntoView({block: 'center'}); r.selectNodeContents(p) } else { const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); let n; while ((n = w.nextNode()) && !(n.nodeValue.trim().length > 60 && n.parentElement.checkVisibility() && !n.parentElement.closest('script,style'))); if (!n) return ''; r.setStart(n, 0); let e = n; for (let i = 0; i < 6; i++) e = w.nextNode() || e; r.setEnd(e, e.nodeValue.length) } getSelection().removeAllRanges(); getSelection().addRange(r); return getSelection().toString()") as? String ?? ""
        workspace.quoteFromPage(nil); wait(1.5)
        let marks = (js("return offshoot.marked()") as? [String])?.count ?? -1
        check(address, !picked.isEmpty && workspace.focused.text.string.contains("> ") && marks > 0, "selected \(picked.count), marks \(marks)")
        print("      title: \(workspace.store.note(workspace.focused.file)?.title ?? "-")")
        shoot("42-site-\(number)", dark: false)
        // The window's own picture leaves out a scrolled page, which another process draws.
        var isDone = false
        workspace.focused.web?.web.takeSnapshot(with: nil) { image, _ in
            if let data = image?.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) { try? png.write(to: output.appendingPathComponent("43-page-\(number).png")) }
            isDone = true
        }
        let end = Date().addingTimeInterval(8); while !isDone, Date() < end { wait(0.05) }
    }
    finish()
}

// A web page beside its note, served from this Mac so that the check does not depend on a real site.
if CommandLine.arguments.contains("--web") {
    let site = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-site-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
    let filler = (1...60).map { "<p>Paragraph \($0) of the page says little.</p>" }.joined()
    try! """
    <html><head><title>Walking (slowly) - 127</title></head><body><p id=a>Walking is a <b>calm</b>,
       well-lit habit.</p>\(filler)<p id=b>The last passage is worth keeping.</p><a id=next href=run.html>Running</a><script>setTimeout(() => { const p = document.createElement('p'); p.textContent = 'This arrived late.'; document.body.append(p) }, 700)</script></body></html>
    """.write(to: site.appendingPathComponent("walk.html"), atomically: true, encoding: .utf8)
    try! "<html><head><title>Running</title></head><body><p>Running is faster.</p></body></html>".write(to: site.appendingPathComponent("run.html"), atomically: true, encoding: .utf8)
    let server = Process()
    server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    server.arguments = ["-m", "http.server", "8765", "--bind", "127.0.0.1", "--directory", site.path]
    server.standardError = FileHandle.nullDevice; server.standardOutput = FileHandle.nullDevice
    try! server.run(); wait(1.5)
    // A server left by a run that crashed keeps the port and answers with that run's files.
    guard server.isRunning else { check("the test website could start (is port 8765 in use?)", false); finish() }
    func until(_ seconds: Double = 8, _ test: () -> Bool) { let end = Date().addingTimeInterval(seconds); while !test(), Date() < end { wait(0.05) } }
    func js(_ script: String) -> Any? { var out: Any?, done = false; workspace.focused.web?.call(script) { out = $0; done = true }; until { done }; return out }
    var marked: [String] { (js("return offshoot.marked()") as? [String] ?? []).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") } }
    var text: String { workspace.focused.text.string }
    let address = "http://127.0.0.1:8765/walk.html"
    let before = workspace.store.count

    func isAlone() -> Bool { workspace.focused.isHidden && workspace.focused.web?.frame.width == workspace.strip.bounds.width }
    func loaded(_ title: String) { until { workspace.focused.web?.noteTitle == title && workspace.focused.web?.web.isLoading == false } }
    let earlier = workspace.focused.file
    press("o", [.command]); type(address); wait(0.1); enter()
    loaded("Walking (slowly)")
    check("a page opens alone", isAlone() && workspace.focused.web?.hasFocus == true && workspace.focused.file == earlier)
    shoot("39-web-alone", dark: false)
    press("d", [.command]); loaded("Walking (slowly)")
    check("Cmd-D on a page opens the same page beside it", workspace.strip.panes.count == 2 && workspace.focused === workspace.strip.panes[1] && workspace.focused.isHidden && workspace.focused.web?.noteTitle == "Walking (slowly)" && workspace.focused.web?.hasFocus == true)
    press("w", [.command]); wait(0.1)
    check("closing it leaves the first page and no extra note", isAlone() && workspace.focused.file == earlier && workspace.store.count == before, "\(workspace.strip.panes.count) panes, \(workspace.store.count) notes, before \(before)")
    workspace.window.makeFirstResponder(workspace.focused.web!.web)
    let trash = app.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.first { $0.action == #selector(Workspace.trashNote) }!
    check("the note out of sight cannot be deleted", !workspace.validateMenuItem(trash))
    press("w", [.command]); wait(0.1)
    check("Cmd-W on it returns to the earlier note", workspace.focused.web == nil && !workspace.focused.isHidden && workspace.focused.file == earlier && window.firstResponder === workspace.focused.text)
    press("o", [.command]); type(address); wait(0.1); enter(); loaded("Walking (slowly)")
    press("l", [.command]); type("Letters"); wait(0.1)
    check("searching from a page shows the note found in its place", !workspace.focused.isHidden && names == ["Letters"] && workspace.focused.web?.isHidden == true)
    escape(); wait(0.1)
    check("Escape goes back to the page alone", isAlone() && workspace.focused.web?.hasFocus == true && workspace.focused.file == earlier)
    _ = js("document.getElementById('next').click()"); loaded("Running")
    check("following a link keeps the page alone", isAlone())
    enter([.command]); wait(0.2)
    check("Cmd-Return opens a note about the page now showing", text.hasPrefix("# Running\n\nhttp://127.0.0.1:8765/run.html") && window.firstResponder === workspace.focused.text, text)
    press("h", [.option]); press("[", [.command]); loaded("Walking (slowly)")
    enter([.command]); wait(0.2)
    check("on another page it opens that page's note", text == "# Walking (slowly)\n\n\(address)\n\n\n\n#place/reading" && workspace.focused.web!.frame.maxX == workspace.focused.frame.minX, text)
    do { // The edge between a page and its note
        let strip = workspace.strip, web = workspace.focused.web!, start = web.frame.width
        for (type, x) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, start - 60), (.leftMouseDragged, start - 120), (.leftMouseUp, start - 120)] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: strip.convert(NSPoint(x: x, y: 300), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.03)
        }
        check("the edge between a page and its note can be dragged", web.frame.width == start - 120 && workspace.focused.frame.minX == start - 120 && workspace.focused.frame.maxX == strip.bounds.width, "\(web.frame) \(workspace.focused.frame)")
    }
    press("h", [.option]); wait(0.1)
    check("the page has the keyboard", workspace.focused.web?.hasFocus == true)
    check("no file is made until something is written", (try! FileManager.default.contentsOfDirectory(atPath: folder.path)).allSatisfy { !$0.hasPrefix("Walking") })
    _ = js("const r = document.createRange(); r.selectNodeContents(document.getElementById('a')); getSelection().removeAllRanges(); getSelection().addRange(r)")
    func kept() -> [Quote] { workspace.store.loose(in: workspace.focused.file) }
    enter([.command, .shift]); until { !kept().isEmpty }; wait(0.2)
    check("Shift-Cmd-Return keeps the selection with the note, out of its text", kept().map(\.text) == ["Walking is a calm, well-lit habit."] && kept().first?.url?.absoluteString == address && !text.contains("habit"), text)
    focusText(); type("My thought."); wait(0.8)
    check("typing goes under the address", text.hasPrefix("# Walking (slowly)\n\n\(address)\n\nMy thought."), text)
    check("the kept passage is marked in the page", marked == ["Walking is a calm, well-lit habit."], "\(marked)")
    shoot("40-web"); shoot("40-web-dark", dark: true)
    press("h", [.option]); wait(0.1)
    check("Option-H goes to the page", workspace.focused.web?.hasFocus == true)
    app.sendEvent(event("l", 37, .option)); wait(0.1)
    check("Option-L in the page goes to the note", window.firstResponder === workspace.focused.text)
    press("h", [.option]); wait(0.1)
    let unchanged = text
    press("f", [.command, .shift]); press("i", [.command]); wait(0.1)
    check("commands for the note do nothing while reading", text == unchanged)
    _ = js("const r = document.createRange(); r.selectNodeContents(document.getElementById('b')); getSelection().removeAllRanges(); getSelection().addRange(r)")
    func behind() -> Int { workspace.store.thoughts(in: workspace.focused.file).first?.thought?.behind.count ?? 0 }
    enter([.command, .shift]); until { behind() == 1 }; wait(0.3)
    check("with the caret on a line, the passage goes behind it", behind() == 1 && !text.contains("worth keeping"), text)
    check("both passages are marked", marked.count == 2, "\(marked)")
    focusText(); press("z", [.command]); wait(0.3)
    check("one undo removes the passage and its mark", behind() == 0 && marked.count == 1, "\(marked) \(text)")
    press("z", [.command, .shift]); wait(0.8)
    let saved = text
    press("h", [.option]); press("w", [.command]); wait(0.1)
    check("Cmd-W closes the page and keeps the note", workspace.focused.web == nil && text == saved)

    do { // A note about a page, started from a link
        let strip = workspace.strip, begin = workspace.store.note(workspace.focused.file)!.title, panes = strip.panes.count
        for name in ["post", "other"] { try "<html><head><title>The \(name) title</title></head><body><p>Words.</p></body></html>".write(to: site.appendingPathComponent(name + ".html"), atomically: true, encoding: .utf8) }
        let post = "http://127.0.0.1:8765/post.html", other = "http://127.0.0.1:8765/other.html"
        func paste(_ words: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(words, forType: .string); press("v", [.command]); wait(0.2) }
        func onDisk(_ name: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(name + ".offshoot"), encoding: .utf8) }
        func closeReading() { while strip.panes.count > panes { let p = strip.panes.last!; if let w = p.web { window.makeFirstResponder(w.web) } else { workspace.focus(p) }; wait(0.1); press("w", [.command]); wait(0.1) } }
        workspace.textView(workspace.focused.text, openLink: "Reading start", beside: false); wait(0.2)
        let source: PaneView = workspace.focused
        source.text.setSelectedRange(NSRange(location: (source.text.string as NSString).length, length: 0))
        type("See [[Andy's post]]"); paste(post)
        until { workspace.focused.web?.noteTitle == "The post title" }
        check("an address pasted on a link starts the note under the link's name", workspace.store.note(workspace.focused.file)?.title == "Andy's post" && text == "# Andy's post\n\n\(post)\n\n\n\n#place/reading", text)
        check("it is saved before anything is written", onDisk("Andy's post")?.contains(post) == true)
        check("the page opens beside it, and the first note stays with its link", strip.panes.count == panes + 1 && workspace.focused.web != nil && !source.isHidden && source.text.string.hasSuffix("See [[Andy's post]]"), source.text.string)
        shoot("46-reading-light", dark: false)
        closeReading(); workspace.focus(source)
        source.text.setSelectedRange(NSRange(location: (source.text.string as NSString).length, length: 0)); paste(other)
        check("another address on that link is pasted as text", source.text.string.hasSuffix("[[Andy's post]]\(other)") && strip.panes.count == panes, source.text.string)
        source.text.setSelectedRange((source.text.string as NSString).range(of: other))
        type(" and [["); paste(other); shoot("46-reading-list-light", dark: false); enter()
        until { workspace.store.titled("The other title") != nil }; wait(0.2)
        check("an address in the brackets takes the page's title", source.text.string.hasSuffix("[[Andy's post]] and [[The other title]]") && text == "# The other title\n\n\(other)\n\n\n\n#place/reading" && workspace.focused.web != nil, "\(source.text.string) | \(text)")
        check("no note is named after the address", workspace.store.find("", order: .created).allSatisfy { !$0.title.contains("127.0.0.1") })
        closeReading(); workspace.focus(source); let notes = workspace.store.count
        source.text.setSelectedRange(NSRange(location: (source.text.string as NSString).length, length: 0))
        type(" or [[That one]]"); paste(post)
        check("a page that has a note keeps that one", source.text.string.hasSuffix("or [[Andy's post]]") && workspace.store.count == notes && workspace.store.note(workspace.focused.file)?.title == "Andy's post", source.text.string)
        closeReading(); workspace.focus(source); workspace.textView(source.text, openLink: begin, beside: false); wait(0.2)
        check("the panes are as before the reading", strip.panes.count == panes, "\(strip.panes.count)")
    }
    do { // Opening a website from a note that is not about it
        let url = "http://127.0.0.1:8765/run.html"
        try "# Reading list\n\nTry [this](\(url)) soon.".write(to: folder.appendingPathComponent("Reading list.md"), atomically: true, encoding: .utf8)
        workspace.reload(); workspace.textView(workspace.focused.text, openLink: "Reading list", beside: false); wait(0.2)
        let list: PaneView = workspace.focused, panes = workspace.strip.panes.count
        list.text.setSelectedRange(NSRange(location: 0, length: 0))
        press("j", [.command, .control]); press("o", [.command, .shift])
        until { workspace.focused.web?.url.absoluteString == url }
        check("Shift-Cmd-O opens a website inside Offshoot, beside the note", workspace.focused.web?.url.absoluteString == url && workspace.strip.panes.count == panes + 1 && list.text.string.contains("Try [this]") && !list.isHidden, "\(workspace.strip.panes.count)")
        press("h", [.option]); wait(0.1)
        list.text.setSelectedRange(NSRange(location: (list.text.string as NSString).range(of: "is](").location, length: 0))
        press("o", [.command, .shift]); wait(0.3)
        check("the same website again goes to the page that is open", workspace.strip.panes.count == panes + 1 && workspace.focused.web != nil)
        press("w", [.command]); wait(0.2)
        check("closing it leaves the note", workspace.strip.panes.count == panes && text.contains("Try [this]"), "\(workspace.strip.panes.count) \(text)")
        func toLink() { workspace.focus(list); list.text.setSelectedRange(NSRange(location: (list.text.string as NSString).range(of: "is](").location, length: 0)) }
        toLink(); enter([.command]); until { workspace.focused.web?.url.absoluteString == url }
        check("Cmd-Return opens a website beside the note", workspace.focused.web?.url.absoluteString == url && workspace.strip.panes.count == panes + 1 && !list.isHidden)
        press("w", [.command]); wait(0.2)
        toLink(); enter([.command, .control]); until { workspace.focused.web?.url.absoluteString == url }
        check("Control-Cmd-Return opens it in this pane", workspace.focused === list && list.web?.url.absoluteString == url && list.isHidden && workspace.strip.panes.count == panes)
        press("w", [.command]); wait(0.2)
        check("closing it brings the note back", !list.isHidden && list.web == nil && text.contains("Try [this]"), text)
        workspace.goBack(nil); wait(0.2)
    }
    do { // A note in place of the page
        func title(_ pane: PaneView? = nil) -> String { workspace.store.note((pane ?? workspace.focused).file)!.title }
        func toPage() { window.makeFirstResponder(workspace.strip.panes.first { $0.web != nil }!.web!.web); wait(0.1) }
        func openRunning() { press("o", [.command]); type("http://127.0.0.1:8765/run.html"); wait(0.1); enter(); loaded("Running") }
        func shownTitles() -> [String] { workspace.strip.panes.filter { !$0.isHidden && $0.part == .body }.map { title($0) } }
        let start = title(), panes = workspace.strip.panes.count
        workspace.textView(workspace.focused.text, openLink: "Board games", beside: false); wait(0.1)
        openRunning()
        press("l", [.command]); wait(0.1)
        check("Cmd-L on a page starts with an empty search", workspace.bar.query.isEmpty && workspace.list.notes.count > 1 && workspace.focused.web?.isHidden == false)
        type("Letters"); wait(0.1)
        check("the note found shows in place of the page", title() == "Letters" && workspace.focused.web?.isHidden == true && workspace.focused.frame.width == workspace.strip.bounds.width, "\(workspace.focused.frame)")
        escape(); wait(0.1)
        check("Escape brings the page back", isAlone() && workspace.focused.web?.isHidden == false && workspace.focused.web?.hasFocus == true && title() == "Board games", title())
        press("l", [.command]); type("Letters"); wait(0.1); enter(); wait(0.2)
        check("Return replaces the page with the note", title() == "Letters" && workspace.focused.web == nil && !workspace.focused.isHidden && workspace.strip.panes.count == panes && window.firstResponder === workspace.focused.text, title())

        openRunning(); press("l", [.command]); type("Letters"); wait(0.1); enter([.command]); wait(0.2)
        check("Cmd-Return puts the note beside the page instead", title() == "Letters" && workspace.focused.web?.isHidden == false && !workspace.focused.isHidden && workspace.strip.panes.count == panes, "\(shownTitles())")
        let host: PaneView = workspace.focused, page = host.web!, pageFrame = page.frame, noteFrame = host.frame
        toPage(); press("l", [.command]); wait(0.1)
        check("nothing moves when the search starts", page.frame == pageFrame && host.frame.width == noteFrame.width && host.frame.minX == noteFrame.minX, "\(page.frame) \(host.frame)")
        type("Board"); wait(0.1)
        check("with a note beside it, only the page changes", shownTitles() == ["Board games", "Letters"] && page.isHidden && workspace.focused.frame == pageFrame && host.frame == noteFrame, "\(shownTitles()) \(workspace.focused.frame) \(pageFrame)")
        shoot("44-page-search-light", dark: false)
        escape(); wait(0.1)
        check("Escape puts the page back beside its note", host.web === page && !page.isHidden && page.frame == pageFrame && host.frame == noteFrame && page.hasFocus && workspace.focused === host && workspace.strip.panes.count == panes && title() == "Letters", "\(shownTitles()) \(page.frame)")
        press("l", [.command]); type("Board"); wait(0.1); window.makeFirstResponder(host.text); wait(0.1)
        check("clicking the note beside it also puts the page back", host.web === page && !page.isHidden && workspace.strip.panes.count == panes && workspace.focused === host)
        toPage(); press("l", [.command]); type(address); wait(0.1); enter(); loaded("Walking (slowly)")
        check("an address replaces the page and keeps the note", host.web?.noteTitle == "Walking (slowly)" && !host.isHidden && title(host) == "Letters" && workspace.strip.panes.count == panes, "\(shownTitles())")
        press("l", [.command]); type("Board"); wait(0.1); enter(); wait(0.2)
        check("Return replaces the page and keeps the note beside it", shownTitles() == ["Board games", "Letters"] && workspace.strip.panes.allSatisfy { $0.web == nil } && title() == "Board games" && window.firstResponder === workspace.focused.text && workspace.focused.frame == pageFrame, "\(shownTitles())")
        press("w", [.command]); wait(0.1)
        check("closing it leaves the other note", shownTitles() == ["Letters"] && workspace.strip.panes.count == panes, "\(shownTitles())")

        openRunning(); press("p", [.command]); wait(0.1)
        let choice = workspace.switcher?.list.choices[workspace.switcher!.list.index].title
        workspace.switcher?.list.onAccept?(); wait(0.2)
        check("Cmd-P replaces the page with a recent note", choice != nil && title() == choice && workspace.focused.web == nil && workspace.strip.panes.count == panes, "\(choice ?? "-") \(title())")
        openRunning(); press("1", [.command]); wait(0.1); toPage()
        workspace.list.onClick?(workspace.store.titled("Weekly plan")!, false); wait(0.2)
        check("clicking a note in the list replaces the page too", title() == "Weekly plan" && workspace.focused.web == nil && workspace.strip.panes.count == panes, title())
        workspace.textView(workspace.focused.text, openLink: start, beside: false); wait(0.2)
        check("the pane is as before", title() == start && workspace.strip.panes.count == panes && workspace.focused.web == nil, title())
    }
    do { // Cmd-P after a click on a page, with another pane in use before
        let strip = workspace.strip, start = workspace.store.note(workspace.focused.file)!.title
        func shown() -> [String] { strip.panes.filter { !$0.isHidden }.map { workspace.store.note($0.file)!.title } }
        func go(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
        func click(_ web: WebPane, _ y: CGFloat) {
            let at = web.convert(NSPoint(x: web.bounds.midX, y: y), to: nil), hit = window.contentView!.hitTest(window.contentView!.superview!.convert(at, from: nil))
            hit?.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.1)
        }
        func recent(_ title: String) { press("p", [.command]); type(title); wait(0.1); enter(); wait(0.2) }
        go("Letters"); let host: PaneView = workspace.focused
        press("d", [.command]); go("Weekly plan"); let other: PaneView = workspace.focused
        func open(_ address: String) -> WebPane { workspace.openPageBeside(URL(string: address)!, of: host); return host.web! }
        func closeFirst() { workspace.focus(strip.panes[0]); press("w", [.command]); wait(0.1) }

        var web = open("http://127.0.0.1:8765/run.html"); until { web.noteTitle == "Running" }
        workspace.focus(other); wait(0.1); click(web, 24)
        check("a click on the bar above a page goes to the page", web.hasFocus && workspace.focused === host)
        recent("Board games")
        check("Cmd-P then replaces that page and no other pane", shown() == ["Board games", "Letters", "Weekly plan"] && host.web == nil, "\(shown())")
        if shown().count == 3 { closeFirst() }
        workspace.focus(other); go("Weekly plan"); if host.web != nil { window.makeFirstResponder(host.web!.web); wait(0.1); press("w", [.command]); wait(0.1) }

        web = open("http://127.0.0.1:8765/run.html"); until { web.noteTitle == "Running" }
        window.makeFirstResponder(web.web); wait(0.1); web.load(URL(string: "http://127.0.0.1:1/x")!); until { !web.message.isHidden }; wait(0.1)
        check("a page that fails to load keeps the keyboard", web.hasFocus && workspace.focused === host)
        workspace.focus(other); wait(0.1); click(web, web.message.frame.midY)
        check("a click on its message goes to the page", web.hasFocus && workspace.focused === host)
        recent("Letters")
        check("Cmd-P replaces the page also with the note beside it", shown() == ["Letters", "Letters", "Weekly plan"] && host.web == nil, "\(shown())")
        if shown().count == 3 { closeFirst() }
        if host.web != nil { window.makeFirstResponder(host.web!.web); wait(0.1); press("w", [.command]); wait(0.1) }
        workspace.focus(other); press("w", [.command]); wait(0.1); workspace.focus(host); go(start)
        check("one pane is left after the clicks", strip.panes.count == 1 && shown() == [start], "\(shown())")
    }
    do { // A note in place of a page that has another pane above or below it
        let strip = workspace.strip, start = workspace.store.note(workspace.focused.file)!.title
        func go(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
        func frames(_ strip: PaneStrip) -> [NSRect] { strip.panes.flatMap { [$0.web?.frame, $0.isHidden ? nil : $0.frame].compactMap { $0 } } }
        for isBelow in [true, false] {
            let place = isBelow ? "below" : "above"
            go(isBelow ? "Weekly plan" : "Letters"); let top: PaneView = workspace.focused
            press("d", [.command, .shift]); go(isBelow ? "Letters" : "Weekly plan"); let low: PaneView = workspace.focused
            let host = isBelow ? low : top, other = isBelow ? top : low
            workspace.openPageBeside(URL(string: "http://127.0.0.1:8765/run.html")!, of: host); until { host.web?.noteTitle == "Running" }
            let pageFrame = host.web!.frame, noteFrame = host.frame, otherFrame = other.frame
            func toPage() { window.makeFirstResponder(host.web!.web); wait(0.1) }
            toPage(); press("l", [.command]); type("Board"); wait(0.1)
            check("a note found for a page \(place) another pane shows in the page's place", workspace.focused.frame == pageFrame && host.frame == noteFrame && other.frame == otherFrame, "\(workspace.focused.frame) \(pageFrame)")
            escape(); wait(0.1)
            check("Escape puts that page back", host.web?.frame == pageFrame && host.frame == noteFrame && other.frame == otherFrame && strip.panes.count == 2, "\(frames(strip))")
            toPage(); press("p", [.command]); type("Board games"); wait(0.1); enter(); wait(0.2)
            let new: PaneView = workspace.focused
            check("a note that replaces a page \(place) another pane keeps its row's height", new !== host && new.frame == pageFrame && host.frame == noteFrame && other.frame == otherFrame, "\(new.frame) \(pageFrame) \(host.frame) \(other.frame)")
            workspace.saveNow(); workspace.remember()
            let again = try! Workspace(folder: folder, defaults: defaults)
            again.window.setFrame(window.frame, display: false); again.window.contentView!.layoutSubtreeIfNeeded()
            check("that layout comes back after a restart", frames(again.strip) == frames(strip), "\(frames(again.strip)) \(frames(strip))")
            again.window.close()
            press("d", [.command, .shift]); wait(0.1)
            let under: PaneView = workspace.focused
            check("Shift-Cmd-D there splits only that note", strip.panes.count == 4 && under.frame.minX == pageFrame.minX && under.frame.width == pageFrame.width && new.frame.maxY == under.frame.minY && under.frame.maxY == pageFrame.maxY && host.frame == noteFrame, "\(frames(strip))")
            press("w", [.command]); wait(0.1)
            check("closing it gives the room back", new.frame == pageFrame && host.frame == noteFrame, "\(frames(strip))")
            workspace.focus(host); press("w", [.command]); wait(0.1)
            check("closing the note beside it gives it the whole row", strip.panes.count == 2 && new.frame.width == strip.bounds.width && new.frame.minY == pageFrame.minY && new.frame.height == pageFrame.height && other.frame == otherFrame, "\(frames(strip))")
            workspace.focus(new); press("w", [.command]); wait(0.1)
        }
        go(start); check("one pane is left after the rows", strip.panes.count == 1, "\(strip.panes.count)")
    }
    do { // The bar at the top of the pane in use
        let strip = workspace.strip, bar = strip.focusBar, start = workspace.store.note(workspace.focused.file)!.title
        func go(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
        func isAt(_ frame: NSRect) -> Bool { !bar.isHidden && bar.superview?.subviews.last === bar && bar.frame == NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: 3) }
        go("Letters"); let host: PaneView = workspace.focused
        check("one pane alone has no bar", bar.isHidden)
        press("d", [.command]); go("Weekly plan"); let right: PaneView = workspace.focused
        check("the bar is at the top of a new pane beside", isAt(right.frame), "\(bar.frame) \(right.frame)")
        workspace.focus(host); wait(0.1); check("and moves to the note gone to", isAt(host.frame), "\(bar.frame)")
        workspace.focus(right); press("d", [.command, .shift]); wait(0.1); let low: PaneView = workspace.focused
        check("in the bottom half it is at the top of that half", low.frame.minY > 0 && isAt(low.frame), "\(bar.frame) \(low.frame)")
        shoot("47-focus-low-light", dark: false); shoot("47-focus-low")
        workspace.openPageBeside(URL(string: "http://127.0.0.1:8765/run.html")!, of: host); until { host.web?.noteTitle == "Running" }
        window.makeFirstResponder(host.web!.web); wait(0.1)
        check("a page in use has the bar, and its note does not", isAt(host.web!.frame), "\(bar.frame) \(host.web!.frame)")
        shoot("47-focus-page-light", dark: false); shoot("47-focus-page")
        press("p", [.command]); wait(0.1); strip.needsLayout = true; strip.layoutSubtreeIfNeeded()
        check("the bar stays on the page while Cmd-P is open", isAt(host.web!.frame), "\(bar.frame)"); escape(); wait(0.1)
        press("l", [.command]); wait(0.1)
        check("and while a note is searched for in its place", workspace.focused !== host && isAt(workspace.focused.isHidden ? workspace.focused.web!.frame : workspace.focused.frame), "\(bar.frame)")
        type("Board"); wait(0.1); check("also once one is found", isAt(workspace.focused.frame), "\(bar.frame)"); escape(); wait(0.1)
        check("Escape leaves it on the page", isAt(host.web!.frame), "\(bar.frame)")
        press("l", [.option]); wait(0.1); check("Option-L moves it to the note", isAt(host.frame), "\(bar.frame) \(host.frame)")
        press("/", code: 44, [.option]); wait(0.1); let side: PaneView = workspace.focused
        check("the overflow has it too", side.part == .overflow && isAt(side.frame), "\(bar.frame) \(side.frame)")
        let at = strip.convert(NSPoint(x: host.frame.midX, y: host.frame.minY + 1), to: nil)
        check("clicks go through it", !(window.contentView!.hitTest(window.contentView!.superview!.convert(at, from: nil)) is FocusBar))
        press("/", code: 44, [.option]); wait(0.1)
        window.makeFirstResponder(host.web!.web); wait(0.1); press("w", [.command]); wait(0.1)
        for pane in [low, right] { workspace.focus(pane); press("w", [.command]); wait(0.1) }
        check("back to one pane, the bar is gone", strip.panes.count == 1 && bar.isHidden, "\(strip.panes.count)")
        go(start)
    }
    do { // Splitting a page or the note beside it
        func title() -> String { workspace.store.note(workspace.focused.file)!.title }
        let start = title(), strip = workspace.strip
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); wait(0.1)
        press("o", [.command]); type("http://127.0.0.1:8765/run.html"); wait(0.1); enter(); loaded("Running")
        press("l", [.command]); type("Letters"); wait(0.1); enter([.command]); wait(0.2)
        let host: PaneView = workspace.focused, page = host.web!, pageFrame = page.frame, noteFrame = host.frame, whole = strip.bounds.height
        press("d", [.command, .shift]); wait(0.1)
        let below: PaneView = workspace.focused
        check("Shift-Cmd-D from the note splits only the note's side", below !== host && page.frame == pageFrame && host.frame.minX == noteFrame.minX && host.frame.width == noteFrame.width && below.frame.minX == noteFrame.minX && below.frame.width == noteFrame.width
            && host.frame.minY == 0 && below.frame.minY == host.frame.maxY && below.frame.maxY == whole && abs(host.frame.height - below.frame.height) <= 1, "page \(page.frame) note \(host.frame) below \(below.frame)")
        press("o", [.command]); type("Board games"); enter(); wait(0.1)
        shoot("45-split-note-light", dark: false)
        press("d", [.command, .shift]); wait(0.1)
        check("a third goes under it on the same side", strip.panes.count == 3 && page.frame == pageFrame && strip.panes.allSatisfy { $0.frame.minX == noteFrame.minX && abs($0.frame.height - whole / 3) <= 1 }, "\(strip.panes.map(\.frame))")
        press("w", [.command]); wait(0.1)
        press("k", [.option, .shift]); wait(0.1)
        check("Option-Shift-K goes to the note above", workspace.focused === host || workspace.focused === strip.panes[0])
        press("h", [.option]); wait(0.1)
        check("and Option-H to the page", page.hasFocus && workspace.focused === host)
        press("l", [.command]); type("Weekly"); wait(0.1); escape(); wait(0.1)
        check("a search from the page that is given up changes nothing", host.web === page && page.frame == pageFrame && strip.panes.count == 2 && below.frame.maxY == whole && below.frame.minX == noteFrame.minX, "\(page.frame) \(strip.panes.map(\.frame))")
        press("d", [.command, .shift]); wait(0.2)
        let under: PaneView = workspace.focused
        check("from the page it splits only the page's side, on the same page", under.web != nil && under.isHidden && under.web!.url == page.url && page.frame.width == pageFrame.width && page.frame.minY == 0 && under.web!.frame.minX == pageFrame.minX && under.web!.frame.width == pageFrame.width
            && under.web!.frame.minY == page.frame.maxY && under.web!.frame.maxY == whole && host.frame.minX == noteFrame.minX && below.frame.maxY == whole, "page \(page.frame) under \(under.web?.frame ?? .zero) note \(host.frame) below \(below.frame)")
        shoot("45-split-both-light", dark: false)
        workspace.saveNow(); workspace.remember()
        let again = try! Workspace(folder: folder, defaults: defaults)
        again.window.setFrame(window.frame, display: false); again.window.contentView!.layoutSubtreeIfNeeded()
        func frames(_ strip: PaneStrip) -> [NSRect] { strip.panes.flatMap { [$0.web?.frame, $0.isHidden ? nil : $0.frame].compactMap { $0 } } }
        check("the layout comes back after a restart", frames(again.strip) == frames(strip), "\(frames(again.strip)) \(frames(strip))")
        again.window.close()
        do { // The edge between the note and the one under it
            let y = host.frame.maxY, x = host.frame.midX, old = host.frame.height
            for (type, y) in [(NSEvent.EventType.leftMouseDown, y), (.leftMouseDragged, y + 40), (.leftMouseDragged, y + 80), (.leftMouseUp, y + 80)] {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: strip.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05)
            }
            check("dragging the edge between two notes leaves the page alone", host.frame.height == old + 80 && below.frame.minY == host.frame.maxY && below.frame.maxY == whole && page.frame.width == pageFrame.width && page.frame.maxY == under.web!.frame.minY, "\(host.frame) \(below.frame) \(page.frame)")
        }
        window.makeFirstResponder(under.web!.web); wait(0.1); press("w", [.command]); wait(0.1)
        check("closing the lower page gives its room back", page.frame == pageFrame && strip.panes.count == 2, "\(page.frame) \(strip.panes.count)")
        window.makeFirstResponder(page.web); wait(0.1); press("w", [.command]); wait(0.1)
        check("closing the page leaves the notes above each other", host.web == nil && strip.panes.count == 2 && strip.panes.allSatisfy { $0.frame.width == strip.bounds.width } && below.frame.minY == host.frame.maxY, "\(strip.panes.map(\.frame))")
        workspace.focus(below); press("w", [.command]); wait(0.1)
        workspace.textView(workspace.focused.text, openLink: start, beside: false); wait(0.2)
        check("one pane is left", strip.panes.count == 1 && title() == start, "\(strip.panes.count) \(title())")
    }
    // Quotes in the text, as earlier versions of the app wrote them, still work.
    _ = try! workspace.store.update(workspace.focused.file, text: text + "\n\n" + ["Walking is a calm, well-lit habit.", "The last passage is worth keeping."].map { WebPage.quote($0, title: "Walking (slowly)", url: URL(string: address)!) }.joined(separator: "\n\n")); workspace.saveNow(); workspace.reload(); wait(0.2)
    let link = (text as NSString).range(of: "#:~:text=The").location
    check("the name in a quote's link opens it too", workspace.focused.text.webLink(at: (text as NSString).range(of: "[Walking").location + 2)?.absoluteString.contains(":~:text=") == true)
    if let url = workspace.focused.text.webLink(at: link) { workspace.textView(workspace.focused.text, openWeb: url) } else { check("the link in a quote is found", false) }
    until { (js("return scrollY") as? Double ?? 0) > 300 }
    check("a quote's link opens the page at the passage", (js("return scrollY") as? Double ?? 0) > 300 && workspace.focused.web != nil, "\(js("return scrollY") ?? "-")")
    until { marked.count == 2 }
    check("reopening the page shows its marks", marked.count == 2, "\(marked)")
    if let url = workspace.focused.text.webLink(at: (text as NSString).range(of: "#:~:text=Walking").location) { workspace.textView(workspace.focused.text, openWeb: url) }
    until { (js("return scrollY") as? Double ?? 999) < 50 }
    check("another quote's link moves within the open page", (js("return scrollY") as? Double ?? 999) < 50, "\(js("return scrollY") ?? "-")")

    workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); wait(0.2)
    press("o", [.command]); type(address + "#top"); wait(0.1); enter(); wait(0.5)
    check("a page that has a note still opens alone, with its quotes marked", isAlone() && { until { marked.count == 2 }; return marked.count == 2 }(), "\(marked)")
    enter([.command]); wait(0.2)
    check("the same address brings back the same note", text.hasPrefix(saved), text)
    workspace.saveNow()
    let late = workspace.focused.file
    _ = try! workspace.store.update(late, text: text + "\n\n" + WebPage.quote("This arrived late.", title: "Walking", url: URL(string: address)!)); workspace.saveNow(); workspace.reload()
    workspace.focused.web?.load(URL(string: address)!)
    wait(0.3); until { marked.count == 3 }
    check("text that loads later is marked too", marked.count == 3, "\(marked)")

    workspace.saveNow(); workspace.close(); wait(0.2)
    workspace = try! Workspace(folder: folder, defaults: defaults); app.mainMenu = AppMenu.make(for: workspace)
    window.setFrameOrigin(NSPoint(x: -4000, y: 0)); window.orderFrontRegardless()
    until { marked.count == 3 }
    check("the page and note come back after a restart", workspace.focused.web?.url.absoluteString.hasPrefix(address) == true && marked.count == 3, "\(marked)")
    check("one note was made in all, besides the reading list and the three of the reading started from a link", workspace.store.count == before + 5, "\(workspace.store.count - before)")
    window.makeFirstResponder(workspace.focused.text); press("w", [.command]); wait(0.1)
    press("o", [.command]); type("http://127.0.0.1:1/none"); enter(); wait(1.5)
    shoot("41-web-failed")
    check("a page that fails says so", workspace.focused.web?.message.isHidden == false, workspace.focused.web?.message.stringValue ?? "-")
    let shownText = workspace.focused.text
    check("the address typed is not left highlighted", (0..<(text as NSString).length).allSatisfy { shownText.layoutManager!.temporaryAttribute(.backgroundColor, atCharacterIndex: $0, effectiveRange: nil) == nil })
    press("w", [.command]); wait(0.1)
    press("o", [.command]); type("http://127.0.0.1:8765/run.html"); enter(); loaded("Running")
    let reopened = try! Workspace(folder: folder, defaults: defaults)
    check("a page alone is still alone after a restart", reopened.focused.isHidden && reopened.focused.web != nil)
    reopened.window.close()
    _ = js("const r = document.createRange(); r.selectNodeContents(document.querySelector('p')); getSelection().removeAllRanges(); getSelection().addRange(r)")
    // The note before this one can have passages too, so the wait is for the new note.
    enter([.command, .shift]); until { text.hasPrefix("# Running\n") && !kept().isEmpty }
    check("keeping a passage from a page alone opens its note", text.hasPrefix("# Running\n") && kept().map(\.text) == ["Running is faster."] && !workspace.focused.isHidden, text)
    server.terminate(); try? FileManager.default.removeItem(at: site)
    finish()
}

/// Changes that do not come from typing in this window must reach its list and panes.
func checkOutside() {
    func put(_ name: String, _ words: String) { try! words.write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
    func listed() -> [String] { workspace.list.notes.map(\.title) }
    workspace.bar.query = ""; workspace.refreshList(); wait(1) // a search would leave the new notes out
    put("Outside one", "# Outside one\n\nNew."); wait(1.5)
    check("a note added outside is listed", listed().contains("Outside one"), "\(listed())")
    let mine = workspace.focused.file, path = folder.appendingPathComponent(mine)
    let before = try! String(contentsOf: path, encoding: .utf8)
    try! (before + "\nAdded outside.").write(to: path, atomically: true, encoding: .utf8); wait(1.5)
    check("an outside edit of the open note shows", workspace.focused.text.string.contains("Added outside."))
    try! FileManager.default.removeItem(at: folder.appendingPathComponent("Outside one.md")); wait(1.5)
    check("a note deleted outside leaves the list", !listed().contains("Outside one"))
    put("Linked late", "# Linked late\n\nNew.")
    workspace.open(URL(string: "offshoot://note/Linked%20late")!); wait(1.5)
    check("a note opened by a link right after it arrives is listed", listed().contains("Linked late"), "open: \(workspace.focused.file) list: \(listed())")
    put("Search late", "# Search late\n\nNew."); workspace.store.reload(keeping: [workspace.focused.file]); wait(1.5)
    check("a note already read by a link lookup is listed", listed().contains("Search late"), "\(listed())")
    let open = workspace.focused.file, at = folder.appendingPathComponent(open)
    _ = try! workspace.store.update(open, text: workspace.focused.text.string + "\n\nMine.")
    try! "# Theirs".write(to: at, atomically: true, encoding: .utf8); workspace.saveNow(); wait(1.5)
    check("the other version kept in a conflict is listed", listed().contains { $0.contains("other version") }, "\(listed())")
    if let sheet = window.attachedSheet { window.endSheet(sheet) }
    workspace.textView(workspace.focused.text, openLink: "Made by a link", beside: true); wait(1.5)
    check("a note made by following a link is listed", listed().contains("Made by a link"), "\(listed())")
    put("Points there", "# Points there\n\n[[Made by a link]]"); wait(1.5)
    let target: PaneView = workspace.focused
    func says(_ words: String) -> Bool { views(in: target).contains { ($0 as? NSButton).map { !$0.isHidden && $0.title == words } ?? false } }
    check("a link added outside is counted", says("1 note links here"))
    workspace.splitBeside(nil); workspace.textView(workspace.focused.text, openLink: "Points there", beside: false); wait(0.3)
    workspace.trashNote(nil); wait(1.5)
    check("a link in a note moved to the Trash is no longer counted", !says("1 note links here"))
}
if CommandLine.arguments.contains("--outside") { checkOutside(); finish() }

// Clicks at every height of a pane, in a long note and a short one, scrolled and not.
if CommandLine.arguments.contains("--clicks") {
    let long = "# Long\n\n" + (1...120).map { "Line number \($0) has some words in it." }.joined(separator: "\n")
    try! long.write(to: folder.appendingPathComponent("Long.md"), atomically: true, encoding: .utf8)
    try! "# Short\n\nOnly one line.".write(to: folder.appendingPathComponent("Short.md"), atomically: true, encoding: .utf8)
    workspace.reload()
    func clicks(_ place: String) {
        let view = workspace.focused.text, scroll = view.enclosingScrollView!
        var missed: [Int] = [], wrong: [Int] = []
        for y in stride(from: 6, to: scroll.frame.height - 6, by: 12) {
            let point = scroll.convert(NSPoint(x: view.textContainerInset.width + 60, y: scroll.isFlipped ? y : scroll.frame.height - y), to: nil)
            let hit = window.contentView!.hitTest(window.contentView!.superview!.convert(point, from: nil))
            if hit !== view { missed.append(Int(y)); continue }
            let below = view.convert(point, from: nil).y - view.textContainerOrigin.y > view.layoutManager!.usedRect(for: view.textContainer!).maxY
            let want = below ? Place.writingEnd(of: view.string) : view.characterIndexForInsertion(at: view.convert(point, from: nil))
            view.setSelectedRange(NSRange(location: 0, length: 0))
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            app.postEvent(mouse(.leftMouseUp), atStart: false)
            hit?.mouseDown(with: mouse(.leftMouseDown)) // a window in the background uses up its first click
            while app.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) != nil {} // a click on a tag leaves it
            if MarkdownStyle.tag(at: want, in: view.string) != nil, abs(view.convert(point, from: nil).y - view.convert(window.convertFromScreen(view.firstRect(forCharacterRange: NSRange(location: want, length: 0), actualRange: nil)), from: nil).midY) < 12 { continue } // it opens what the tag stands for
            if view.selectedRange().location != want { wrong.append(Int(y)); if wrong.count < 3 { print("   at \(Int(y)): caret \(view.selectedRange()) expected \(want)") } }
        }
        check("clicks work at every height \(place)", missed.isEmpty && wrong.isEmpty, "pane height \(Int(scroll.frame.height)), not reaching the text at \(missed.first ?? -1)...\(missed.last ?? -1) (\(missed.count)), wrong place \(wrong)")
    }
    workspace.textView(workspace.focused.text, openLink: "Long", beside: false); wait(0.2); clicks("at the top of a long note")
    workspace.focused.scrollOffset = 600; wait(0.1); clicks("in the middle of a long note")
    workspace.focused.scrollOffset = 100_000; wait(0.1); clicks("at the end of a long note")
    workspace.textView(workspace.focused.text, openLink: "Short", beside: false); wait(0.2); clicks("in a short note")
    workspace.textView(workspace.focused.text, openLink: "Long", beside: false); wait(0.2)
    func checkRoom(_ place: String) {
        let view = workspace.focused.text, clip = view.enclosingScrollView!.contentView.bounds.height
        view.layoutManager!.ensureLayout(for: view.textContainer!)
        let room = view.frame.height - view.layoutManager!.usedRect(for: view.textContainer!).height
        check("space below the last line \(place)", abs(room - clip * 0.4) < 40, "\(room) of \(clip)")
    }
    checkRoom("in a long note")
    workspace.focused.text.setSelectedRange(NSRange(location: (workspace.focused.text.string as NSString).length, length: 0))
    for _ in 0..<40 { enter() }
    type("The end."); wait(0.1); checkRoom("after typing 40 lines")
    let view = workspace.focused.text
    let caret = view.convert(window.convertFromScreen(view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)), from: nil)
    check("the caret stays in sight while typing at the end", view.visibleRect.intersects(caret), "\(caret) \(view.visibleRect)")
    window.setContentSize(NSSize(width: 1100, height: 600)); wait(0.3); checkRoom("in a smaller window"); clicks("in a smaller window")
    window.setContentSize(NSSize(width: 1440, height: 1000)); wait(0.3); checkRoom("in a taller window"); clicks("in a taller window")
    workspace.textView(workspace.focused.text, openLink: "Fresh", beside: true); workspace.move([workspace.focused.file], to: .ideas); wait(0.3); clicks("in a second pane")
    do { // Below a note that ends with its place
        let view = workspace.focused.text, scroll = view.enclosingScrollView!, point = scroll.convert(NSPoint(x: view.textContainerInset.width + 60, y: 400), to: nil)
        func mouse(_ type: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        app.postEvent(mouse(.leftMouseUp), atStart: false)
        view.mouseDown(with: mouse(.leftMouseDown)); type("words"); wait(0.1)
        check("writing after a click below an idea goes above its tag", view.string.hasSuffix("words\n\n#place/ideas") && workspace.store.note(workspace.focused.file)?.place == .ideas, view.string.debugDescription)
    }
    finish()
}

// Edits at random places, compared after every key with a plain Mac text view given the same keys.
if CommandLine.arguments.contains("--editing") {
    let body = "---\ntags: #one\n---\n\n# Lists\n\nFirst **line** here, with *some* words and a [[link]].\nSecond line.\n\nA new paragraph 👍 with é.\n\n## Heading\n\nLast line."
    try! ("I {=*like|adore=} it.\n\n" + body).write(to: folder.appendingPathComponent("Edits.offshoot"), atomically: true, encoding: .utf8)
    workspace.reload()
    workspace.textView(workspace.focused.text, openLink: "Edits", beside: false)
    let view = workspace.focused.text
    let plain = NSTextView(usingTextLayoutManager: false)
    plain.frame = view.frame; plain.isRichText = false; plain.string = view.string; plain.setSelectedRange(view.selectedRange())
    for each in [view, plain] {
        each.isAutomaticSpellingCorrectionEnabled = false; each.isAutomaticTextReplacementEnabled = false; each.isContinuousSpellCheckingEnabled = false
        each.smartInsertDeleteEnabled = false
    }
    // `--seed <number>` repeats an earlier run.
    let start = CommandLine.arguments.firstIndex(of: "--seed").flatMap { UInt64(CommandLine.arguments[$0 + 1]) } ?? UInt64(ProcessInfo.processInfo.systemUptime * 1000)
    var seed = start
    func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    let commands: [(String, Selector)] = [("left", #selector(NSResponder.moveLeft)), ("right", #selector(NSResponder.moveRight)), ("delete", #selector(NSResponder.deleteBackward)),
        ("forward delete", #selector(NSResponder.deleteForward)), ("delete word", #selector(NSResponder.deleteWordBackward)), ("return", #selector(NSResponder.insertNewline)),
        ("line start", #selector(NSResponder.moveToBeginningOfParagraph)), ("line end", #selector(NSResponder.moveToEndOfParagraph)), ("select right", #selector(NSResponder.moveWordRightAndModifySelection)),
        ("delete to line start", #selector(NSResponder.deleteToBeginningOfParagraph)), ("transpose", #selector(NSResponder.transpose))]
    var wrong = 0
    for round in 0..<6000 where wrong < 5 {
        var what = ""
        let before = String(decoding: Array(view.string.utf16), as: UTF16.self), caret = view.selectedRange()
        switch before.isEmpty ? 9 : random(10) {
        case 0:
            let place = (view.string as NSString).rangeOfComposedCharacterSequence(at: random(max(1, (view.string as NSString).length))).location
            let range = random(3) == 0 ? (view.string as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: place, length: min(random(20), (view.string as NSString).length - place))) : NSRange(location: place, length: 0)
            for each in [view, plain] { each.setSelectedRange(range) }
            what = "click"
        case 1...3:
            let (name, command) = commands[random(commands.count)]
            for each in [view, plain] { each.doCommand(by: command) }
            what = name
        case 4 where random(3) == 0: // an accent typed with two keys
            for each in [view, plain] {
                each.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                each.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            what = "accent"
        default:
            let key = ["a", "s", "d", " ", "*", "#", "`", "_", "]", "👍", "~", "words "][random(12)]
            for each in [view, plain] { each.insertText(key, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            what = "typing \(key)"
        }
        let stored = workspace.store.note(workspace.focused.file)!.text
        // Text that looks like a list has rules of its own, which have their own tests.
        if what == "return", view.string != plain.string, Lists.newline(in: before, selection: caret) != nil { plain.string = view.string; plain.setSelectedRange(view.selectedRange()) }
        // So has Return in an unfinished `[[`, which takes the note suggested.
        if what == "return", view.string != plain.string, caret.length == 0, Links.unfinished(caret: caret.location, in: before) != nil,
           (view.string as NSString).substring(to: view.selectedRange().location).hasSuffix("]]") { plain.string = view.string; plain.setSelectedRange(view.selectedRange()) }
        // And Return in an unfinished tag, which takes a tag suggested. The text must be exactly what one of them gives.
        if what == "return", view.string != plain.string, caret.length == 0, let tag = Tag.unfinished(caret: caret.location, in: before),
           workspace.store.tagSuggestions(for: tag.query, excluding: workspace.focused.file).contains(where: { suggested in
               view.string == (before as NSString).replacingCharacters(in: tag.range, with: suggested.tag)
                   || suggested.tag.hasPrefix("#topic/") && view.string == Topic.completed(String(suggested.tag.dropFirst(7)), at: tag.range, in: before)?.text
           }) { plain.string = view.string; plain.setSelectedRange(view.selectedRange()) }
        if view.string != plain.string || view.selectedRange() != plain.selectedRange() || stored != view.string {
            wrong += 1
            let b = before as NSString, v = view.string as NSString
            print("   before", b.substring(with: b.lineRange(for: NSRange(location: caret.location, length: 0))).debugDescription, "caret in line", caret.location - b.lineRange(for: NSRange(location: caret.location, length: 0)).location,
                  "rule", Lists.newline(in: before, selection: caret).map { "\($0)" } ?? "none", "after", v.substring(with: NSRange(location: max(0, caret.location - 12), length: min(v.length - max(0, caret.location - 12), 30))).debugDescription)
            print("round \(round) \(what) at \(caret): ours \(view.selectedRange()) plain \(plain.selectedRange()) same text \(view.string == plain.string) stored \(stored == view.string)")
            plain.string = view.string; plain.setSelectedRange(view.selectedRange())
        }
        if round % 50 == 0 { wait(0.005) }
    }
    check("6,000 random edits match a plain Mac text view", wrong == 0, "seed \(start)")
    let end = view.string
    for _ in 0..<3000 where workspace.store.canUndo(workspace.focused.file) { view.undo(nil) }
    for _ in 0..<3000 where workspace.store.canRedo(workspace.focused.file) { view.redo(nil) }
    check("undoing and redoing all of it gives the same text", view.string == end)

    let list = "# Lists\n\nFirst line here.\n\n1. One\n    - nested\n2. Two\n3. Three\n\nLast."
    try! list.write(to: folder.appendingPathComponent("Lists.md"), atomically: true, encoding: .utf8)
    workspace.reload(); workspace.textView(workspace.focused.text, openLink: "Lists", beside: false)
    func put(after words: String) { view.setSelectedRange(NSRange(location: NSMaxRange((view.string as NSString).range(of: words)), length: 0)) }
    put(after: "First"); type("asd"); put(after: "nested"); enter(); type("new one")
    check("typing in the middle and Return in a nested list", view.string == "# Lists\n\nFirstasd line here.\n\n1. One\n    - nested\n    - new one\n2. Two\n3. Three\n\nLast.", view.string)
    enter(); enter(); type("Between"); wait(0.1)
    check("Return twice goes on with the numbered list", view.string.contains("    - new one\n2. Between\n3. Two\n4. Three\n\nLast."), view.string)
    press("\t", code: 48); wait(0.1)
    check("Tab nests an item", view.string.contains("    - new one\n    - Between\n2. Two\n3. Three"), view.string)
    view.undo(nil); wait(0.1)
    check("one undo takes back Tab and its renumbering", view.string.contains("2. Between\n3. Two\n4. Three"), view.string)
    do { // Deleting lines, with keys and with Cut
        let whole = view.string, ns = whole as NSString
        func select(from: String, to: String) { let a = ns.range(of: from).location; view.setSelectedRange(NSRange(location: a, length: ns.range(of: to).location - a)) }
        select(from: "2. Between", to: "3. Two"); view.deleteBackward(nil); wait(0.1)
        let shorter = whole.replacingOccurrences(of: "2. Between\n3. Two\n4. Three", with: "2. Two\n3. Three")
        check("deleting a line renumbers the ones after it", view.string == shorter && workspace.store.note(workspace.focused.file)!.text == shorter, view.string)
        check("the caret is where the line was", view.selectedRange() == NSRange(location: ns.range(of: "2. Between").location, length: 0), "\(view.selectedRange())")
        view.undo(nil); wait(0.1); check("one undo brings back the line and the numbers", view.string == whole, view.string)
        view.redo(nil); wait(0.1); check("and redo does both again", view.string == shorter, view.string)
        view.undo(nil); wait(0.1)
        select(from: "2. Between", to: "3. Two"); view.cut(nil); wait(0.1); check("Cut does the same", view.string == shorter, view.string)
        view.undo(nil); wait(0.1)
        put(after: "2. Between"); for _ in 0..<11 { view.deleteBackward(nil) }; wait(0.1)
        check("so does the Delete key held down over the line", view.string == shorter, view.string)
        for _ in 0..<20 where view.string != whole { view.undo(nil) }; wait(0.1)
        check("undo brings all of it back", view.string == whole, view.string)
    }
    let advance = ("m" as NSString).size(withAttributes: [.font: Theme.font(view.style.size)]).width
    for (words, columns) in [("One", 3), ("nested", 6), ("Two", 3)] {
        let style = view.textStorage!.attribute(.paragraphStyle, at: (view.string as NSString).range(of: words).location, effectiveRange: nil) as! NSParagraphStyle
        check("wrapped lines of “\(words)” line up with its text", abs(style.headIndent - CGFloat(columns) * advance) < 1, "\(style.headIndent) \(advance)")
    }
    shoot("20-lists")
    /// The distance between the tops of the lines that hold two words.
    func gap(_ first: String, _ second: String) -> Int {
        func top(_ words: String) -> CGFloat { view.firstRect(forCharacterRange: (view.string as NSString).range(of: words), actualRange: nil).maxY }
        return Int(round(top(first) - top(second)))
    }
    // From the picture Manan sent: headings, items, nested items and wrapped lines, with no blank lines between them.
    let spaced = "# Spaced\n## A product spec\n### Problem\n-   Getting started\n-   AI helps turn it into a short list as you speak, and this item is long enough to go on with a second line here\n    -   nested item\n1. numbered\n### Solution\nPlain one.\nPlain two.\n\nThe end."
    try! spaced.write(to: folder.appendingPathComponent("Spaced.md"), atomically: true, encoding: .utf8)
    workspace.reload(); workspace.textView(workspace.focused.text, openLink: "Spaced", beside: false); wait(0.2)
    let words = ["Spaced", "A product", "Problem", "Getting", "AI helps", "second line", "nested", "numbered", "Solution", "Plain one", "Plain two"]
    let gaps = zip(words, words.dropFirst()).map { gap($0, $1) }
    check("every line is the same distance from the next: headings, items and wrapped lines", gaps.allSatisfy { $0 == 23 }, "\(gaps)")
    check("a blank line is exactly one line", gap("Plain two", "The end") == 46, "\(gap("Plain two", "The end"))")
    var sizes: Set<CGFloat> = []
    view.textStorage!.enumerateAttribute(.font, in: NSRange(location: 0, length: view.textStorage!.length)) { font, _, _ in if let font = font as? NSFont { sizes.insert(font.pointSize) } }
    check("headings are as large as the text", sizes == [14], "\(sizes)")
    shoot("21-list-spacing")
    finish()
}

var names: [String] { workspace.strip.panes.map { workspace.store.note($0.file)?.title ?? "?" } }
var text: String { workspace.focused.text.string }
var shown: [String] { workspace.list.notes.map(\.title) }
func disk(_ name: String) -> String? {
    ["md", "offshoot"].lazy.compactMap { try? String(contentsOf: folder.appendingPathComponent(name + "." + $0), encoding: .utf8) }.first
}
func checkCaret(_ place: String) {
    guard front else { return }
    let count = views(in: window.contentView!).filter { ($0 as? NSTextInsertionIndicator).map { $0.displayMode != .hidden && !$0.isHiddenOrHasHiddenAncestor } ?? false }.count
    check("exactly one cursor \(place)", count == 1, "\(count)")
}
func checkFit(_ place: String) {
    for pane in workspace.strip.panes {
        let clip = pane.text.enclosingScrollView!.contentView.bounds
        check("text fits its pane \(place)", abs(pane.text.frame.width - clip.width) < 1 && clip.minX == 0
            && pane.text.textContainer!.size.width <= clip.width - 2 * Theme.minMargin + 1, "\(pane.text.frame) \(clip)")
    }
}
func shoot(_ name: String, dark: Bool = true) {
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    wait(0.3)
    let view = window.contentView!
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    try! image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
}

wait(front ? 1.2 : 0.3)
func checkRecent() {
    let first = workspace.store.note(workspace.focused.file)!.title, panes = workspace.strip.panes.count
    func go(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
    func now() -> String { workspace.store.note(workspace.focused.file)!.title }
    /// Sends an event as macOS does, so that the app knows which event it is handling.
    func real(_ event: NSEvent) {
        app.postEvent(event, atStart: true)
        while let next = app.nextEvent(matching: [.keyDown, .flagsChanged], until: Date(), inMode: .default, dequeue: true) {
            if next.type == .keyDown, window.performKeyEquivalent(with: next) || app.mainMenu!.performKeyEquivalent(with: next) { continue }
            window.sendEvent(next)
        }
    }
    func flags(_ modifiers: NSEvent.ModifierFlags) {
        real(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!)
    }
    func p(_ modifiers: NSEvent.ModifierFlags = .command) { real(event("p", 35, modifiers)) }
    go("Letters"); go("Board games"); go("Weekly plan")
    /// Presses P once, lets go, and opens the note selected.
    func back() { p(); flags([]); enter(); wait(0.05) }
    func shown() -> [String] { workspace.switcher?.list.choices.map(\.title) ?? [] }
    p(); flags([]); wait(0.05)
    check("Cmd-P stays open after Cmd is let go", workspace.switcher != nil && now() == "Weekly plan" && shown().prefix(3) == ["Weekly plan", "Board games", "Letters"] && workspace.switcher?.list.index == 1, "\(shown())")
    shoot("68-recent-light", dark: false); shoot("68-recent")
    enter(); wait(0.05)
    check("Return goes to the note before", now() == "Board games" && workspace.switcher == nil && window.firstResponder === workspace.focused.text, now())
    back(); check("and again to the first one", now() == "Weekly plan", now())
    p(); p(); check("holding Cmd and pressing P steps", workspace.switcher?.list.index == 2, "\(workspace.switcher?.list.index ?? -1)")
    p([.command, .shift]); check("Shift-Cmd-P steps back", workspace.switcher?.list.index == 1 && workspace.palette == nil)
    p(); flags([]); wait(0.05)
    check("letting go after stepping opens the one selected", now() == "Letters" && workspace.switcher == nil, now())
    p(); p(); real(event("\u{1B}", 53, .command)); flags([]); wait(0.05)
    check("Escape changes nothing", now() == "Letters" && workspace.switcher == nil && window.firstResponder === workspace.focused.text, now())
    let before = text
    p(); flags([]); type("board"); wait(0.05)
    check("typing searches all notes, titles first", shown().first == "Board games" && workspace.switcher?.list.index == 0 && text == before, "\(shown())")
    shoot("68-recent-search-light", dark: false)
    enter(); wait(0.05)
    check("Return opens the note found", now() == "Board games" && workspace.switcher == nil && window.firstResponder === workspace.focused.text, now())
    p(); flags([]); type("reach me"); wait(0.05)
    check("words inside a note find it", Set(shown()) == ["Long showers", "Why running calms me"], "\(shown())")
    workspace.switcher?.field.stringValue = "zzzz"; workspace.switcher?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); enter(); wait(0.05)
    check("nothing found opens and creates nothing", workspace.switcher != nil && shown().isEmpty && now() == "Board games")
    escape(); wait(0.05)
    check("Escape closes the search", workspace.switcher == nil && now() == "Board games" && window.firstResponder === workspace.focused.text, now())
    p(); flags([]); p(); flags([]); wait(0.05)
    check("once Cmd was let go, P steps and stays open", workspace.switcher?.list.index == 2, "\(workspace.switcher?.list.index ?? -1)")
    press("p", [.command, .shift]); wait(0.05)
    check("and Shift-Cmd-P opens the commands", workspace.switcher == nil && workspace.palette != nil)
    escape(); wait(0.05); go("Weekly plan"); go("Letters")
    p(); wait(0.2)
    check("notes only stepped past are left out", workspace.switcher?.list.choices.map(\.title).prefix(3) == ["Letters", "Weekly plan", "Board games"], "\(workspace.switcher?.list.choices ?? [])")
    real(event("n", 45, .command)); flags([]); wait(0.1)
    check("another shortcut closes the list and runs", workspace.switcher == nil && workspace.store.note(workspace.focused.file)?.isEmptyDraft == true)
    back()
    check("it leads back from a new note", now() == "Letters", now())
    press("l", [.command]); type("Board"); wait(0.1); back()
    check("from the search it goes to the last note visited, not the one only shown by the search", now() == "Letters" && window.firstResponder === workspace.focused.text, now())
    go("Weekly plan"); press("d", [.command]); go("Letters"); back()
    check("a note open in another pane is gone to there", now() == "Weekly plan" && workspace.strip.panes.count == panes + 1 && workspace.strip.panes.filter { $0.file == workspace.focused.file }.count == 1, now())
    back(); press("w", [.command]); wait(0.1)
    check("the notes are remembered for the next launch", defaults.stringArray(forKey: "recentNotes")?.isEmpty == false)
    go(first); press("1", [.command]); wait(0.1); focusText()
    check("the panes are as before", workspace.strip.panes.count == panes && now() == first, now())
}
/// Clicks on the number of notes that link to a note, with the keyboard elsewhere.
func checkBacklinkClicks() {
    let strip = workspace.strip, start = workspace.store.note(workspace.focused.file)!.title, panes = strip.panes.count
    func go(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
    func click(_ pane: PaneView) { views(in: pane).compactMap { $0 as? NSButton }.first { $0.toolTip?.hasPrefix("List the notes that link here") == true && !$0.isHidden }?.performClick(nil); wait(0.1) }
    func isListed() -> Bool { !workspace.list.isHidden && workspace.bar.query == "[[Long showers]]" && workspace.list.notes.first?.title == "Long showers" && workspace.list.notes.count > 1 }
    go("Long showers")
    let target: PaneView = workspace.focused
    press("d", [.command]); go("Letters")
    let other: PaneView = workspace.focused
    click(target)
    check("one click on the links of a note in another pane lists them", isListed() && workspace.focused === target, workspace.bar.query)
    click(target)
    check("clicking again keeps them listed", isListed(), workspace.bar.query)
    escape(); wait(0.1)
    check("Escape lists all notes again", workspace.bar.query.isEmpty && workspace.list.notes.count > 3 && window.firstResponder === target.text, workspace.bar.query)
    click(target)
    check("and a click after that lists the links again", isListed(), workspace.bar.query)
    workspace.focus(other); workspace.focus(target); wait(0.1)
    check("going to the pane lists its links already", isListed(), workspace.bar.query)
    click(target)
    check("and a click then keeps them", isListed(), workspace.bar.query)
    workspace.showSearch(nil); wait(0.1); click(target)
    check("also with the keyboard in the search", isListed(), workspace.bar.query)
    press("b", [.option]); click(target)
    check("with the note list hidden, one click shows it with the links", isListed(), "\(workspace.list.isHidden) \(workspace.bar.query)")
    workspace.focus(other); wait(0.1)
    workspace.openPageBeside(URL(string: "about:blank")!, of: target); wait(0.3)
    workspace.focus(other); wait(0.1); click(target)
    check("one click also works on a note beside a web page", isListed() && workspace.focused === target, workspace.bar.query)
    window.makeFirstResponder(target.web!.web); wait(0.1); click(target)
    check("and with the keyboard in that page", isListed(), workspace.bar.query)
    window.makeFirstResponder(target.web!.web); wait(0.1); press("w", [.command]); wait(0.1)
    workspace.focus(other); press("w", [.command]); wait(0.1); workspace.focus(target); go(start); press("1", [.command]); wait(0.1); focusText()
    check("the panes are as before the clicks", strip.panes.count == panes && workspace.store.note(workspace.focused.file)?.title == start, "\(strip.panes.count)")
}
/// Undo takes back a paste alone, also right after typing.
func checkPasteUndo() {
    let view = workspace.focused.text, before = text
    view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    let board = NSPasteboard.general; board.clearContents(); board.setString("pasted", forType: .string)
    type("typed "); press("v", [.command]); type("more"); wait(0.1)
    let all = text
    check("text is typed, pasted and typed", all.hasSuffix("typed pastedmore"), all)
    press("z", [.command]); wait(0.05); check("undo first takes back what was typed after the paste", text.hasSuffix("typed pasted"), text)
    press("z", [.command]); wait(0.05); check("then the paste alone", text.hasSuffix("typed ") && text != before, text)
    press("z", [.command, .shift]); press("z", [.command, .shift]); wait(0.05); check("redo brings both back", text == all, text)
    for _ in 0..<10 where text != before { press("z", [.command]) }
    check("undo goes back to the start", text == before, text)
}
if CommandLine.arguments.contains("--paste") { checkPasteUndo(); finish() }
/// Control-Cmd-Return opens in this pane, and Cmd-Return beside.
func checkOpening() {
    let strip = workspace.strip, start = workspace.store.note(workspace.focused.file)!.title, panes = strip.panes.count
    func now() -> String { workspace.store.note(workspace.focused.file)!.title }
    func go(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
    func end() { workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).length, length: 0)) }
    go("Opening"); let pane: PaneView = workspace.focused
    end(); type("[[Letters]]")
    enter([.command, .control]); wait(0.1)
    check("Control-Cmd-Return on a link opens the note in this pane", now() == "Letters" && workspace.focused === pane && strip.panes.count == panes, now())
    press("[", [.command]); wait(0.1); end(); enter([.command]); wait(0.1)
    check("Cmd-Return on it opens the note beside", now() == "Letters" && strip.panes.count == panes + 1 && workspace.store.note(pane.file)?.title == "Opening", now())
    press("w", [.command]); wait(0.1); workspace.focus(pane); end()
    type(" and [[weekly"); wait(0.1); enter([.command, .control]); wait(0.1)
    check("in the [[ list it finishes the link and opens the note in this pane", now() == "Weekly plan" && strip.panes.count == panes && workspace.store.titled("Opening")!.text.hasSuffix("and [[Weekly plan]]"), "\(now()) \(workspace.store.titled("Opening")!.text)")
    press("l", [.command]); type("board"); wait(0.1); enter([.command, .control]); wait(0.1)
    check("in the search it opens the note in this pane", now() == "Board games" && strip.panes.count == panes && window.firstResponder === pane.text, now())
    press("l", [.command]); type("letters"); wait(0.1); enter([.command]); wait(0.1)
    check("and Cmd-Return opens it beside", now() == "Letters" && strip.panes.count == panes + 1, now())
    press("w", [.command]); wait(0.1); workspace.focus(pane); go(start)
    _ = try? workspace.store.trash(workspace.store.titled("Opening")!.file); workspace.reload(); press("1", [.command]); wait(0.1); focusText()
    check("the panes are as before the opening", strip.panes.count == panes && now() == start, now())
}
func checkReading() {
    let site = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-site-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
    let filler = (1...60).map { "<p>Paragraph \($0) of the page says little.</p>" }.joined()
    try! "<html><head><title>The report</title></head><body><p id=a>The rate of cheating<sup>45</sup> went down a lot this year.</p>\(filler)<p id=b>They check their own work, and nobody else does.</p></body></html>".write(to: site.appendingPathComponent("report.html"), atomically: true, encoding: .utf8)
    do { // two pages of real, selectable text
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(site.appendingPathComponent("paper.pdf") as CFURL, mediaBox: &box, [kCGPDFContextTitle: "A paper about risk"] as CFDictionary)!
        for lines in [["The first page says little."], ["We must rely to some extent", "on judgment and intuition."]] {
            context.beginPDFPage(nil)
            for (number, line) in lines.enumerated() {
                context.textPosition = CGPoint(x: 72, y: 500 - 24 * CGFloat(number))
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont(name: "Helvetica", size: 16)!])), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
    }
    let server = Process()
    server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    server.arguments = ["-m", "http.server", "8765", "--bind", "127.0.0.1", "--directory", site.path]
    server.standardError = FileHandle.nullDevice; server.standardOutput = FileHandle.nullDevice
    try! server.run(); wait(1.5)
    guard server.isRunning else { check("the test website could start (is port 8765 in use?)", false); finish() }
    defer { server.terminate(); try? FileManager.default.removeItem(at: site) }
    let store = workspace.store, strip = workspace.strip
    var pane: PaneView { workspace.focused }
    var side: SidePanel { pane.side! }
    func until(_ seconds: Double = 8, _ test: () -> Bool) { let end = Date().addingTimeInterval(seconds); while !test(), Date() < end { wait(0.05) } }
    func js(_ web: WebPane?, _ script: String) -> Any? { var out: Any?, done = false; web?.call(script) { out = $0; done = true }; until(3) { done }; return out }
    func own(_ title: String) -> [OwnThought] { store.titled(title).map { store.thoughts(in: $0.file) } ?? [] }
    func mouse(_ type: NSEvent.EventType, _ point: NSPoint, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func click(_ view: NSView, _ frame: NSRect, _ modifiers: NSEvent.ModifierFlags = []) {
        // Through the window, as a real click goes, so that a place that cannot be clicked is noticed.
        let at = view.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil), content = window.contentView!
        let hit = content.hitTest(content.superview!.convert(at, from: nil))
        guard let hit, hit === view else { return check("a click reaches the \(type(of: view))", false, "it reaches \(hit.map { "\(type(of: $0))" } ?? "nothing") at \(at)") }
        hit.mouseDown(with: mouse(.leftMouseDown, at, modifiers)); wait(0.1)
    }
    func row(_ words: String) -> Int? { side.sheet.rows.firstIndex { $0.text.contains(words) } }
    func clickRow(_ words: String) {
        guard let index = row(words) else { return check("the panel lists “\(words)”", false, "\(side.sheet.rows.map(\.text))") }
        side.sheet.scrollToVisible(side.sheet.frames[index]); click(side.sheet, side.sheet.frames[index])
    }
    func clickLine(_ words: String, _ modifiers: NSEvent.ModifierFlags = []) { guard pane.text.string.contains(words) else { return check("the note has “\(words)”", false, "\(pane.file): \(pane.text.string) chosen \(pane.side?.chosen as Any)") }; var spot = pane.text.frame(of: NSRange(location: (pane.text.string as NSString).range(of: words).location, length: 3))!; spot.size.height = 20; click(pane.text, spot, modifiers) } // thoughts are drawn under the line
    func button(_ words: String) -> NSButton? { views(in: pane).compactMap { $0 as? NSButton }.first { !$0.isHidden && $0.title.contains(words) } }
    func openPage(_ name: String, _ title: String) { press("o", [.command]); type("http://127.0.0.1:8765/" + name); wait(0.1); enter(); until { pane.web?.noteTitle == title && pane.web?.web.isLoading == false }; wait(0.3) }

    // An article
    openPage("report.html", "The report")
    _ = js(pane.web, "const r = document.createRange(); r.selectNodeContents(document.getElementById('b')); getSelection().removeAllRanges(); getSelection().addRange(r)"); wait(0.3)
    type("Nobody checks them."); wait(0.8)
    var line = own("The report").first
    check("typing with words selected starts a thought in the page's note", line?.text == "Nobody checks them." && window.firstResponder === pane.text, pane.text.string)
    check("the passage is behind it and not in the text", line?.thought?.behind == [.quote(Quote("They check their own work, and nobody else does.", title: "The report", url: URL(string: "http://127.0.0.1:8765/report.html")))] && !pane.text.string.contains("own work"), "\(line as Any)")
    check("the note is in Reading", store.note(pane.file)?.place == .reading, pane.text.string)
    check("a number says what is behind it", pane.text.badges().map(\.count) == [1] && pane.text.badges()[0].frame.maxX < pane.text.bounds.width)
    check("beside a page the number keeps away from the edge", pane.text.bounds.width - pane.text.badges()[0].frame.maxX >= 18, "\(pane.text.bounds.width - pane.text.badges()[0].frame.maxX) of \(pane.text.bounds.width)")
    let number = pane.text.badges()[0].frame, textEnd = pane.text.textContainerOrigin.x + pane.text.textContainer!.size.width
    check("and stands in the middle between the text and the edge", abs((number.minX - textEnd) - (pane.text.bounds.width - number.maxX)) <= 2, "\(number.minX - textEnd) from the text, \(pane.text.bounds.width - number.maxX) from the edge")
    shoot("101-number-edge")
    check("the passage is marked in the page", (js(pane.web, "return offshoot.marked()") as? [String])?.count == 1)
    enter(); enter(); type("Mine alone."); wait(0.1)
    check("Return goes on with a line of its own", own("The report").map(\.text) == ["Nobody checks them.", "Mine alone."] && own("The report")[1].thought == nil, pane.text.string)
    _ = js(pane.web, "scrollTo(0, 0)"); click(pane.text, pane.text.badges()[0].frame); wait(0.6)
    check("a click on the number goes to the passage in the page", (js(pane.web, "return scrollY") as? Double ?? 0) > 100 && pane.side == nil, "\(js(pane.web, "return scrollY") as Any)")
    do { // Deleting the thought takes its passage along, and with it both marks in the page.
        let painted = "return ['offshoot', 'offshoot-now'].map(name => [...(CSS.highlights.get(name) || [])].length)"
        check("the passage gone to is marked in blue as well", js(pane.web, painted) as? [Int] == [1, 1], "\(js(pane.web, painted) as Any)")
        let whole = pane.text.string
        window.makeFirstResponder(pane.text)
        pane.text.setSelectedRange((whole as NSString).range(of: "Nobody checks them.\n\n")); pane.text.deleteBackward(nil); wait(0.8)
        check("deleting a thought takes both marks off the page", js(pane.web, painted) as? [Int] == [0, 0] && store.loose(in: pane.file).isEmpty, "\(js(pane.web, painted) as Any)")
        press("z", [.command]); wait(0.8)
        check("undoing brings back the thought and the mark", pane.text.string == whole && pane.text.badges().count == 1 && (js(pane.web, "return offshoot.marked()") as? [String])?.count == 1, pane.text.string)
        pane.text.setSelectedRange(NSRange(location: NSMaxRange((whole as NSString).range(of: "Mine alone.")), length: 0))
    }
    press("h", [.option]); enter([.command]); wait(0.1); type("Third."); wait(0.1)
    check("Cmd-Return in the page starts a line without a passage", own("The report").map(\.text) == ["Nobody checks them.", "Mine alone.", "Third."], pane.text.string)
    shoot("100-reading", dark: false)
    press("h", [.option]); press("w", [.command]); wait(0.1)

    // A PDF
    openPage("paper.pdf", "A paper about risk")
    guard let pdf = pane.web?.pdf else { return check("a PDF opens in the app's own view", false, pane.web?.message.stringValue ?? "no page") }
    check("a PDF opens with its title and the keyboard", pane.web?.hasFocus == true && pane.web?.noteTitle == "A paper about risk")
    _ = pdf.go(toQuote: "We must rely to some extent on judgment"); wait(0.4)
    if let found = pdf.find("We must rely to some extent on judgment and intuition."), let page = found.pages.first {
        let lines = found.selectionsByLine(), a = lines.first!.bounds(for: page), b = lines.last!.bounds(for: page)
        func at(_ point: NSPoint) -> NSPoint { pdf.convert(pdf.convert(point, from: page), to: nil) }
        window.sendEvent(mouse(.leftMouseDown, at(NSPoint(x: a.minX + 1, y: a.midY)))); window.sendEvent(mouse(.leftMouseDragged, at(NSPoint(x: b.maxX + 4, y: b.midY)))); window.sendEvent(mouse(.leftMouseUp, at(NSPoint(x: b.maxX + 4, y: b.midY)))); wait(0.1)
    }
    type("They guess."); wait(0.8)
    line = own("A paper about risk").first
    check("dragging over words of a PDF and typing starts a thought about them", line?.text == "They guess." && line?.thought?.behind.first?.words == "We must rely to some extent on judgment and intuition.", "\(line as Any)")
    shoot("101-pdf", dark: false)
    press("h", [.option]); press("w", [.command]); wait(0.1)

    // Linked notes
    let essay = try! store.create(title: "Who checks", in: .essays).file, one = store.linkTarget(for: store.titled("The report")!)
    _ = try! store.update(essay, text: "# Who checks\n\nMy start.\n\n[[\(one)]]\n\n#place/essays")
    _ = try! store.addLink("[[A paper about risk]]", to: store.titled("The report")!.file)
    workspace.reload(); workspace.textView(pane.text, openLink: "Who checks", beside: false); wait(0.3)
    check("the note says how many notes are linked", button("1 linked note") != nil)
    press("l", [.command, .option]); wait(0.2)
    check("Option-Cmd-L shows what he wrote in linked notes", pane.side != nil && row("Nobody checks them.") != nil && row("They guess.") == nil && row("own work") == nil, "\(pane.side?.sheet.rows.map(\.text) ?? [])")
    check("the search there has the keyboard", (window.firstResponder as? NSTextView)?.delegate === side.field)
    do { // What is looked for is marked evenly around its letters.
        type("Nobody"); wait(0.3)
        let sheet = side.sheet
        sheet.appearance = NSAppearance(named: .aqua)
        if let index = row("Nobody checks them."), let image = sheet.bitmapImageRepForCachingDisplay(in: sheet.frames[index]) {
            sheet.cacheDisplay(in: sheet.frames[index], to: image)
            var mark: [(x: Int, y: Int)] = [], ink: [(x: Int, y: Int)] = []
            for x in 0..<image.pixelsWide { for y in 0..<image.pixelsHigh {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else { continue }
                if color.redComponent > 0.9, color.blueComponent < 0.8 { mark.append((x, y)) } else if color.redComponent < 0.4 { ink.append((x, y)) }
            } }
            let left = mark.map(\.x).min() ?? 0, right = mark.map(\.x).max() ?? 0
            let letters = ink.filter { $0.x >= left && $0.x <= right }.map(\.y)
            let above = (letters.min() ?? 0) - (mark.map(\.y).min() ?? 0), below = (mark.map(\.y).max() ?? 0) - (letters.max() ?? 0)
            check("the mark on a word found reaches above and below its letters", !mark.isEmpty && !letters.isEmpty && above > 0 && below > 0 && abs(above - below) <= 6, "above \(above), below \(below) pixels")
        } else { check("the word is found in the panel", false) }
        sheet.appearance = nil
        escape(); wait(0.3)
    }
    shoot("102-linked", dark: false)
    clickRow("A paper about risk")
    check("a click links a note one step further, and its thoughts join", row("They guess.") != nil && pane.text.string.contains("[[\(one)]]\n[[A paper about risk]]"), pane.text.string)
    clickRow("Nobody checks them."); clickRow("They guess.")
    check("two are chosen", side.chosen.count == 2)
    let before = pane.text.string
    type("It rests on trust."); wait(0.8)
    line = own("Who checks").first { $0.text == "It rests on trust." }
    check("typing writes one sentence above both", line?.thought?.behind.count == 2 && window.firstResponder === pane.text && pane.text.groupItems().count == 2, "\(pane.text.string) \(line as Any)")
    check("the source notes say what they said", own("The report").map(\.text).prefix(3) == ["Nobody checks them.", "Mine alone.", "Third."] && own("A paper about risk").map(\.text) == ["They guess."])
    check("the panel says where a thought is used", side.sheet.rows[row("They guess.")!].detail == "Under: It rests on trust.")
    clickRow("Third."); clickLine("My start"); wait(0.3)
    check("chosen thoughts go behind a sentence that is clicked", own("Who checks").first?.thought?.behind.count == 1 && side.chosen.isEmpty, "\(own("Who checks"))")
    clickLine("My start", [.option]); clickLine("It rests", [.option])
    check("Option-click chooses his own sentences", side.chosen.count == 2 && pane.text.chosen.count == 2)
    type("Above both."); wait(0.8)
    let depths = store.note(pane.file)!.page.body.depths(named: store.names(of: pane.file))
    check("a sentence goes above them, one level up", own("Who checks").map(\.text) == ["Above both.", "My start.", "It rests on trust."] && own("Who checks").map { depths[$0.thought?.id ?? ""] ?? 0 } == [0, 1, 1], pane.text.string)
    shoot("103-groups", dark: false); shoot("103-groups-dark")
    button("Only my sentences")?.performClick(nil); wait(0.1)
    check("only his sentences can be shown", pane.text.groupItems().isEmpty && button("Show the groups") != nil)
    shoot("104-sentences", dark: false)
    button("Show the groups")?.performClick(nil); wait(0.1)
    side.onButton?(); wait(0.1)
    check("thoughts already used can be left out", row("They guess.") == nil && row("Mine alone.") != nil)
    side.onButton?(); wait(0.1)
    if let index = row("Nobody checks them.") { side.sheet.rows[index].pressCount?() }
    until { side.web?.web.isLoading == false && side.web?.url.absoluteString.hasSuffix("report.html") == true }
    until(5) { (js(side.web, "return scrollY") as? Double ?? 0) > 100 }
    check("the number in the panel opens the article at the passage", side.mode == .page && (js(side.web, "return scrollY") as? Double ?? 0) > 100, "\(side.mode)")
    shoot("105-place", dark: false)
    side.onEscape?(); wait(0.1)
    check("Escape goes back to the thoughts", side.mode == .linked && side.web == nil && row("Third.") != nil)
    if let index = row("They guess.") { side.sheet.rows[index].pressCount?() }
    until { side.web?.pdf != nil }; wait(0.4)
    check("and a PDF at its page", side.web?.pdf.map { $0.document!.index(for: $0.currentPage!) } == 1, "\(side.web?.pdf?.currentPage as Any)")
    side.onEscape?(); wait(0.1)
    if let badge = pane.text.badges().first { click(pane.text, badge.frame) }
    check("a sentence's number lists the thoughts behind it", row("Behind") == nil && row("My start.") != nil && row("It rests on trust.") != nil && side.mode != .linked, "\(side.sheet.rows.map(\.text))")
    side.onEscape?(); wait(0.1)
    focusText()
    for _ in 0..<3 { press("z", [.command]); wait(0.1) }
    check("undo takes the sentences back one at a time", !pane.text.string.contains("Above both") && !pane.text.string.contains("It rests"), pane.text.string)
    for _ in 0..<3 { press("z", [.command, .shift]); wait(0.1) }
    check("and redo brings them back", own("Who checks").map(\.text) == ["Above both.", "My start.", "It rests on trust."], pane.text.string)
    // Fading
    pane.text.setSelectedRange(NSRange(location: (pane.text.string as NSString).range(of: "My start").location, length: 0)); press("f", [.command, .shift]); wait(0.1)
    let tall = pane.text.frame(of: (pane.text.string as NSString).range(of: "It rests"))!.minY
    button("Only current thoughts")?.performClick(nil); wait(0.1)
    let short = pane.text.frame(of: (pane.text.string as NSString).range(of: "It rests"))!.minY
    check("with the thoughts under them", pane.text.groupItems().count == 2, "\(pane.text.groupItems().map(\.text.string))")
    check("faded thoughts can be left out of sight", short < tall - 30 && pane.text.string.contains("My start."), "\(tall) \(short)")
    shoot("106-current", dark: false)
    button("Show faded")?.performClick(nil); wait(0.1)
    // The file
    let shown = store.note(pane.file)!.page; workspace.saveNow(); wait(0.2)
    let kept = try! String(contentsOf: folder.appendingPathComponent(pane.file), encoding: .utf8)
    check("the file holds all of it", PageFile.read(kept) == shown, kept)
    escape(); wait(0.1)
    check("Escape closes the panel", pane.side == nil && before.contains("My start."))
    let file = pane.file; workspace.renameNote(nil); _ = file; escape(); wait(0.1)
    press("2", [.command]); wait(0.1)
    check("Cmd-2 lists what he read", Set(workspace.list.notes.map(\.title)) == ["The report", "A paper about risk"], "\(workspace.list.notes.map(\.title))")
    shoot("107-list", dark: false)
    press("1", [.command]); wait(0.1)
}
/// Adding to a note's change log, with and without Claude.
func checkChangeLog() {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-log-\(UUID().uuidString)"), name = suite + "-log"
    try! FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    for (file, text) in [("Games", "# Games\n\n- Cups\n- Foxes\n\n#place/lists\n"), ("Rain", "# Rain\n\nI dislike rain.\n")] { try! text.write(to: place.appendingPathComponent(file + ".offshoot"), atomically: true, encoding: .utf8) }
    final class Sent: @unchecked Sendable { var count = 0; var fails = false }
    let sent = Sent()
    let space = try! Workspace(folder: place, defaults: UserDefaults(suiteName: name)!, asker: Asker(key: { "key" }) { _ in
        sent.count += 1
        if sent.fails { throw URLError(.notConnectedToInternet) }
        return (try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": "Before: \"I dislike rain\". Now: I walk in it."]]]), 200)
    })
    space.window.setFrameOrigin(NSPoint(x: -4000, y: 0)); space.window.orderFrontRegardless()
    try! space.store.keepFirstCopies()
    func go(_ note: String) { space.textView(space.focused.text, openLink: note, beside: false); wait(0.1) }
    var text: String { space.focused.text.string }
    func put(_ old: String, _ new: String) { space.focused.text.replace((text as NSString).range(of: old), with: new); wait(0.1) }
    go("Games")
    let day = WordLog.day(Date()), view = space.focused.text
    view.setSelectedRange((text as NSString).range(of: "Cups"))
    view.moveToEndOfLine(nil)
    for key in " and two saucers" { view.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    wait(0.1)
    check("words typed are counted", space.words.total()[day] == 3, "\(space.words.total())")
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(" four words pasted here", forType: .string)
    view.paste(nil); wait(0.1)
    check("words pasted are not", space.words.total()[day] == 3 && text.contains("pasted here"), "\(space.words.total())")
    view.undo(nil); wait(0.1)
    put(" and two saucers", "")
    check("taking words away leaves the count", space.words.total()[day] == 3, "\(space.words.total())")
    let start = text
    space.addToChangeLog(nil)
    check("a note that did not change gets no entry", text == start)
    put("- Foxes", "- Foxes\n- Harbour")
    let listed = text
    space.addToChangeLog(nil); wait(0.1)
    check("a changed list gets an entry above its tags, without Claude", text.contains("## Change log\n\n- *") && text.hasSuffix("    - Added: Harbour\n\n#place/lists\n") && sent.count == 0, text)
    check("the caret is at the end of the entry", (text as NSString).substring(to: space.focused.text.selectedRange().location).hasSuffix("Added: Harbour"))
    space.focused.text.undo(nil); wait(0.1)
    check("one undo takes the whole entry back", text == listed, text)
    go("Rain")
    put("I dislike rain.", "I walk in it now.")
    space.addToChangeLog(nil); wait(0.4)
    check("Claude words what was rewritten", text.hasSuffix("    - Before: \"I dislike rain\". Now: I walk in it.\n") && sent.count == 1 && space.questionCard.isHidden, text)
    for dark in [false, true] {
        space.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); wait(0.3)
        let view = space.window.contentView!, image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try! image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(dark ? "95-log.png" : "95-log-light.png"))
    }
    sent.fails = true
    put("I walk in it now.", "I stay in.")
    space.addToChangeLog(nil); wait(0.4)
    check("without internet the older wording is kept", text.contains("    - Before: \"I walk in it now.\""), text)
    sent.fails = false
    put("I stay in.", "I go out again.")
    let before = text
    space.addToChangeLog(nil)
    check("Escape stops it", space.textView(space.focused.text, handles: #selector(NSResponder.cancelOperation)))
    wait(0.4)
    check("and then nothing is written", text == before, text)
    put("I go out again.", "I go out again. #private")
    let count = sent.count
    space.addToChangeLog(nil); wait(0.3)
    check("a private note is never sent", sent.count == count && text.contains("Before: \"I stay in.\""), text)
    space.close()
    UserDefaults.standard.removePersistentDomain(forName: name)
    try? FileManager.default.removeItem(at: place)
}
/// Option-Cmd-K on a selection.
func checkAddingLink() {
    workspace.newNote(nil); type("Linking\n\nA long walk home and a word"); wait(0.1)
    let view = workspace.focused.text, board = NSPasteboard.general
    func choose(_ words: String) { view.setSelectedRange((view.string as NSString).range(of: words)) }
    let before = view.string
    board.clearContents(); board.setString("https://example.com/walk", forType: .string)
    choose("long walk"); press("k", [.command, .option]); wait(0.1)
    check("Option-Cmd-K links the selection to the address copied", view.string.contains("A [long walk](https://example.com/walk) home"), view.string)
    press("z", [.command]); wait(0.1)
    check("one undo takes the link away", view.string == before, view.string)
    board.clearContents(); board.setString("no address", forType: .string)
    choose("long walk"); press("k", [.command, .option]); wait(0.1)
    type("https://example.com/b"); wait(0.1)
    check("without one, the address is typed next", view.string.contains("A [long walk](https://example.com/b) home"), view.string)
    choose("walk]"); view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 0)); press("k", [.command, .option]); wait(0.1)
    check("in a link, it selects the address", (view.string as NSString).substring(with: view.selectedRange()) == "https://example.com/b")
    try? workspace.store.trash(workspace.focused.file); workspace.reload(); wait(0.1)
}
if CommandLine.arguments.contains("--link") { checkAddingLink(); finish() }
if CommandLine.arguments.contains("--changelog") { checkChangeLog(); finish() }
if CommandLine.arguments.contains("--reading") { checkReading(); finish() }
if CommandLine.arguments.contains("--opening") { checkOpening(); finish() }
if CommandLine.arguments.contains("--recent") { checkRecent(); finish() }
if CommandLine.arguments.contains("--backlinks") { checkBacklinkClicks(); finish() }
if CommandLine.arguments.contains("--iterate") { checkIterating(); checkMovedLines(); finish() }
if CommandLine.arguments.contains("--paragraphs") { checkLongParagraphs(); finish() }
do {
    func file(_ font: NSFont) -> String { (CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)?.path ?? "none" }
    let fonts = project.appendingPathComponent("Resources/Fonts").path
    check("Pragmasevka is used, from the app's own files", workspace.focused.text.font.map(file) == fonts + "/pragmasevka-regular.ttf", workspace.focused.text.font.map(file) ?? "none")
    check("bold and italic have their own files", file(Theme.font(15, .semibold)) == fonts + "/pragmasevka-bold.ttf" && file(Theme.font(15, italic: true)) == fonts + "/pragmasevka-italic.ttf" && file(Theme.font(15, .semibold, italic: true)) == fonts + "/pragmasevka-bolditalic.ttf")
    let words = NSTextStorage(string: "# A _slanted_ heading")
    workspace.focused.text.style.applyAll(to: words)
    check("italics in a heading stay bold", (words.attribute(.font, at: 5, effectiveRange: nil) as? NSFont).map(file) == fonts + "/pragmasevka-bolditalic.ttf")
    func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: Theme.font(20)]).width }
    check("every letter is equally wide", abs(width("iiii") - width("mmmm")) < 0.01)
    func glyphs(_ text: String) -> [CGGlyph] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: Theme.font(20)]))
        return (CTLineGetGlyphRuns(line) as! [CTRun]).flatMap { run in
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            return glyphs
        }
    }
    check("signs such as -> and != are not joined", ["->", "!=", "=>", "==="].allSatisfy { signs in glyphs(signs) == signs.flatMap { glyphs(String($0)) } })
}
workspace.showSearch(nil); wait()
if front { check("the window has keyboard focus", window.isKeyWindow, "in front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), active: \(app.isActive)") }
check("starts in the search, with every note listed", workspace.bar.isActive && shown.count == 7, "\(shown)")
checkCaret("in the search")
type("why run"); wait(0.1)
check("typing filters and shows the match", shown == ["Why running calms me"] && names == ["Why running calms me"], "\(shown) \(names)")
shoot("1-search")
tab(); wait(0.1)
check("Tab moves into the note", window.firstResponder === workspace.focused.text)
checkCaret("in a note")
press("o", [.command]); escape(); wait(0.1)
check("Escape clears the search", shown.count == 7)
press("j", [.command]); let second = names; press("k", [.command])
check("Cmd-J and Cmd-K step through notes from the search", second != names && names == ["Why running calms me"] || names == ["Long showers"], "\(second) \(names)")

press("o", [.command]); type("why run"); enter(); wait(0.1)
press("o", [.command]); escape(); escape(); wait(0.1)
workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).length - 1, length: 0))
type(" And of ")
do {
    let unchanged = text, count = workspace.store.count
    enter([.command]); wait(0.1)
    check("Cmd-Return away from a link makes nothing", text == unchanged && names.count == 1 && workspace.store.count == count, "\(names)")
}
type("[[Being unreachable"); wait(0.1); enter([.command]); wait(0.2)
check("Cmd-Return in the [[ list opens the note beside", names.count == 2, "\(names)")
shoot("2-new-beside")
type("Maybe the calm has little to do with running."); wait(0.9)
check("the new file is named after its title, with no ID", disk("Being unreachable") == "# Being unreachable\n\nMaybe the calm has little to do with running.", disk("Being unreachable") ?? "missing")
check("the new note is in the journal", workspace.place == .place(.journal) && workspace.store.titled("Being unreachable")?.place == .journal, "\(workspace.place) \(shown)")
check("the link names it", disk("202408010138 Why running calms me")?.contains("And of [[Being unreachable]]") == true, disk("202408010138 Why running calms me") ?? "missing")
checkCaret("with two panes"); checkFit("with two panes")

type(" Compare with [[long"); wait(0.1)
checkCaret("with the link list open")
shoot("3-link-list")
enter(); wait(0.1)
check("[[ links to an existing note by title", text.contains("[[Long showers]]"), text)
type(" and [[Night walks"); wait(0.1); enter(); wait(0.1)
check("[[ creates a note", disk("Night walks") == "# Night walks\n\n" && text.contains("[[Night walks]]"), text)
wait(0.7)
shoot("4-two-panes"); shoot("4-two-panes-light", dark: false)

press("o", [.command]); type("things"); enter([.command]); wait(0.2)
check("Cmd-Return in the search opens beside", names.count == 3 && names[2] == "Things I never regret", "\(names)")
checkCaret("with three panes"); checkFit("with three panes")
shoot("5-three-panes"); shoot("5-three-panes-light", dark: false)
press("w", [.command]); wait(0.1)
check("Cmd-W closes the pane", names == ["Why running calms me", "Being unreachable"], "\(names)")

press("r", [.command]); wait(0.1) // selects the whole title, so typing replaces it
type("Out of reach"); wait(0.1)
checkCaret("while renaming")
enter(); wait(0.2)
check("renaming moves the file and updates the link", disk("Out of reach")?.hasPrefix("# Out of reach") == true && disk("Being unreachable") == nil
    && disk("202408010138 Why running calms me")?.contains("[[Out of reach]]") == true, "\(names)")
check("the caret returns to the note", window.firstResponder === workspace.focused.text)
// From here on every note is in the journal, so that its list holds them all.
workspace.move([workspace.focused.file], to: .journal); press("1", [.command]); wait(0.1)
check("Cmd-1 shows the journal", workspace.place == .place(.journal) && shown.count == workspace.store.count, "\(shown)")

press("o", [.command]); type("Quiet places"); wait(0.1)
check("no match offers to create", workspace.list.selectedRow == nil)
shoot("6-create")
enter(); wait(0.2)
check("Return creates it in this pane", names.last == "Quiet places" && disk("Quiet places") != nil, "\(names)")
type("Libraries."); wait(0.8)
check("typing goes under the title", disk("Quiet places") == "# Quiet places\n\nLibraries.", disk("Quiet places") ?? "missing")
press("z", [.command]); wait(0.1)
check("undo works after a save", !text.contains("Libraries."), text)
press("[", [.command]); wait(0.1)
check("Cmd-[ goes back", names.last == "Out of reach", "\(names)")

press("h", [.option]); wait(0.1)
check("Option-H moves to the pane on the left", workspace.focused === workspace.strip.panes[0] && !app.isHidden)
press("l", [.option]); wait(0.1)
check("Option-L moves to the pane on the right", workspace.focused === workspace.strip.panes[1])
/// Sends a key the way macOS does, through the app and not straight to the menu.
func send(_ key: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags) { app.sendEvent(event(key, code, modifiers)); wait(0.1) }
do {
    let before = text
    send("h", 4, .option)
    check("the app itself takes Option-H", workspace.focused === workspace.strip.panes[0] && workspace.strip.panes[1].text.string == before)
    send("l", 37, .option)
    check("and Option-L", workspace.focused === workspace.strip.panes[1] && text == before)
    send("l", 37, .command)
    check("Cmd-L focuses the search bar", workspace.bar.isActive)
    escape(); wait(0.1)
    check("Escape goes back to the same pane", workspace.focused === workspace.strip.panes[1] && window.firstResponder === workspace.focused.text)
    send("o", 31, .command)
    check("Cmd-O still does too", workspace.bar.isActive)
    escape(); wait(0.1)
    let hide = app.mainMenu!.items[0].submenu!.items.first { $0.action == #selector(NSApplication.hide(_:)) }
    check("Cmd-H is the Mac's own Hide", hide?.keyEquivalent == "h" && hide?.keyEquivalentModifierMask == .command)
}
/// A key event shaped like the keyboard's own, given to the window without passing the menu.
func keyInWindow(_ code: UInt16, _ flags: CGEventFlags) {
    let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: true)!
    key.flags = flags
    let shaped = NSEvent(cgEvent: key)!
    window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shaped.modifierFlags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: shaped.characters!, charactersIgnoringModifiers: shaped.charactersIgnoringModifiers!, isARepeat: false, keyCode: code)!)
    wait(0.1)
}
do {
    let panes = workspace.strip.panes, before = panes.map(\.text.string), both: CGEventFlags = [.maskAlternate, .maskShift]
    keyInWindow(4, both)
    check("Option-Shift-H moves left when the menu does not get the key", workspace.focused === panes[0])
    keyInWindow(37, both)
    check("and Option-Shift-L right", workspace.focused === panes[1])
    keyInWindow(38, both); keyInWindow(40, both)
    check("Option-Shift-J and K type nothing", panes.map(\.text.string) == before, panes[1].text.string)
    keyInWindow(4, .maskAlternate); keyInWindow(37, .maskAlternate)
    check("neither do Option-H and L", workspace.focused === panes[1] && panes.map(\.text.string) == before)
    keyInWindow(14, [.maskAlternate, .maskShift])
    check("other Option keys still type their characters", panes[1].text.string != before[1])
    press("z", [.command]); wait(0.1)
}
press("h", [.option]); wait(0.1)

let beforeSearch = names
press("o", [.command]); type("things"); wait(0.1)
check("searching shows another note", names != beforeSearch)
escape(); wait(0.1)
check("Escape cancels the search: earlier note, full list, caret in the note", names == beforeSearch && workspace.bar.query.isEmpty
    && shown.count == workspace.store.count && window.firstResponder === workspace.focused.text, "\(names) \(shown.count)")
checkCaret("after Escape")
press("o", [.command]); type("why run"); enter(); escape(); wait(0.1)
check("Escape in the note clears the search too", workspace.bar.query.isEmpty && shown.count == workspace.store.count)

func click(_ words: String, _ modifiers: NSEvent.ModifierFlags = []) {
    let view = workspace.focused.text
    let rect = window.convertFromScreen(view.firstRect(forCharacterRange: (view.string as NSString).range(of: words), actualRange: nil))
    for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
        let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.midX, y: rect.midY), modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        // macOS drops a plain click on a window that is not in front, as this one is here, so the view under it gets it directly.
        if type == .leftMouseUp { app.postEvent(event, atStart: false) } else if window.isKeyWindow || !modifiers.isEmpty { window.sendEvent(event) } else { window.contentView!.hitTest(event.locationInWindow)?.mouseDown(with: event) }
    }
    wait(0.2)
}
press("j", [.command]); press("k", [.command]); wait(0.1) // arriving by Cmd-J must not matter
click("[[202408010139]]", [.command])
check("Cmd-click opens a link in a new pane to the right", names.count == 3 && names[0] == "Why running calms me" && names[1] == "Long showers"
    && workspace.focused === workspace.strip.panes[1], "\(names)")
press("w", [.command]); wait(0.1)
workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).range(of: "202408010139]]").location + 3, length: 0))
enter([.command]); wait(0.1)
check("Cmd-Return on a link does the same", names.count == 3 && names[1] == "Long showers", "\(names)")
press("w", [.command]); wait(0.1)
let before = text
workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).range(of: "second mile.").upperBound, length: 0))
enter([.command]); wait(0.1)
check("Cmd-Return after a sentence changes nothing", text == before && names.count == 2, text)
press("n", [.command]); wait(0.1)
check("Cmd-N starts a new note in this pane", text == "# " && names.count == 2, "\(names)")
press("[", [.command]); wait(0.1)

workspace.focused.text.setSelectedRange((text as NSString).range(of: "[[202408010139]]"))
press("\r", code: 36, [.command, .control]); wait(0.2)
check("old ID links still open", names[0] == "Long showers", "\(names)")
check("following a link lists the notes that link there", Set(shown) == ["Long showers", "Why running calms me", "Out of reach"], "\(shown)")
shoot("7-backlinks")


// MARK: Versions, fading and overflow
func caret(_ words: String, length: Int = 0) {
    let found = (text as NSString).range(of: words)
    guard found.location != NSNotFound else { return check("the note contains “\(words)”", false, text) }
    workspace.focused.text.setSelectedRange(NSRange(location: found.location + (length == 0 ? 1 : 0), length: length))
}
func key(up: Bool, _ modifiers: NSEvent.ModifierFlags = []) { press(up ? "\u{F700}" : "\u{F701}", code: up ? 126 : 125, modifiers.isEmpty ? [] : modifiers.union([.function, .numericPad])) }
var card: VersionsList { views(in: window.contentView!).compactMap { $0 as? VersionsList }.first! }
var isListing: Bool { !card.isHiddenOrHasHiddenAncestor }

while workspace.strip.panes.count > 1 { press("w", [.command]) }
press("o", [.command]); type("Seeds"); enter(); wait(0.2)
type("The best way to nurture ideas is to leave them alone. I am not sure this sentence belongs here. Then return when the feeling has cooled.\n\nSmall seeds do not look like much. They need a place where nobody asks what they are for."); wait(0.9)
check("a new note uses the new file type", FileManager.default.fileExists(atPath: folder.appendingPathComponent("Seeds.offshoot").path))
let plain = disk("Seeds")!
var listed: [String] { card.rows.map(\.text) }
var passage: NSRange? { workspace.focused.text.activePassage }
/// Starts a new version of what is listed, replacing all of it or adding to it.
func writeVersion(_ new: String, replacing: Bool = true) {
    while card.selected < card.rows.count { key(up: false) }
    enter(); wait(0.05)
    if replacing, let passage { workspace.focused.text.setSelectedRange(passage) }
    type(new); enter(); wait(0.05)
}
caret("nurture"); press("e", [.command]); wait(0.1)
check("Cmd-E lists the word under the caret, ready for a new version", isListing && listed == ["nurture"] && card.selected == 1 && card.levels == ["Word", "Sentence", "Paragraph"], "\(isListing) \(listed) \(card.levels)")
shoot("10-versions-word"); shoot("10-versions-word-light", dark: false)
enter(); wait(0.1)
check("Return starts a new version in the note, with the word selected", !isListing && window.firstResponder === workspace.focused.text && passage == workspace.focused.text.selectedRange() && (text as NSString).substring(with: passage!) == "nurture")
type("grow"); wait(0.1)
check("typing goes into the note and stays marked", text.contains("way to grow ideas") && (text as NSString).substring(with: passage!) == "grow", text)
checkCaret("while a new version is written")
shoot("10-versions-writing"); shoot("10-versions-writing-light", dark: false)
enter(); wait(0.1)
check("Return finishes it", passage == nil && text.contains("way to grow ideas") && !text.contains("grow\n"), text)
press("e", [.command]); wait(0.1)
check("both wordings are listed", listed == ["nurture", "grow"] && card.selected == 1, "\(listed) \(card.selected)")
writeVersion("develop")
press("e", [.command]); key(up: true); wait(0.1)
check("Up shows the version above", text.contains("way to grow ideas") && isListing, text)
enter(); wait(0.1)
check("Return keeps it and goes back to the note", !isListing && window.firstResponder === workspace.focused.text && text.contains("way to grow ideas"))
checkCaret("after the list closes")
wait(0.8)
check("versions are in the file", disk("Seeds")?.contains("way to {=nurture|*grow|develop=} ideas") == true, disk("Seeds") ?? "missing")
press("j", [.option]); wait(0.1)
check("Option-J shows the next version without the list", text.contains("way to develop ideas") && !isListing, text)
press("k", [.option]); press("k", [.option]); wait(0.1)
check("Option-K goes back", text.contains("way to nurture ideas"), text)
press("e", [.command]); press("j", [.option]); wait(0.1)
check("Option-J also moves in the open list", isListing && text.contains("way to grow ideas"), text)
press("k", [.option]); wait(0.1)
check("Option-K also moves in the open list", isListing && text.contains("way to nurture ideas"), text)
escape(); wait(0.1)
do {
    let before = text
    key(up: false, [.option]); wait(0.1)
    let caretNow = workspace.focused.text.selectedRange().location, ns = text as NSString
    check("Option-Down moves to the end of the paragraph and changes no version", text == before && (caretNow == ns.length || ns.character(at: caretNow) == 10), "\(caretNow) \(text)")
}
caret("nurture"); press("e", [.command]); key(up: false); key(up: false); wait(0.1); escape(); wait(0.1)
check("Escape in the list goes back to the version from before", !isListing && text.contains("way to nurture ideas"), text)
press("e", [.command]); for _ in 0..<3 { key(up: false) }; enter(); type("ruin"); wait(0.1); escape(); wait(0.1)
check("Escape while writing drops the new version", text.contains("way to nurture ideas") && passage == nil, text)
press("e", [.command]); wait(0.1)
check("and keeps the others", listed == ["nurture", "grow", "develop"], "\(listed)")
key(up: false); press("\u{7F}", code: 51); wait(0.1)
check("Delete removes a version", listed == ["nurture", "develop"], "\(listed)")
escape(); wait(0.1)
check("Escape brings it back", { press("e", [.command]); return listed == ["nurture", "grow", "develop"] }(), "\(listed)")
escape(); wait(0.1)

// What Manan reported on the phone: the selected word, after widening and going back.
workspace.focused.text.setSelectedRange((text as NSString).range(of: "alone")); press("e", [.command]); wait(0.1)
check("a selected word is the one listed", listed == ["alone"], "\(listed)")
press("e", [.command]); wait(0.1)
check("Cmd-E again widens to the sentence", listed == ["The best way to nurture ideas is to leave them alone."], "\(listed)")
press("e", [.command]); wait(0.1)
check("Cmd-E a third time widens to the paragraph", listed.first?.hasSuffix("has cooled.") == true, "\(listed)")
press("e", [.command]); wait(0.1)
check("Cmd-E once more comes back to the word", listed == ["alone"], "\(listed)")
escape(); wait(0.1)
workspace.focused.text.setSelectedRange((text as NSString).range(of: "leave them")); press("e", [.command]); wait(0.1)
check("any selection can have versions", listed == ["leave them"] && card.levels.first == "Selection", "\(listed) \(card.levels)")
escape(); wait(0.1)

do { // Selected text is replaced by typing at once
    let view = workspace.focused.text, before = workspace.store.note(workspace.focused.file)!.page
    func select(_ words: String) { view.setSelectedRange((text as NSString).range(of: words)) }
    var selected: String { (text as NSString).substring(with: view.selectedRange()) }
    select("leave them"); press("e", [.command]); wait(0.1)
    check("the text stays selected while its versions are listed", isListing && selected == "leave them", selected)
    shoot("17-versions-selected-light", dark: false); shoot("17-versions-selected")
    type("let them"); wait(0.1)
    check("typing starts a new version in its place", !isListing && text.contains("ideas is to let them alone") && passage.map { (text as NSString).substring(with: $0) } == "let them", text)
    enter(); wait(0.1); caret("let them"); press("e", [.command]); wait(0.1)
    check("and the old wording is kept", listed == ["leave them", "let them"], "\(listed)")
    type("put"); enter(); wait(0.1); caret("put"); press("e", [.command]); wait(0.1)
    check("typing over text with versions adds one more", listed == ["leave them", "let them", "put"], "\(listed)")
    escape(); wait(0.1)
    for _ in 0..<20 where workspace.store.note(workspace.focused.file)!.page != before { press("z", [.command]) }
    check("undo takes both back", workspace.store.note(workspace.focused.file)!.page == before, text)
    select("leave them"); press("e", [.command]); enter(); wait(0.1)
    check("Return also leaves the selected text selected", !isListing && selected == "leave them", selected)
    escape(); wait(0.1)
    let board = NSPasteboard.general; board.clearContents(); board.setString("keep them", forType: .string)
    select("leave them"); press("e", [.command]); press("v", [.command]); wait(0.1)
    check("pasting does the same as typing", !isListing && text.contains("ideas is to keep them alone"), text)
    escape(); wait(0.1)
    check("Escape brings the old wording back", workspace.store.note(workspace.focused.file)!.page == before, text)
}

caret("nurture"); press("e", [.command]); press("e", [.command]); enter(); wait(0.1)
type(" Mostly."); wait(0.1)
check("a new version of a sentence is edited where it stands", text.contains("leave them alone. Mostly. I am not sure") && (text as NSString).substring(with: passage!).hasSuffix("alone. Mostly."), text)
shoot("11-versions-sentence")
caret("Then return"); wait(0.2)
check("clicking elsewhere keeps the new version", passage == nil && text.contains("alone. Mostly. I am"), text)
caret("Mostly"); press("e", [.command]); wait(0.1)
check("the sentence then has two versions", listed.count == 2, "\(listed)")
escape(); wait(0.1)
do {
    caret("return"); let before = workspace.store.note(workspace.focused.file)!.page
    press("e", [.command]); enter(); enter(); wait(0.1)
    check("an unchanged new version is not kept", workspace.store.note(workspace.focused.file)!.page == before)
}
caret("Then return"); press("e", [.command]); press("e", [.command]); press("e", [.command]); enter(); wait(0.1)
shoot("12-versions-paragraph"); shoot("12-versions-paragraph-light", dark: false)
escape(); wait(0.9); shoot("13-marks"); shoot("13-marks-light", dark: false)
for _ in 0..<90 where workspace.store.canUndo(workspace.focused.file) { press("z", [.command]) }
wait(0.9)
check("undo takes everything back", text == "# Seeds\n\n", text)
for _ in 0..<90 where workspace.store.canRedo(workspace.focused.file) { press("z", [.command, .shift]) }
wait(0.1)
check("redo brings it back", text.contains("Small seeds"), text)

caret("I am not sure"); press("f", [.command, .shift]); wait(0.9)
check("Shift-Cmd-F fades the sentence", disk("Seeds")?.contains("{~I am not sure this sentence belongs here.~}") == true, disk("Seeds") ?? "missing")
shoot("14-faded"); shoot("14-faded-light", dark: false)
press("f", [.command, .shift]); wait(0.1)
check("Shift-Cmd-F again brings it back", !workspace.store.note(workspace.focused.file)!.page.body.spans.contains(where: \.isGhost))
press("x", [.command, .shift]); wait(0.9)
check("Shift-Cmd-X moves the sentence to the overflow", !text.contains("I am not sure") && disk("Seeds")?.hasSuffix("=== overflow ===\nI am not sure this sentence belongs here.") == true, disk("Seeds") ?? "missing")
press("/", code: 44, [.option]); wait(0.2)
do {
    let note = workspace.strip.panes[0].frame, below = workspace.strip.panes.last!.frame
    check("the overflow is on the right of its note, as high, and narrower", below.minX == note.maxX && below.minY == note.minY && below.height == note.height && below.width == 320 && below.maxX == workspace.strip.bounds.width, "\(note) \(below)")
}
check("Option-/ opens the overflow", workspace.strip.panes.count == 2 && workspace.focused.part == .overflow && text == "I am not sure this sentence belongs here.", "\(names) \(text)")
checkCaret("in the overflow")
workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
type("\n\nAnother stray thought."); wait(0.9)
shoot("15-overflow"); shoot("15-overflow-light", dark: false)
check("typing in the overflow is saved", disk("Seeds")?.hasSuffix("Another stray thought.") == true, disk("Seeds") ?? "missing")
press("/", code: 44, [.option]); wait(0.1)
check("Option-/ again closes it and goes back to the note", workspace.focused.part == .body && workspace.strip.panes.count == 1 && window.firstResponder === workspace.focused.text && workspace.focused.frame.height == workspace.strip.bounds.height)
press("/", code: 44, [.option]); wait(0.1); escape(); wait(0.1)
check("Escape closes the overflow", workspace.strip.panes.count == 1 && window.firstResponder === workspace.focused.text)
press("/", code: 44, [.option]); wait(0.1)
do {
    let close = views(in: workspace.strip.panes.last!).compactMap { $0 as? NSButton }.first { !$0.isHidden && $0.title.hasPrefix("Close") }
    close?.performClick(nil); wait(0.1)
    check("so does the button in its corner", close != nil && workspace.strip.panes.count == 1 && window.firstResponder === workspace.focused.text)
}
check("closing keeps what it holds", disk("Seeds")?.hasSuffix("Another stray thought.") == true, disk("Seeds") ?? "missing")
caret("They need"); press("/", code: 44, [.option]); caret("Another"); press("x", [.command, .shift]); wait(0.1)
check("Shift-Cmd-X in the overflow puts text back in the note", workspace.strip.panes[0].text.string.contains("Another stray thought.") && !text.contains("Another"), workspace.strip.panes[0].text.string)
press("w", [.command]); wait(0.1)
check("Cmd-W closes the overflow only", workspace.strip.panes.count == 1 && workspace.focused.part == .body)
caret("cooled"); press("e", [.command]); writeVersion("settled"); press("e", [.command, .shift]); wait(0.9)
check("Shift-Cmd-E keeps one version", text.contains("settled") && disk("Seeds")?.contains("|cooled") == false && disk("Seeds")?.contains("cooled|") == false, disk("Seeds") ?? "missing")
caret("Small seeds"); for _ in 0..<3 { press("e", [.command]) }
writeVersion("Small seeds look like nothing. They need a quiet place, and a long time in it, and nobody to ask them what they are going to be when they are grown."); wait(0.1)
check("a paragraph can have versions", text.contains("Small seeds look like nothing.") && !text.contains("do not look like much"), text)
shoot("16-paragraph-line")
do {
    let view = workspace.focused.text
    let frame = view.frame(of: (text as NSString).range(of: "Small seeds look"))!
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    let scale = CGFloat(image.pixelsWide) / view.bounds.width
    let found = (0..<50).contains { (image.colorAt(x: Int((frame.minX - 30) * scale) + $0, y: Int(frame.midY * scale))?.alphaComponent ?? 0) > 0.1 }
    check("a paragraph with versions has a line in the margin", found)
}
press("j", [.command]); wait(0.1); press("k", [.command]); wait(0.1)
press("o", [.command]); type("letters"); enter(); wait(0.1)
caret("nobody"); press("e", [.command]); writeVersion("no one"); wait(0.9)
check("a Markdown note with versions becomes the new file type", FileManager.default.fileExists(atPath: folder.appendingPathComponent("202405010800 Letters.offshoot").path)
    && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("202405010800 Letters.md").path) && names == ["Letters"], "\(names)")
press("z", [.command]); press("z", [.command]); wait(0.9) // the typing, then the version
check("undoing that makes it Markdown again", FileManager.default.fileExists(atPath: folder.appendingPathComponent("202405010800 Letters.md").path))

// The system theme, changed while the app is open. The window has no theme of its own here, as in the installed app.
window.appearance = nil
for (name, isDark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true), (.aqua, false)] {
    app.appearance = NSAppearance(named: name); wait(0.4)
    let view = window.contentView!
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    func brightness(_ x: Int, _ y: Int) -> CGFloat { image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? -1 }
    let places = [("search bar", image.pixelsWide / 2, 30), ("note list", 40, image.pixelsHigh - 40), ("note", image.pixelsWide - 200, image.pixelsHigh - 40)]
    check("\(isDark ? "dark" : "light") system theme colours the whole window", places.allSatisfy { (brightness($0.1, $0.2) < 0.3) == isDark }, "\(places.map { ($0.0, brightness($0.1, $0.2)) })")
    var inks: Set<Bool> = []
    let text = workspace.focused.text
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
        for color in [text.textStorage!.attribute(.foregroundColor, at: text.textStorage!.length - 1, effectiveRange: nil), text.typingAttributes[.foregroundColor]] {
            inks.insert(((color as? NSColor)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0.5) > 0.6)
        }
    }
    check("its text is \(isDark ? "light" : "dark")", inks == [isDark], "\(inks)")
}
app.appearance = nil

// Copy, paste and export.
do {
    let board = NSPasteboard.general
    let kept = (board.pasteboardItems ?? []).map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } }
    press("n", [.command]); type("Copying"); enter(); enter(); type("I like it."); wait(0.1)
    caret("like"); press("e", [.command]); writeVersion("adore"); wait(0.1)
    let line = (text as NSString).range(of: "I adore it.")
    workspace.focused.text.setSelectedRange(line)
    press("c", [.command]); wait(0.1)
    check("other apps get plain text from a copy", board.string(forType: .string) == "I adore it.", board.string(forType: .string) ?? "none")
    workspace.focused.text.setSelectedRange(NSRange(location: NSMaxRange(line), length: 0))
    type(" "); press("v", [.command]); wait(0.9)
    let twice = "I {=like|*adore=} it. I {=like|*adore=} it."
    check("pasting keeps the versions", disk("Copying")?.hasSuffix(twice) == true, disk("Copying") ?? "missing")
    workspace.focused.text.setSelectedRange(line)
    press("x", [.command]); wait(0.1)
    check("cutting removes the text", !text.contains("I adore it. I adore it.") && text.contains("I adore it."), text)
    press("z", [.command]); wait(0.9)
    check("undoing a cut brings the versions back", disk("Copying")?.hasSuffix(twice) == true, disk("Copying") ?? "missing")
    board.clearContents()
    board.writeObjects(kept.map { types in
        let item = NSPasteboardItem()
        for (type, data) in types { item.setData(data, forType: type) }
        return item
    })

    caret("Copying"); workspace.focused.text.setSelectedRange(NSRange(location: NSMaxRange(line) + 2, length: 0)); press("f", [.command, .shift]); wait(0.1)
    press("s", [.command, .shift]); wait(1)
    if let panel = window.attachedSheet as? NSSavePanel {
        check("the export dialog suggests the note's title", panel.nameFieldStringValue.hasPrefix("Copying"), panel.nameFieldStringValue)
        let exports = folder.appendingPathComponent("exports")
        try? FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        // macOS does not let a program press Save, so the part after it is run directly.
        window.endSheet(panel, returnCode: .cancel); wait(0.3)
        workspace.export(workspace.store.markdown(workspace.focused.file) ?? "", to: exports.appendingPathComponent("Copying.md"))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: exports.path)) ?? []
        let exported = try? String(contentsOf: exports.appendingPathComponent("Copying.md"), encoding: .utf8)
        check("export writes only what is showing", exported == "# Copying\n\nI adore it.", "\(files) \(exported ?? "missing")")
    } else { check("Shift-Cmd-S opens the export dialog", false, "\(String(describing: window.attachedSheet))") }
}

// MARK: Backlinks, pins, tags, links from other apps and pictures
do {
    func open(_ title: String) { press("o", [.command]); type(title); enter(); wait(0.1) }
    func isShown(_ range: NSRange) -> Bool {
        guard let frame = workspace.focused.text.frame(of: range) else { return false }
        return workspace.focused.text.visibleRect.intersects(frame)
    }
    while workspace.strip.panes.count > 1 { press("w", [.command]) }
    func highlighted() -> [String] {
        let view = workspace.focused.text, all = NSRange(location: 0, length: (view.string as NSString).length)
        var found: [String] = []
        var place = 0
        while place < all.length {
            var range = NSRange()
            let color = view.layoutManager!.temporaryAttribute(.backgroundColor, atCharacterIndex: place, longestEffectiveRange: &range, in: all)
            if color != nil { found.append((view.string as NSString).substring(with: range)) }
            place = max(NSMaxRange(range), place + 1)
        }
        return found
    }
    try ("# Far down\n\n" + String(repeating: "A line that says nothing.\n\n", count: 120) + "Then [[Long showers]] at last.\n\n" + String(repeating: "More.\n\n", count: 60) + "And [[202408010139]] again.").write(to: folder.appendingPathComponent("Far down.md"), atomically: true, encoding: .utf8)
    workspace.reload()
    open("Long showers"); escape(); wait(0.1)
    let caretBefore = workspace.focused.text.selectedRange(), pages = Set(workspace.store.backlinks(to: workspace.focused.file).map(\.title))
    check("made-up notes link here", pages.isSuperset(of: ["Why running calms me", "Out of reach", "Far down"]), "\(pages)")
    press("b", [.command, .option]); wait(0.2)
    check("Option-Cmd-B lists this note, then the notes that link to it", workspace.bar.query == "[[Long showers]]" && shown.first == "Long showers" && Set(shown.dropFirst()) == pages, "\(shown)")
    check("the caret stays in the note", window.firstResponder === workspace.focused.text && workspace.focused.text.selectedRange() == caretBefore && names == ["Long showers"])
    shoot("50-backlinks"); shoot("50-backlinks-light", dark: false)
    var seen: [String] = []
    for _ in pages {
        press("j", [.command]); wait(0.1)
        seen.append(names[0])
        let view = workspace.focused.text, link = workspace.store.links(to: workspace.store.titled("Long showers")!, in: view.string)
        check("Cmd-J shows where \(names[0]) links to it", !link.isEmpty && isShown(link[0]) && view.selectedRange().location == NSMaxRange(link[0]) && highlighted() == link.map { (view.string as NSString).substring(with: $0) }, "\(link) \(highlighted())")
        if names[0] == "Far down" { shoot("51-backlink-far-down-light", dark: false) }
    }
    check("Cmd-J goes through every one of them", seen == Array(shown.dropFirst()), "\(seen)")
    press("k", [.command]); wait(0.1)
    check("Cmd-K goes back", names[0] == seen[seen.count - 2], "\(names)")
    press("[", [.command]); wait(0.1)
    check("Back returns to the note", names == ["Long showers"])
    press("b", [.command, .option]); wait(0.1)
    check("Option-Cmd-B again ends the search", workspace.bar.query.isEmpty && shown.count == workspace.store.count && names == ["Long showers"], workspace.bar.query)
    let count = views(in: workspace.focused).compactMap { $0 as? NSButton }.first { $0.title.hasSuffix("link here") && !$0.isHidden }
    count?.performClick(nil); wait(0.1)
    check("a click on the number of links lists them", workspace.bar.query == "[[Long showers]]")
    count?.performClick(nil); wait(0.1)
    check("a second click keeps them listed", count != nil && workspace.bar.query == "[[Long showers]]")
    escape(); wait(0.1)
    check("and Escape lists all notes again", workspace.bar.query.isEmpty && names == ["Long showers"])
    press("b", [.option]); press("b", [.command, .option]); wait(0.1)
    check("the list comes back if it was hidden", !workspace.list.isHidden && workspace.bar.query == "[[Long showers]]")
    press("b", [.command, .option]); wait(0.1)
    try workspace.store.trash("Far down.md"); workspace.reload()

    press("b", [.option]); wait(0.1)
    check("Option-B hides the list", workspace.list.isHidden && !text.contains("∫"))
    press("b", [.option]); wait(0.1)
    check("Option-B shows it again", !workspace.list.isHidden)
    let beforeHiding = text
    workspace.focused.text.setSelectedRange(NSRange(location: 2, length: 3))
    press("b", [.command]); wait(0.1)
    check("Cmd-B hides the list and leaves the selected text alone", workspace.list.isHidden && text == beforeHiding, text)
    press("b", [.command]); wait(0.1)
    check("Cmd-B shows it again", !workspace.list.isHidden && text == beforeHiding, text)

    open("Morning pages"); escape(); let unpinned = text
    workspace.togglePin(nil); wait(0.2)
    check("Pin to Top puts a note at the top by date created", shown.first == "Morning pages", "\(shown)")
    check("pinned notes have a group of their own", workspace.list.headings == ["Pinned", "Notes"], "\(workspace.list.headings)")
    press("g", [.command, .option]); wait(0.1)
    check("also with the notes grouped by topic", workspace.list.headings.first == "Pinned" && shown.first == "Morning pages" && shown.filter { $0 == "Morning pages" }.count == 1, "\(workspace.list.headings) \(shown)")
    shoot("54-pinned-topics-light", dark: false)
    press("g", [.command, .option]); wait(0.1)
    workspace.sortByModified(nil); wait(0.1)
    caret("Three"); type("x"); workspace.saveNow(); open("Letters"); type("y"); escape(); workspace.saveNow(); wait(0.1)
    check("and by last change", shown.first == "Morning pages", "\(shown)")
    shoot("53-pinned-light", dark: false)
    workspace.sortByCreated(nil)
    open("Morning pages"); escape(); workspace.togglePin(nil); wait(0.2)
    check("without pinned notes there are no headings", workspace.list.headings.isEmpty, "\(workspace.list.headings)")
    check("Unpin takes it away", shown.first != "Morning pages" && !text.contains("#pinned") && text.count == unpinned.count + 1, "\(shown) \(text)")

    open("Weekly plan"); escape(); wait(0.1)
    click("#work")
    check("clicking a tag puts it in the search and lists its notes", workspace.bar.query == "#work" && workspace.bar.isActive && Set(shown) == Set(workspace.store.find("#work", order: .created).map(\.title)) && shown.contains("Weekly plan"), "\(workspace.bar.query) \(shown)")
    shoot("54-tag-light", dark: false)
    escape(); wait(0.1)
    caret("#work"); press("\r", code: 36, [.command, .control]); wait(0.1)
    check("the open-link shortcut does the same on a tag", workspace.bar.query == "#work")
    escape(); wait(0.1)

    let link = workspace.current?.link
    check("the window tells other apps the note's link", link?.absoluteString == "offshoot://note/202406010800" && window.accessibilityDocument() == link?.absoluteString, "\(link?.absoluteString ?? "none")")
    open("Seeds"); escape(); wait(0.1)
    if let link { workspace.open(link) }; wait(0.1)
    check("a link from another app opens its note", names == ["Weekly plan"], "\(names)")
    check("the Help menu is the one macOS searches", app.helpMenu != nil && app.mainMenu!.items.last?.submenu === app.helpMenu)

    let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for x in 0..<400 { for y in 0..<200 { picture.setColor(NSColor(deviceRed: y < 100 ? 1 : 0, green: 0, blue: y < 100 ? 0 : 1, alpha: 1), atX: x, y: y) } }
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("media"), withIntermediateDirectories: true)
    try picture.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("media/two colours.png"))
    try "# Pictures\n\nBefore.\n\n> ![](media/two%20colours.png)\n\nAfter.\n\n![](media/missing.png)\n\nLast: ![](media/two colours.png)".write(to: folder.appendingPathComponent("Pictures.md"), atomically: true, encoding: .utf8)
    workspace.reload(); open("Pictures"); escape(); wait(0.6)
    let view = workspace.focused.text
    func frame(_ words: String) -> NSRect { view.frame(of: (text as NSString).range(of: words)) ?? .zero }
    shoot("55-pictures-light", dark: false)
    check("a picture makes room for itself", frame("After").minY - frame("Before").minY > 220, "\(frame("Before")) \(frame("After"))")
    check("a missing picture takes no room", frame("Last").minY - frame("missing").maxY < 40)
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    let scale = CGFloat(image.pixelsWide) / view.bounds.width
    func color(_ y: CGFloat) -> NSColor? { image.colorAt(x: Int((view.textContainerOrigin.x + 50) * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB) }
    let line = frame("two%20colours").minY + 25 // the frame also holds the room for the picture
    check("it is drawn the right way up below its line", color(line + 60)?.redComponent ?? 0 > 0.7 && color(line + 160)?.blueComponent ?? 0 > 0.7 && color(line + 160)?.redComponent ?? 1 < 0.5, "\(String(describing: color(line + 60))) \(String(describing: color(line + 160)))")
    check("a picture on the last line fits in the note", view.frame.height > frame("Last").maxY + 210, "\(view.frame.height) \(frame("Last"))")
    if let real = try? Data(contentsOf: output.appendingPathComponent("zettel_stats.png")) {
        try real.write(to: folder.appendingPathComponent("media/zettel_stats.png"))
        try "# A real picture\n\nBefore.\n\n> ![](media/zettel_stats.png)\n\nAfter.\n".write(to: folder.appendingPathComponent("A real picture.md"), atomically: true, encoding: .utf8)
        workspace.reload(); open("A real picture"); escape(); wait(0.8); shoot("56-real-picture-light", dark: false)
        open("Pictures"); escape(); wait(0.1)
    }
    let written = text; type("z"); press("z", [.command]); wait(0.1)
    check("typing beside pictures changes only the text", text == written)
}

// MARK: Going through links and opening them
do {
    func show(_ title: String) { workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.1) }
    escape(); wait(0.1)
    try "# Links\n\nSee [[Letters]] and [a page](https://example.com/a).\n\nAlso https://example.com/b, then #linked.\n\n---\nuid: [[209912312359]]\n".write(to: folder.appendingPathComponent("Links.md"), atomically: true, encoding: .utf8)
    workspace.reload(); show("Links"); escape(); wait(0.1)
    let view = workspace.focused.text
    func picked() -> String { (view.string as NSString).substring(with: view.selectedRange()) }
    view.setSelectedRange(NSRange(location: 0, length: 0))
    var seen: [String] = []
    for _ in 0..<4 { press("j", [.command, .control]); seen.append(picked()) }
    let links = ["[[Letters]]", "[a page](https://example.com/a)", "https://example.com/b"]
    check("Control-Cmd-J goes through links to notes and websites, then starts again", seen == links + [links[0]], "\(seen)")
    seen = []
    for _ in 0..<3 { press("k", [.command, .control]); seen.append(picked()) }
    check("Control-Cmd-K goes back through them", seen == links.reversed(), "\(seen)")
    press("o", [.command, .shift]); wait(0.1)
    check("Shift-Cmd-O opens the note a link goes to", names.last == "Letters", "\(names)")
    escape(); show("Links"); escape(); wait(0.1)
    let quiet = workspace.focused.text, before = quiet.string, count = workspace.store.count
    quiet.setSelectedRange(NSRange(location: 1, length: 0)); press("o", [.command, .shift]); wait(0.1)
    check("away from a link it does nothing", quiet.string == before && workspace.store.count == count && !workspace.bar.isActive)
}

// MARK: Iterating on a note
func checkIterating() {
    func put(_ name: String, _ text: String) { try! text.write(to: folder.appendingPathComponent(name + ".offshoot"), atomically: true, encoding: .utf8) }
    let source = "# Craft\n\nTalk with a friend:\n- Bakers start before dawn\n    - I never wake that early\n- What do I make?\n    - I enjoy baking bread on Sundays\n\n#topic/self"
    put("Craft", source); put("Free time", "# Free time\n\nHow do people spend their free time?\n\n#topic/self")
    workspace.reload(); workspace.textView(workspace.focused.text, openLink: "Craft", beside: false); escape(); wait(0.2); focusText()
    var draft: PaneView { workspace.focused.host ?? workspace.focused }
    var points: PaneView? { workspace.points(of: draft) }
    func page() -> Page { workspace.store.note(draft.file)!.page }
    func range(_ words: String, _ pane: PaneView) -> NSRange { (pane.text.string as NSString).range(of: words) }
    func isStruck(_ words: String) -> Bool {
        guard let points else { return false }
        let place = range(words, points)
        return place.length > 0 && points.text.textStorage!.attribute(.strikethroughStyle, at: place.location, effectiveRange: nil) != nil
    }
    func select(_ words: String, _ pane: PaneView) { window.makeFirstResponder(pane.text); pane.text.setSelectedRange(range(words, pane)); wait(0.05) }

    do { // One note is revised where it is.
        let count = workspace.store.count, view = draft.text, before = view.string
        view.setSelectedRange(NSRange(location: range("What do", draft).location, length: 0)); let caret = view.selectedRange()
        press("i", [.command, .shift]); wait(0.2)
        check("Shift-Cmd-I on one note stays in the note and makes no other", names == ["Craft"] && workspace.store.count == count && points == nil && view.string == before, "\(names) \(workspace.store.count - count)")
        check("the caret stays where it was, with nothing selected", window.firstResponder === view && view.selectedRange() == caret, "\(view.selectedRange()) \(caret)")
        let old = { let body = page().body; return (body.text as NSString).substring(with: body.writingRange) }()
        check("the old wording is beside it", draft.side?.mode == .wording && draft.side?.wording.string == old && draft.side!.frame.minX >= draft.frame.maxX - 1 && draft.side!.frame.width > 300, "\(String(describing: draft.side?.wording.string))")
        type("New. "); enter(); type("Another line. "); wait(0.4)
        check("and stays as it was while the new one is written", draft.side?.wording.string == old && draft.side?.wording.isEditable == false && window.firstResponder === view)
        shoot("92-old-wording-light", dark: false); shoot("92-old-wording")
        let new = view.string
        check("Return adds a line to the new wording", new.contains("New. \n") && new.contains("Another line. What do I make?"), new)
        escape(); wait(0.2)
        check("Escape keeps the new wording", view.string == new, view.string)
        focusText(); view.setSelectedRange(NSRange(location: range("Another", draft).location, length: 0))
        press("k", [.option]); wait(0.1)
        check("Option-K shows the old wording of the whole note", view.string == before, view.string)
        press("j", [.option]); wait(0.1)
        wait(0.3); check("with the old one in the note, the new one is beside it", { press("k", [.option]); wait(0.4); return draft.side?.wording.string.contains("Another line.") == true }(), "\(String(describing: draft.side?.wording.string))")
        press("j", [.option]); wait(0.4)
        check("Option-J shows the new one, and the tags are not part of either", view.string == new && new.hasSuffix("\n\n#topic/self"), view.string)
        press("i", [.command, .shift]); wait(0.1); press("k", [.option]); wait(0.1)
        check("a wording that was not changed is not kept", page().body.spans.compactMap(\.variants).map(\.count) == [2] && view.string == before, "\(page().body.spans.compactMap(\.variants).map(\.count))")
        press("e", [.command, .shift]); wait(0.1)
        wait(0.3); check("with one wording left, the side closes", draft.side == nil)
        do { // What he did: all the text selected, Command-E, a new version, typed over it, with a stop in between.
            view.setSelectedRange(page().body.writingRange); press("e", [.command]); wait(0.1); enter(); wait(0.2)
            check("a new version of several lines is a copy to change, beside the old one", view.string == before && view.selectedRange().length == 0 && draft.side?.wording.string == old, "\(view.selectedRange())")
            view.setSelectedRange(page().body.writingRange); type("I"); wait(0.1); escape(); wait(0.1)
            view.setSelectedRange(NSRange(location: Markdown.bodyStart(of: view.string) + 1, length: 0))
            for letter in "'m here." { type(String(letter)) }; enter(); type("Still here."); wait(0.2)
            let body = page().body
            check("all that is typed is in the new version", body.largePassage.map { (body.text as NSString).substring(with: body.spans[$0].range) } == "I'm here.\nStill here.", body.text)
            escape(); wait(0.2); check("Escape closes the old wording", draft.side == nil)
            workspace.toggleWording(nil); wait(0.2); check("and it can be shown again", draft.side?.wording.string == old)
            press("k", [.option]); wait(0.2); check("Option-K brings back all of the old text", view.string == before, view.string)
            press("j", [.option]); wait(0.2); press("i", [.command, .shift]); wait(0.2); type("Third. "); wait(0.4)
            let third = view.string, side = draft.side!
            func beside() -> String { side.wording.string }
            let second = beside()
            check("with three wordings the panel starts at the one before", second.contains("Still here.") && !second.contains("Third."), second)
            shoot("93-three-wordings-light", dark: false); shoot("93-three-wordings")
            side.onStep?(-1); wait(0.1); check("one step back shows the first of three", beside() == old && view.string == third, beside())
            shoot("93-first-wording-light", dark: false)
            type("More. "); wait(0.4); check("it stays there while the new wording is written", beside() == old && view.string.contains("More."), beside())
            side.onStep?(-1); wait(0.1); check("there is nothing before the first", beside() == old)
            press("l", [.option]); wait(0.1); check("Option-L goes to the panel", side.hasFocus)
            press("j", [.option]); wait(0.1); check("Option-J there goes forward, and the note stays", beside() == second && view.string.contains("More."), beside())
            press("j", [.option]); wait(0.1); check("the wording in the note is not shown twice", beside() == second)
            press("k", [.option]); wait(0.1); check("Option-K there goes back", beside() == old)
            press("h", [.option]); wait(0.1); check("Option-H returns to the note", window.firstResponder === view)
            escape(); wait(0.1); press("k", [.option]); wait(0.1); press("k", [.option]); wait(0.2); check("Option-K twice puts the first wording in the note", view.string == before, view.string)
            press("e", [.command, .shift]); wait(0.4)
        }
        check("Shift-Cmd-E keeps the one showing", page().body.spans.isEmpty && view.string == before && workspace.store.titled("Craft")?.place == .journal, view.string)
    }
    workspace.showDraft(try! workspace.store.startDraft(from: ["Craft.offshoot"])!.file); wait(0.2)
    guard let left = points else { return check("an essay started from a note shows its points", false, "\(names)") }
    check("the points open on the left of an empty draft", left.frame.maxX <= draft.frame.minX + 1 && left.text.string.contains("- Bakers start before dawn\n    - I never wake that early") && !draft.text.string.contains("Bakers"), "\(left.frame) \(draft.frame) \(draft.text.string)")
    check("the draft is a new essay, and the note is as it was", workspace.store.note(draft.file)?.place == .essays && draft.file != "Craft.offshoot" && workspace.store.titled("Craft")?.text == source)
    check("the caret is in the draft, ready to write", window.firstResponder === draft.text && draft.text.selectedRange().location == Markdown.bodyStart(of: draft.text.string))
    let essay = draft.file

    select("I never wake that early\n- What do I make?", left); press("\r", code: 36, [.command]); wait(0.1)
    check("Cmd-Return shows the chosen points above the new paragraph", draft.text.style.prompt?.text.string == "I never wake that early\nWhat do I make?" && window.firstResponder === draft.text, draft.text.style.prompt?.text.string ?? "none")
    check("nothing is crossed out until something is written", !isStruck("I never wake that early"))
    check("the points are lit meanwhile, and no longer selected", left.text.lit.count == 2 && left.text.selectedRange().length == 0, "\(left.text.lit)")
    shoot("90-iterate-start-light", dark: false)
    type("I kept what I enjoyed."); wait(0.1)
    check("writing crosses them out", isStruck("I never wake that early") && isStruck("What do I make?") && !isStruck("Bakers start") && !isStruck("I enjoy baking"))
    check("the points are not in the draft", draft.text.string.contains("\n\nI kept what I enjoyed.\n\n") && !draft.text.string.contains("What do I make"), draft.text.string)
    let line = draft.text.layoutManager!.lineFragmentUsedRect(forGlyphAt: draft.text.layoutManager!.glyphIndexForCharacter(at: range("I kept", draft).location), effectiveRange: nil)
    check("there is room for them above the paragraph", line.minY > 23 * 2 + 30, "\(line)")
    shoot("91-iterate-writing-light", dark: false); shoot("91-iterate-writing")
    enter(); enter(); wait(0.1)
    check("going on to a new paragraph takes them away", draft.text.style.prompt == nil && workspace.drafting == nil)
    type("A thought of its own."); wait(0.1)
    check("a paragraph written freely crosses out nothing more", !isStruck("Bakers start") && !isStruck("I enjoy baking"))
    draft.text.setSelectedRange(NSRange(location: range("kept", draft).location, length: 0)); wait(0.05)
    check("the caret in a paragraph lights up its points", left.text.lit.map { (left.text.string as NSString).substring(with: $0).trimmingCharacters(in: .whitespaces) } == ["- I never wake that early", "- What do I make?"], "\(left.text.lit)")
    window.makeFirstResponder(left.text); left.text.setSelectedRange(NSRange(location: range("What do", left).location, length: 0)); wait(0.05)
    check("and the caret in a point lights up its paragraph", draft.text.lit == [range("I kept what I enjoyed.", draft)], "\(draft.text.lit)")
    shoot("92-iterate-lit-light", dark: false)

    select("I kept what I enjoyed.", draft); press("\u{7f}", code: 51); wait(0.1)
    check("deleting the paragraph brings them back", !isStruck("I never wake that early") && !isStruck("What do I make?"))
    press("z", [.command]); wait(0.1)
    check("Cmd-Z crosses them out again", isStruck("I never wake that early") && draft.text.string.contains("I kept what I enjoyed."))

    select("Bakers start before dawn", left); press("x", [.command, .option]); wait(0.1)
    check("Option-Cmd-X crosses out a point by hand", isStruck("Bakers start before dawn") && !left.text.string.contains("~~"))
    press("x", [.command, .option]); wait(0.1)
    check("and brings it back", !isStruck("Bakers start before dawn"))
    left.text.setSelectedRange(NSRange(location: range("What do", left).location, length: 0))
    func arrow(_ code: UInt16) { // shaped like the keyboard's own
        let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: true)!
        key.flags = [.maskCommand, .maskControl, .maskSecondaryFn, .maskNumericPad]
        check("the menus know the key for moving lines", app.mainMenu!.performKeyEquivalent(with: NSEvent(cgEvent: key)!)); wait(0.1)
    }
    let unmovedPoints = left.text.string
    arrow(126); arrow(125)
    check("Control-Cmd-Up and then Down puts the lines back", left.text.string == unmovedPoints, left.text.string)
    arrow(126)
    check("an item moves up with what is under it, still crossed out", left.text.string.contains("- What do I make?\n    - I enjoy baking bread on Sundays\n- Bakers start before dawn\n    - I never wake that early") && isStruck("What do I make?"), left.text.string)
    check("the caret goes along", left.text.selectedRange().location == range("What do", left).location)

    // Dragging a bullet by its marker.
    func mouse(_ type: NSEvent.EventType, _ words: String, below: Bool = false) -> NSEvent {
        let glyph = left.text.layoutManager!.glyphIndexForCharacter(at: range(words, left).location), box = left.text.layoutManager!.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let place = NSPoint(x: left.text.textContainerOrigin.x + 3, y: left.text.textContainerOrigin.y + (below ? box.maxY - 4 : box.minY + 4))
        return NSEvent.mouseEvent(with: type, location: left.text.convert(place, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    left.text.mouseDown(with: mouse(.leftMouseDown, "- Bakers")); left.text.mouseDragged(with: mouse(.leftMouseDragged, "- What do"))
    shoot("93-iterate-drag-light", dark: false)
    left.text.mouseUp(with: mouse(.leftMouseUp, "- What do")); wait(0.1)
    check("dragging a bullet moves it with what is under it", left.text.string.contains("- Bakers start before dawn\n    - I never wake that early\n- What do I make?\n    - I enjoy baking"), left.text.string)

    // A drag that starts in the margin selects text, as it does everywhere else.
    func inMargin(_ type: NSEvent.EventType, _ words: String) -> NSEvent {
        let box = left.text.layoutManager!.lineFragmentRect(forGlyphAt: left.text.layoutManager!.glyphIndexForCharacter(at: range(words, left).location), effectiveRange: nil)
        let place = NSPoint(x: left.text.textContainerOrigin.x - 8, y: left.text.textContainerOrigin.y + box.midY)
        return NSEvent.mouseEvent(with: type, location: left.text.convert(place, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    let unmoved = left.text.string
    app.postEvent(inMargin(.leftMouseDragged, "- What do"), atStart: false); app.postEvent(inMargin(.leftMouseUp, "- What do"), atStart: false)
    left.text.mouseDown(with: inMargin(.leftMouseDown, "- Bakers")); wait(0.1)
    check("a drag from the margin selects and moves nothing", left.text.string == unmoved && left.text.selectedRange().length > 0, "\(left.text.selectedRange())")

    // Typing on an empty line must not move the text below it.
    window.makeFirstResponder(draft.text)
    func top(_ words: String) -> CGFloat { draft.text.layoutManager!.ensureLayout(for: draft.text.textContainer!); return draft.text.layoutManager!.lineFragmentRect(forGlyphAt: draft.text.layoutManager!.glyphIndexForCharacter(at: range(words, draft).location), effectiveRange: nil).minY }
    let below = top("A thought of its own.")
    draft.text.setSelectedRange(NSRange(location: range("A thought", draft).location - 1, length: 0)); type("x"); wait(0.05)
    check("typing on an empty line leaves the text below where it was", abs(top("A thought of its own.") - below) < 0.01, "\(top("A thought of its own.") - below)")
    press("\u{7f}", code: 51); wait(0.05)

    // The preview takes the place of the points, so the keyboard may not stay in them.
    window.makeFirstResponder(left.text)
    let page1 = folder.appendingPathComponent("preview.html"); try! "<p>x".write(to: page1, atomically: true, encoding: .utf8)
    workspace.openPageBeside(page1, of: draft); wait(0.2)
    check("a page over the points moves the keyboard to the draft", left.isHidden && window.firstResponder === draft.text, "hidden \(left.isHidden)")
    workspace.strip.setWeb(nil, for: draft); wait(0.1)
    check("closing it shows the points again", !left.isHidden && left.frame.maxX <= draft.frame.minX + 1)
    try! FileManager.default.removeItem(at: page1)

    window.makeFirstResponder(draft.text); press("i", [.command, .option]); wait(0.2)
    check("the next version starts empty, with the last one on the left", points?.text.string == "I kept what I enjoyed.\n\nA thought of its own." && !draft.text.string.contains("kept") && window.firstResponder === draft.text, points?.text.string ?? "none")
    select("I kept what I enjoyed.", points!); press("\r", code: 36, [.command]); type("I kept the joy."); wait(0.1)
    check("its paragraphs are crossed out like points", isStruck("I kept what I enjoyed.") && !isStruck("A thought of its own."))
    shoot("94-iterate-next-light", dark: false)
    workspace.showEarlierDraft(nil); wait(0.1)
    check("the points can be shown again", points?.text.string.contains("Bakers start") == true && isStruck("I never wake that early"))
    workspace.showLaterDraft(nil); wait(0.1)

    workspace.saveNow()
    let next = try! Workspace(folder: folder, defaults: defaults)
    let again = next.strip.panes.first { $0.part == .points }
    check("everything is there after a restart", again?.text.string == points?.text.string && next.store.note(essay)?.page == page(), "\(again?.text.string ?? "none")")
    next.window.close()
    press("i", [.command, .shift]); wait(0.1)
    check("Shift-Cmd-I hides the points", points == nil && workspace.strip.panes.count == 1)
    press("i", [.command, .shift]); wait(0.1)
    check("and shows them again", points != nil && workspace.strip.panes.count == 2)
    workspace.textView(draft.text, openLink: "Craft", beside: false); wait(0.1)
    check("another note in the pane has no points", workspace.strip.panes.count == 1 && names == ["Craft"], "\(names)")

    workspace.textView(draft.text, openLink: "Letters", beside: false); press("1", [.command]); wait(0.2) // the open note is not one of the two
    workspace.list.select([workspace.store.titled("Craft")!.file, workspace.store.titled("Free time")!.file]); press("i", [.command, .shift]); wait(0.2)
    check("two notes chosen together both come in", points?.text.string.contains("Bakers start") == true && points?.text.string.contains("free time?") == true, points?.text.string ?? "none")
    for title in ["Craft", "Free time"] { try! workspace.store.trash(workspace.store.titled(title)!.file) }
    let second = draft.file
    workspace.textView(draft.text, openLink: "Letters", beside: false); wait(0.1)
    for file in [essay, second] { try! workspace.store.trash(file) }
    try! workspace.store.save(); workspace.reload(); press("1", [.command]); wait(0.1); focusText()
}
checkIterating()

// MARK: Lines that move are drawn again
/// Return moves the lines below. All of them must be marked for drawing before the key press ends, or one can stay on screen where it was and show twice.
func checkMovedLines() {
    // Over 200 characters: a shorter note is drawn again whole at every key.
    let start = "# Moved\n\nA first paragraph that only makes the note longer, so that it is handled like the notes he writes and not like a new one.\n\nWords above.\n\n\n\nA line below.\n\nThe last paragraph, which is long enough to take up two lines in the pane, so that its second line is the one that would show twice after Return."
    try! start.write(to: folder.appendingPathComponent("Moved.offshoot"), atomically: true, encoding: .utf8)
    workspace.reload(); workspace.textView(workspace.focused.text, openLink: "Moved", beside: false); escape(); wait(0.2); focusText()
    let view = workspace.focused.text, manager = view.layoutManager!
    var marked: [NSRect] = [], isWatching = false
    let selector = NSSelectorFromString("setNeedsDisplayInRect:avoidAdditionalLayout:"), method = class_getInstanceMethod(NoteTextView.self, selector)!
    typealias Mark = @convention(c) (NSView, Selector, NSRect, Bool) -> Void
    let original = unsafeBitCast(method_getImplementation(method), to: Mark.self)
    let block: @convention(block) (NSView, NSRect, Bool) -> Void = { other, rect, avoids in
        if isWatching, other === view { marked.append(rect) }
        original(other, selector, rect, avoids)
    }
    class_replaceMethod(NoteTextView.self, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
    func lines() -> [String: CGFloat] {
        var found: [String: CGFloat] = [:]
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: view.textContainer!)) { rect, _, _, glyphs, _ in
            let words = (view.string as NSString).substring(with: manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { found[words] = rect.minY + view.textContainerOrigin.y }
        }
        return found
    }
    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "above.\n\n").location + 8, length: 0))
    type("Something"); window.displayIfNeeded(); wait(0.1)
    for (name, key) in [("Return", event("\r", 36, [])), ("Delete", event("\u{7f}", 51, []))] {
        let before = lines()
        marked = []; isWatching = true; window.sendEvent(key); isWatching = false
        let moved = lines().filter { before[$0.key] != nil && before[$0.key] != $0.value }
        let missed = moved.filter { line in !marked.contains { $0.minY <= line.value + 3 && $0.maxY >= line.value + 20 } }
        check("every line that \(name) moves is drawn again at once", moved.count >= 3 && missed.isEmpty, "moved \(moved.count), missed \(missed.keys.map { String($0.prefix(20)) }.sorted())")
        window.displayIfNeeded(); wait(0.05)
    }
    class_replaceMethod(NoteTextView.self, selector, unsafeBitCast(original, to: IMP.self), method_getTypeEncoding(method))
    let file = workspace.focused.file
    workspace.textView(view, openLink: "Letters", beside: false); wait(0.1)
    try! workspace.store.trash(file); try! workspace.store.save(); workspace.reload(); press("1", [.command]); wait(0.1); focusText()
}
checkMovedLines()

// MARK: Long paragraphs
/// Typing must not cost more as a paragraph grows: a key may change the style only where the text needs another one, and the spelling check may read only what is near.
func checkLongParagraphs() {
    func open(_ name: String, _ text: String) -> NoteTextView {
        try! text.write(to: folder.appendingPathComponent(name + ".offshoot"), atomically: true, encoding: .utf8)
        workspace.reload(); workspace.textView(workspace.focused.text, openLink: name, beside: false); escape(); wait(0.2); focusText()
        return workspace.focused.text
    }
    func attributes(_ view: NoteTextView) -> NSAttributedString { NSAttributedString(attributedString: view.textStorage!) }
    let sentence = "and then somme more words about nothing at all "

    // Whatever is typed, the style is the one the whole text would get afresh.
    var view = open("Styles", "# Styles\n\nWords with *bold*, _italic_, `code`, ~~gone~~, [[Letters]], #tag 👍 and https://example.com here. " + String(repeating: sentence, count: 6) + "\n\n- One *item*\n    - Two\n\n> A quote\n\nLast é 👍 line")
    view.isAutomaticSpellingCorrectionEnabled = false; view.isAutomaticTextReplacementEnabled = false
    var seed: UInt64 = 7, wrong = ""
    func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    for round in 0..<600 where wrong.isEmpty {
        let ns = view.string as NSString, place = ns.rangeOfComposedCharacterSequence(at: 10 + random(ns.length - 11)).location
        let length = random(3) == 0 ? min(random(9), ns.length - place) : 0
        let range = ns.rangeOfComposedCharacterSequences(for: NSRange(location: place, length: length)), text = ["*", "_", "a", " ", "`", "\n", "\n- ", "~~", "#", "👍", "[[", "]]", "words ", "> "][random(14)]
        view.insertText(text, replacementRange: length == 0 ? NSRange(location: place, length: 0) : range)
        let typed = attributes(view)
        view.textStorage!.setAttributes([:], range: NSRange(location: 0, length: view.textStorage!.length)); view.restyle()
        if !typed.isEqual(to: attributes(view)) { wrong = "round \(round), \(text.debugDescription) at \(place)" }
    }
    check("600 edits leave the style a fresh one would give", wrong.isEmpty, wrong)

    // One key in a long paragraph.
    view = open("Long paragraph", "# Long paragraph\n\n" + String(repeating: sentence, count: 90) + "*bold* end")
    let start = view.string, length = (start as NSString).length
    view.setSelectedRange(NSRange(location: length, length: 0)); wait(1)
    var styled = 0
    let watcher = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: view.textStorage!, queue: nil) { _ in
        if !view.textStorage!.editedMask.contains(.editedCharacters) { styled += view.textStorage!.editedRange.length }
    }
    type("a")
    check("a key in a long paragraph does not style the rest of it again", styled < 100, "\(styled) letters")
    NotificationCenter.default.removeObserver(watcher)
    let part = view.checkedPart(for: view.selectedRange())
    check("the spelling check reads only what is near", part.map { $0.length < 1000 && NSMaxRange($0) == length + 1 } == true, "\(String(describing: part))")
    check("and all of a short paragraph", view.checkedPart(for: NSRange(location: 3, length: 0)) == nil)
    func marks() -> [String] {
        var found: [String] = [], index = 0; let all = NSRange(location: 0, length: (view.string as NSString).length)
        while index < all.length {
            var run = NSRange()
            if (view.layoutManager!.temporaryAttribute(.spellingState, atCharacterIndex: index, longestEffectiveRange: &run, in: all) as? Int ?? 0) != 0 { found.append((view.string as NSString).substring(with: run)) }
            index = max(index + 1, NSMaxRange(run))
        }
        return found
    }
    type(" wordz here "); wait(1.5)
    let last = marks()
    check("a misspelled word typed there is marked", last.last == "wordz", "\(last.suffix(3)), \(last.count) marks")
    check("nothing else in the paragraph changed", view.string == start + "a wordz here ", String(view.string.suffix(40)))
    // Common typos are corrected once the word is finished.
    view.isAutomaticSpellingCorrectionEnabled = true
    func after(_ words: String) -> String { let at = view.selectedRange().location; type(words); wait(0.2); return (view.string as NSString).substring(with: NSRange(location: at, length: view.selectedRange().location - at)) }
    let typos = after("We recieve teh wierd freind, becuase thier seperate mail occured tommorow. I dont beleive it. ")
    check("common typos are corrected in a long paragraph", typos == "We receive the weird friend, because their separate mail occurred tomorrow. I don't believe it. ", typos)
    check("and stored that way", workspace.store.note(workspace.focused.file)?.text == view.string)
    let kept = after("My herdr worktree and zettel, `teh` and [[teh")
    check("other words, code and links stay as typed", kept.hasPrefix("My herdr worktree and zettel, `teh` and [[teh"), kept)
    escape(); view.insertText("]] ", replacementRange: view.selectedRange())
    let place = view.selectedRange().location
    type("untill "); let fixed = String(view.string.suffix(6))
    press("z", [.command]); wait(0.05)
    check("Cmd-Z gives back the word as it was typed", fixed == "until " && (view.string as NSString).substring(from: place) == "untill ", "\(fixed) \((view.string as NSString).substring(from: place))")
    view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0)); let again = after("untill ")
    check("and that word then stays", again == "untill ", again)
    type("whcih"); enter()
    check("Return finishes a word too", view.string.hasSuffix("which\n"), String(view.string.suffix(8)))
    let first = (view.string as NSString).range(of: "more").location
    view.setSelectedRange(NSRange(location: first, length: 0)); view.scrollRangeToVisible(view.selectedRange()); wait(0.2); type("qwrty "); wait(1.5)
    check("and one typed at the start is marked too", marks().contains("qwrty"), "\(marks().prefix(4))")
    let files = ["Styles", "Long paragraph"].compactMap { workspace.store.titled($0)?.file }
    workspace.textView(view, openLink: "Letters", beside: false); wait(0.1)
    for file in files { try! workspace.store.trash(file) }
    try! workspace.store.save(); workspace.reload(); press("1", [.command]); wait(0.1); focusText()
}
checkLongParagraphs()

// MARK: Command palette
do {
    let view = workspace.focused.text, before = text
    func open() { press("p", [.command, .shift]); wait(0.1) }
    func rows() -> [String] { workspace.palette?.list.choices.map(\.title) ?? [] }
    view.setSelectedRange(NSRange(location: 3, length: 0))
    open()
    check("Shift-Cmd-P opens the command palette", workspace.palette != nil && !rows().isEmpty)
    type("fade"); wait(0.1)
    check("typing finds a command, with its keys", workspace.palette?.list.choices.first == .init(title: "Fade or Bring Back", detail: "Draft", keys: "⇧⌘F"), "\(workspace.palette?.list.choices ?? [])")
    shoot("64-palette-light", dark: false); shoot("64-palette")
    escape(); wait(0.1)
    check("Escape closes it and changes nothing", workspace.palette == nil && window.firstResponder === view && view.selectedRange().location == 3 && text == before)
    open(); type("pin to"); enter(); wait(0.1)
    check("Return runs the command on the note", workspace.palette == nil && workspace.store.note(workspace.focused.file)?.isPinned == true && window.firstResponder === view)
    open(); type("unpin"); enter(); wait(0.1)
    check("a command is named for what it does now", workspace.store.note(workspace.focused.file)?.isPinned == false && text == before, text)
    open(); type("publish"); wait(0.1)
    check("a command that cannot run is grey", workspace.palette?.list.choices.first { $0.title == "Publish" }?.isOff == true, "\(rows())")
    enter(); wait(0.1)
    check("and Return does not run it", workspace.palette != nil)
    open()
    check("Shift-Cmd-P again closes it", workspace.palette == nil && window.firstResponder === view)
    open(); type("sidebar"); wait(0.1)
    check("related words find a command", rows().first == "Hide Note List", "\(rows())")
    escape(); wait(0.1)
    open(); type("zzzz"); wait(0.1)
    check("no match lists nothing", rows().isEmpty)
    // As in the app: the window's views see a shortcut before the menus do.
    let isTaken = window.performKeyEquivalent(with: event("2", 19, [.command])); wait(0.1)
    check("another command's shortcut closes it and is left to the menus", !isTaken && workspace.palette == nil)
    press("3", [.command]); wait(0.1)
    check("and then runs", workspace.place == .place(.ideas), "\(String(describing: workspace.place))")
    open(); type("group by"); enter(); wait(0.1)
    check("it can group the list", workspace.isGrouped, "open \(workspace.palette != nil), rows \(rows())")
    press("g", [.command, .option]); press("1", [.command]); wait(0.1); focusText()
}

// MARK: Recent notes
checkRecent()
checkBacklinkClicks()
checkPasteUndo()
checkOpening()

// MARK: Keyboard shortcuts
do {
    let view = workspace.focused.text, before = text
    view.setSelectedRange(NSRange(location: 3, length: 0))
    func toggle() { press("/", code: 44, [.command]); wait(0.1) }
    toggle()
    guard let panel = workspace.shortcuts else { check("the shortcuts open", false); finish() }
    let rows = panel.sections.flatMap(\.rows)
    func keys(_ title: String) -> String? { rows.first { $0.title == title }?.keys }
    check("the shortcuts show commands with their keys", keys("Open Link") == "⇧⌘O" && keys("Open Beside") == "⌘↩" && keys("Open in This Pane") == "⌃⌘↩" && keys("Next Link") == "⌃⌘J" && keys("Previous Link") == "⌃⌘K" && keys("Keyboard Shortcuts") == nil && keys("Find or Create") == "⌘L  ⌘O" && keys("Move to Trash") == "⇧⌘⌫", "\(rows)")
    let own = app.mainMenu!.items.compactMap(\.submenu).filter { $0 !== app.helpMenu }.flatMap(\.items).filter { $0.target === workspace }.map { $0.title.replacingOccurrences(of: "…", with: "") }
    check("every command of the app is listed", Set(own).isSubset(of: rows.map(\.title)), "\(Set(own).subtracting(rows.map(\.title)))")
    shoot("63-shortcuts-light", dark: false); shoot("63-shortcuts")
    escape(); wait(0.1)
    check("Escape closes them and puts the caret back", workspace.shortcuts == nil && window.firstResponder === view && view.selectedRange().location == 3 && text == before)
    toggle(); type("overflow"); wait(0.1)
    if let panel = workspace.shortcuts {
        check("typing searches the shortcuts", panel.found.flatMap(\.rows).map { "\($0.title) \($0.keys)" } == ["Show or Hide Overflow ⌥/", "Move Text to or from Overflow ⇧⌘X"] && text == before, "\(panel.found)")
        shoot("67-shortcuts-search-light", dark: false)
        panel.field.stringValue = "PANE new"; panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        check("words may come in any order", panel.found.flatMap(\.rows).map(\.title) == ["New Pane Beside", "New Pane Below"], "\(panel.found)")
        panel.field.stringValue = "zzz"; panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        check("nothing is found for nonsense", panel.found.isEmpty)
        for (words, title) in [("highlight", "Attach Highlight to Line"), ("quote", "Attach Highlight to Line"), ("selection", "Attach Highlight to Line"), ("web page", "Attach Highlight to Line"), ("sidebar", "Hide Note List"), ("delete", "Move to Trash")] {
            panel.field.stringValue = words; panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            check("the shortcuts find “\(title)” by “\(words)”", panel.found.flatMap(\.rows).contains { $0.title == title }, "\(panel.found)")
        }
    } else { check("the shortcuts open again", false) }
    escape(); wait(0.1)
    check("Escape then closes them, and nothing was typed in the note", workspace.shortcuts == nil && window.firstResponder === view && text == before)
    toggle(); toggle()
    check("the same shortcut closes them too", workspace.shortcuts == nil)
    toggle()
    let isOwn = window.performKeyEquivalent(with: event("/", 44, .command)); wait(0.1)
    check("and does not open them again", isOwn && workspace.shortcuts == nil)
    let hidden = workspace.list.isHidden
    toggle(); window.sendEvent(event("b", 11, .option)); wait(0.1)
    check("an Option shortcut pressed while they show works", workspace.shortcuts == nil && workspace.list.isHidden != hidden && text == before, "\(workspace.shortcuts == nil) \(workspace.list.isHidden)")
    press("b", [.option]); wait(0.1)
    toggle()
    let isTaken = window.performKeyEquivalent(with: event("l", 37, .command)); wait(0.1)
    check("a Cmd shortcut closes them and goes on to the menu", !isTaken && workspace.shortcuts == nil && window.firstResponder === view)
    press("l", [.command]); type("run"); wait(0.1)
    let button = views(in: window.contentView!).compactMap { $0 as? NSButton }.first { $0.toolTip?.hasPrefix("Keyboard Shortcuts") == true }
    button?.performClick(nil); wait(0.1)
    check("the question mark at the bottom right opens them", button?.image != nil && button!.frame.maxX > window.contentView!.bounds.width - 12 && button!.frame.maxY > window.contentView!.bounds.height - 12 && workspace.shortcuts != nil)
    escape(); wait(0.1)
    check("closing them returns to the search", workspace.bar.isActive && workspace.bar.query == "run", workspace.bar.query)
    let size = window.frame
    window.setContentSize(NSSize(width: 760, height: 420)); toggle()
    shoot("64-shortcuts-small", dark: false)
    check("they fit in the smallest window", workspace.shortcuts.map { panel in panel.subviews.allSatisfy { panel.bounds.contains($0.frame) } } == true)
    escape(); window.setFrame(size, display: true); escape(); wait(0.1)
}

// MARK: The width of the note list
do {
    let edge = views(in: window.contentView!).compactMap { $0 as? SideEdge }.first { $0.superview === window.contentView }!
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
        wait(0.05)
    }
    func drag(_ from: CGFloat, _ to: CGFloat) { mouse(.leftMouseDown, from); mouse(.leftMouseDragged, (from + to) / 2); mouse(.leftMouseDragged, to); mouse(.leftMouseUp, to) }
    func width() -> CGFloat { workspace.list.frame.width }
    check("the list starts at its usual width", width() == 300, "\(width())")
    drag(300, 220)
    check("dragging its edge makes the list narrower, and the notes wider", width() == 220 && workspace.strip.frame.minX == 220 && edge.frame.midX == 220, "\(width())")
    shoot("65-narrow-list-light", dark: false)
    press("b", [.option]); press("b", [.option]); wait(0.1)
    check("hiding and showing the list keeps the width", width() == 220)
    let next = try! Workspace(folder: folder, defaults: defaults)
    next.window.contentView!.layoutSubtreeIfNeeded()
    check("the width is the same after a restart", next.list.frame.width == 220, "\(next.list.frame.width)")
    next.window.close()
    drag(220, 20)
    check("the list cannot be dragged away", width() == 160, "\(width())")
    let bar = workspace.placeBar, chosen = workspace.place
    func fits() -> Bool {
        bar.layoutSubtreeIfNeeded()
        let names = Place.allCases.map(bar.frame(of:)), button = bar.subviews.last!.frame
        return names[0].minX >= 0 && zip(names, names.dropFirst()).allSatisfy { $0.maxX <= $1.minX } && names.last!.maxX <= button.minX
    }
    check("the narrowest list keeps the places apart from each other and from the button for all notes", Place.allCases.allSatisfy { bar.shown = .place($0); return fits() })
    drag(160, 235)
    for place in Place.allCases {
        bar.shown = .place(place)
        check("at the width Manan uses they are apart too, with \(place.title) chosen", fits(), "\(Place.allCases.map(bar.frame(of:)))")
    }
    bar.shown = .place(.reading); shoot("83-narrow-places-light", dark: false); shoot("83-narrow-places")
    bar.shown = chosen; drag(235, 160)
    drag(160, 1200)
    check("nor over the notes", width() == 600, "\(width())")
    let size = window.frame
    window.setContentSize(NSSize(width: 760, height: 420)); wait(0.1)
    check("a small window keeps room for the note", width() == 380, "\(width())")
    window.setFrame(size, display: true); wait(0.1)
    check("a larger window brings the chosen width back", width() == 600, "\(width())")
    mouse(.leftMouseDown, 600, clicks: 2); mouse(.leftMouseUp, 600, clicks: 2)
    check("a double click brings back the usual width", width() == 300 && defaults.double(forKey: "listWidth") == 300)

    // The overflow, on the other side
    while workspace.strip.panes.count > 1 { press("w", [.command]) }
    press("/", code: 44, [.option]); wait(0.1)
    let whole = window.contentView!.bounds.width, caret = window.firstResponder
    func side() -> CGFloat { workspace.strip.panes.first { $0.part == .overflow }?.frame.width ?? 0 }
    check("the overflow starts at its usual width", side() == 320, "\(side())")
    drag(whole - 318, whole - 238)
    check("dragging its edge makes it narrower, and the note wider", side() == 240 && workspace.strip.panes[0].frame.width == whole - 540, "\(side()) \(workspace.strip.panes[0].frame.width)")
    check("dragging does not move the keyboard", window.firstResponder === caret)
    press("/", code: 44, [.option]); press("/", code: 44, [.option]); wait(0.1)
    check("closing and opening it keeps the width", side() == 240, "\(side())")
    let again = try! Workspace(folder: folder, defaults: defaults)
    again.window.contentView!.layoutSubtreeIfNeeded()
    check("its width is the same after a restart, and the list keeps its own", again.strip.panes.last?.part == .overflow && again.strip.panes.last?.frame.width == 240 && again.list.frame.width == 300)
    again.window.close()
    drag(whole - 238, whole - 2)
    check("it cannot be dragged away", side() == 200, "\(side())")
    drag(whole - 198, 310)
    check("nor over the whole note", side() == 600, "\(side())")
    mouse(.leftMouseDown, whole - 598, clicks: 2); mouse(.leftMouseUp, whole - 598, clicks: 2)
    check("a double click brings back its usual width", side() == 320 && defaults.double(forKey: "overflowWidth") == 320, "\(side())")
    escape(); wait(0.1)
}

// MARK: Adding pictures
final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard, draggingLocation: NSPoint
    init(_ board: NSPasteboard, at place: NSPoint) { (draggingPasteboard, draggingLocation) = (board, place) }
    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
do {
    let board = NSPasteboard.general
    let kept = (board.pasteboardItems ?? []).map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } }
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 150, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for x in 0..<300 { for y in 0..<150 { bitmap.setColor(NSColor(deviceRed: 0, green: 0.6, blue: 0.6, alpha: 1), atX: x, y: y) } }
    let png = bitmap.representation(using: .png, properties: [:])!
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-check-pictures-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: outside) }
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let files = ["My cat (1).png", "Dog.png"].map { outside.appendingPathComponent($0) }, words = outside.appendingPathComponent("words.txt")
    try files.forEach { try png.write(to: $0) }
    try "words".write(to: words, atomically: true, encoding: .utf8)
    func canPaste() -> Bool { workspace.focused.text.validateUserInterfaceItem(NSMenuItem(title: "", action: #selector(NSText.paste(_:)), keyEquivalent: "")) }

    press("n", [.command]); type("Album"); enter(); enter(); type("Before."); wait(0.1)
    let start = text
    board.clearContents(); board.setData(png, forType: .png)
    check("Paste is offered for a copied screenshot", canPaste())
    press("v", [.command]); wait(0.9)
    let link = text.range(of: #"Before\.\n\n!\[\]\(media/pasted-\d{8}-\d{6}\.png\)\n\n$"#, options: .regularExpression)
    check("pasting a screenshot links to it on its own line", link != nil, text)
    let saved = text.components(separatedBy: "](").last?.components(separatedBy: ")").first ?? ""
    check("the picture is saved in the notes folder", (try? Data(contentsOf: folder.appendingPathComponent(saved))) == png, saved)
    check("the picture shows in the note", workspace.focused.text.style.images?.picture(saved)?.image != nil)
    check("the link is saved in the note", disk("Album")?.contains("![](\(saved))") == true, disk("Album") ?? "missing")
    type("After."); wait(0.1)
    check("writing goes on below the picture", text.hasSuffix(".png)\n\nAfter."), text)
    shoot("61-added-picture-light", dark: false)
    press("z", [.command]); press("z", [.command]); wait(0.1)
    check("undo takes the link out again", text == start, text)

    board.clearContents(); board.writeObjects(files as [NSURL])
    check("Paste is offered for picture files copied in Finder", canPaste())
    press("v", [.command]); wait(0.2)
    check("pasting two files links to both", text == start + "\n\n![](media/My-cat-1.png)\n\n![](media/Dog.png)\n\n", text)
    press("z", [.command]); wait(0.1)
    board.clearContents(); board.writeObjects([words as NSURL])
    press("v", [.command]); wait(0.1)
    check("a file that is not a picture is not copied", !FileManager.default.fileExists(atPath: folder.path + "/media/words.txt") && !text.contains("!["), text)
    while text != start, text.count > start.count { press("z", [.command]) }
    board.clearContents(); board.setData(png, forType: .png); board.setString("copied words", forType: .string)
    press("v", [.command]); wait(0.1)
    check("copied text that comes with a picture of it is pasted as text", text == start + "copied words", text)
    press("z", [.command]); wait(0.1)
    board.clearContents()
    board.writeObjects(kept.map { types in
        let item = NSPasteboardItem()
        for (type, data) in types { item.setData(data, forType: type) }
        return item
    })

    let drag = NSPasteboard(name: .init("offshoot-check-drag")), view = workspace.focused.text
    defer { drag.releaseGlobally() }
    drag.clearContents(); drag.writeObjects([files[1] as NSURL])
    let place = view.frame(of: (text as NSString).range(of: "Before"))!
    let info = Drag(drag, at: view.convert(NSPoint(x: place.minX + 1, y: place.midY), to: nil))
    check("the window accepts drags of pictures", Set(view.registeredDraggedTypes).isSuperset(of: [.fileURL, .png]), "\(view.registeredDraggedTypes)")
    check("a dragged picture is copied, and moved from nowhere", view.draggingEntered(info) == .copy && view.draggingUpdated(info) == .copy)
    check("dropping a picture links to it where it was dropped", view.performDragOperation(info) && text == "# Album\n\n![](media/Dog.png)\n\nBefore.", text)
    check("the dragged file stays where it was", FileManager.default.fileExists(atPath: files[1].path))
    press("z", [.command]); wait(0.1)
    check("undo takes a dropped picture out", text == start, text)
}

// MARK: A new pane from Option-L and Option-H
do {
    while workspace.strip.panes.count > 1 { press("w", [.command]) }
    press("o", [.command]); type("Letters"); enter(); escape(); wait(0.1)
    let notes = workspace.store.count, first = workspace.strip.panes[0], before = text
    press("l", [.option]); wait(0.1)
    check("Option-L with nothing on the right opens a pane and focuses the search", workspace.strip.panes.count == 2 && workspace.strip.panes[0] === first && workspace.focused === workspace.strip.panes[1] && workspace.bar.isActive && workspace.bar.query.isEmpty)
    shoot("57-new-pane-light", dark: false)
    press("l", [.option]); wait(0.1)
    check("Option-L again does not add another empty pane", workspace.strip.panes.count == 2)
    type("Long showers"); wait(0.1)
    check("searching shows the note in the new pane", names == ["Letters", "Long showers"] && first.text.string == before, "\(names)")
    enter(); wait(0.1)
    check("Return opens it there", names == ["Letters", "Long showers"] && window.firstResponder === workspace.strip.panes[1].text, "\(names)")
    press("h", [.option]); wait(0.1)
    check("Option-H then moves to the pane that is there", workspace.focused === first && names.count == 2)
    press("h", [.option]); wait(0.1)
    check("Option-H with nothing on the left opens a pane there", names.count == 3 && workspace.focused === workspace.strip.panes[0] && workspace.strip.panes[1] === first && workspace.bar.isActive)
    type("Weekly"); wait(0.1); escape(); wait(0.1)
    check("Escape closes the new pane and goes back", names == ["Letters", "Long showers"] && workspace.focused === first && window.firstResponder === first.text && workspace.bar.query.isEmpty, "\(names)")
    press("h", [.option]); press("l", [.option]); wait(0.1)
    check("moving away from an empty new pane closes it", names == ["Letters", "Long showers"] && workspace.focused === first, "\(names)")
    press("h", [.option]); press("w", [.command]); wait(0.1)
    check("Cmd-W closes only the new pane", names == ["Letters", "Long showers"], "\(names)")
    check("none of this leaves an empty note", workspace.store.count == notes, "\(notes) \(workspace.store.count)")
    press("l", [.option]); wait(0.05); press("l", [.option]); wait(0.05); type("A note made in a new pane"); enter(); wait(0.1)
    check("a name that does not exist creates the note in the new pane", names == ["Letters", "Long showers", "A note made in a new pane"] && window.firstResponder === workspace.strip.panes[2].text, "\(names)")
    press("w", [.command]); press("w", [.command]); wait(0.1)
}

// MARK: Panes above each other
do {
    func frames() -> [NSRect] { workspace.strip.panes.map(\.frame) }
    let height = { workspace.strip.bounds.height }
    while workspace.strip.panes.count > 1 { press("w", [.command]) }
    press("o", [.command]); type("Letters"); enter(); escape(); wait(0.1)
    let first = workspace.strip.panes[0], notes = workspace.store.count
    press("d", [.command]); wait(0.1)
    check("Cmd-D opens the same note in a full-height pane on the right", names == ["Letters", "Letters"] && window.firstResponder === workspace.focused.text && workspace.strip.columns.map(\.count) == [1, 1] && workspace.strip.panes[0] === first && workspace.focused === workspace.strip.panes[1] && !workspace.bar.isActive && workspace.focused.frame.minX > first.frame.minX && workspace.focused.frame.minY == first.frame.minY && workspace.focused.frame.height == height(), "\(frames())")
    check("with the caret at the same place", workspace.focused.text.selectedRange() == first.text.selectedRange())
    let unsplit = text
    type("q"); wait(0.1)
    check("writing in one shows in both", text != unsplit && first.text.string == text)
    press("z", [.command]); wait(0.1)
    check("undo changes both back", text == unsplit && first.text.string == unsplit, text)
    press("o", [.command]); type("Board games"); enter(); wait(0.1)
    check("the search changes the note in the new pane only", names == ["Letters", "Board games"], "\(names)")
    press("h", [.option, .shift]); press("d", [.command]); wait(0.1); press("o", [.command]); type("Weekly plan"); enter(); wait(0.1)
    check("Cmd-D opens it directly beside the pane in use", names == ["Letters", "Weekly plan", "Board games"], "\(names)")
    press("w", [.command]); wait(0.1)
    while workspace.focused === first { press("l", [.option, .shift]) }
    press("w", [.command]); wait(0.1)
    press("d", [.command, .shift]); wait(0.1)
    check("Shift-Cmd-D opens the same note below", names == ["Letters", "Letters"] && workspace.strip.columns.map(\.count) == [2] && workspace.strip.panes[0] === first && !workspace.bar.isActive && first.frame.maxY == workspace.focused.frame.minY && workspace.focused.frame.maxY == height(), "\(frames())")
    press("o", [.command]); type("Long showers"); enter(); wait(0.1)
    check("the note found opens in it", names == ["Letters", "Long showers"] && window.firstResponder === workspace.strip.panes[1].text, "\(names)")
    let before = text
    press("k", [.option, .shift]); wait(0.1)
    check("Option-Shift-K moves up", workspace.focused === first && text == first.text.string)
    press("j", [.option, .shift]); wait(0.1)
    check("Option-Shift-J moves down", workspace.focused === workspace.strip.panes[1] && text == before)
    press("j", [.option, .shift]); press("h", [.option, .shift]); wait(0.1)
    check("at the edge they do nothing", workspace.strip.panes.count == 2 && workspace.focused === workspace.strip.panes[1] && !workspace.bar.isActive && text == before)
    press("k", [.option]); wait(0.1)
    check("Option-K moves up too", workspace.focused === first && text == first.text.string)
    press("j", [.option]); wait(0.1)
    check("Option-J moves down too", workspace.focused === workspace.strip.panes[1] && text == before)
    press("j", [.option]); wait(0.1)
    check("at the edge Option-J does nothing", workspace.strip.panes.count == 2 && workspace.focused === workspace.strip.panes[1] && text == before)
    do { // In text with versions they switch versions, and stay in the pane
        let view = workspace.focused.text, kept = workspace.focused
        view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "nobody").location + 2, length: 0))
        press("e", [.command]); enter(); wait(0.1); type("somebody"); enter(); wait(0.1)
        check("a version was made", text.contains("somebody"), text)
        view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "somebody").location + 2, length: 0))
        press("k", [.option]); wait(0.1)
        check("in text with versions Option-K switches the version and stays in the pane", workspace.focused === kept && text.contains("nobody") && !text.contains("somebody"), text)
        press("j", [.option]); wait(0.1)
        check("and Option-J switches it back", workspace.focused === kept && text.contains("somebody"), text)
        view.setSelectedRange(NSRange(location: 1, length: 0)); press("k", [.option]); wait(0.1)
        check("outside that text Option-K moves between panes again", workspace.focused === first)
        press("j", [.option]); wait(0.1)
        for _ in 0..<40 where text != before { press("z", [.command]) }
        check("undo takes the version back", text == before, text)
    }
    press("k", [.option, .shift]); press("d", [.command, .shift]); wait(0.1); press("o", [.command]); type("Weekly plan"); enter(); wait(0.1)
    check("Shift-Cmd-D in a stack opens directly below the pane in use", names == ["Letters", "Weekly plan", "Long showers"] && workspace.strip.columns.map(\.count) == [3] && workspace.focused === workspace.strip.panes[1], "\(names)")
    press("l", [.option]); wait(0.1); type("Board games"); enter(); wait(0.1)
    check("Option-L from a stack opens a full-height pane on the right", names.last == "Board games" && workspace.strip.columns.map(\.count) == [3, 1] && workspace.focused.frame.height == height(), "\(names) \(frames())")
    press("b", [.command, .option]); wait(0.1)
    shoot("58-stacked-light", dark: false); shoot("58-stacked")
    press("h", [.option, .shift]); wait(0.1)
    check("Option-Shift-H moves left", workspace.strip.columns[0].contains(workspace.focused))
    press("l", [.option, .shift]); wait(0.1)
    check("Option-Shift-L moves right", workspace.focused === workspace.strip.panes[3])
    workspace.saveNow()
    let reopened = try Workspace(folder: folder, defaults: defaults)
    check("the stack is there after a restart", reopened.strip.columns.map(\.count) == [3, 1] && reopened.strip.panes.map { reopened.store.note($0.file)!.title } == names)
    reopened.window.close()
    press("w", [.command]); wait(0.1)
    while workspace.focused !== first { press("k", [.option, .shift]) }
    press("w", [.command]); wait(0.1)
    check("closing the top pane gives its place to the next", names == ["Weekly plan", "Long showers"] && workspace.strip.columns.map(\.count) == [2] && frames()[0].minY == 0 && frames()[1].maxY == height(), "\(names) \(frames())")
    press("d", [.command]); wait(0.1)
    check("a note opened beside a stack gets its own column", workspace.strip.columns.map(\.count) == [2, 1] && workspace.focused === workspace.strip.panes[2])
    press("w", [.command]); wait(0.1)
    press("d", [.command, .shift]); wait(0.1); press("w", [.command]); wait(0.1)
    check("Cmd-W closes a split in a stack and keeps the note", names == ["Weekly plan", "Long showers"] && workspace.store.count == notes, "\(names)")
    press("1", [.command]); wait(0.1)
    do { // The search bar goes with the pane in use
        while workspace.strip.panes.count > 1 { press("w", [.command]) }
        workspace.textView(workspace.focused.text, openLink: "Why running calms me", beside: false); wait(0.1)
        press("d", [.command]); press("o", [.command]); type("Long showers"); enter(); wait(0.1)
        press("h", [.option]); wait(0.1)
        func links(_ title: String) -> Set<String> { Set(workspace.store.backlinks(to: workspace.store.titled(title)!.file).map(\.title) + [title]) }
        check("going to a pane puts its note in the search, with the notes that link to it", workspace.bar.query == "[[Why running calms me]]" && Set(shown) == links("Why running calms me") && shown.first == "Why running calms me", "\(workspace.bar.query) \(shown)")
        press("l", [.option]); wait(0.1)
        check("and so does going to the other", workspace.bar.query == "[[Long showers]]" && Set(shown) == links("Long showers") && workspace.list.selectedRow == 0, "\(workspace.bar.query) \(shown)")
        press("j", [.command]); wait(0.1)
        check("Cmd-J then shows a note that links there, in this pane", names[0] == "Why running calms me" && names[1] == shown[1] && workspace.bar.query == "[[Long showers]]", "\(names)")
        press("[", [.command]); wait(0.1)
        press("/", code: 44, [.option]); wait(0.1)
        check("a note's overflow keeps the search", workspace.focused.part == .overflow && workspace.bar.query == "[[Long showers]]", workspace.bar.query)
        escape(); wait(0.1); escape(); wait(0.1)
        check("Escape still lists every note", workspace.bar.query.isEmpty && shown.count == workspace.store.count)
        press("w", [.command]); wait(0.1)
        check("closing a pane shows the note of the pane that is left", names == ["Why running calms me"] && workspace.bar.query == "[[Why running calms me]]", "\(names) \(workspace.bar.query)")
        workspace.textView(workspace.focused.text, openLink: "Long showers", beside: false); press("[", [.command]); wait(0.1)
        check("Back changes the search too", names == ["Why running calms me"] && workspace.bar.query == "[[Why running calms me]]", "\(names) \(workspace.bar.query)")
        press("l", [.option]); type("Board games"); enter(); wait(0.1)
        check("a note chosen for a new pane is in the search", workspace.bar.query == "[[Board games]]" && names.last == "Board games", workspace.bar.query)
        press("r", [.command]); window.firstResponder.flatMap { $0 as? NSTextView }?.selectAll(nil); type("Games on a board"); enter(); wait(0.2)
        check("renaming the note keeps it in the search", names.last == "Games on a board" && workspace.bar.query == "[[Games on a board]]" && shown.first == "Games on a board", "\(names) \(workspace.bar.query) \(shown)")
        press("r", [.command]); window.firstResponder.flatMap { $0 as? NSTextView }?.selectAll(nil); type("Board games"); enter(); wait(0.2)
        press("w", [.command]); wait(0.1)
        let extra = try workspace.store.create(title: "Soon gone"); try workspace.store.save(); let total = workspace.store.count
        workspace.textView(workspace.focused.text, openLink: "Soon gone", beside: false); wait(0.1)
        let all = workspace.store.listed("", order: .created).map(\.title), next = all[min(all.firstIndex(of: "Soon gone")! + 1, all.count - 1)]
        workspace.trashNote(nil); wait(0.1)
        check("deleting the note in the search goes to the next note, and lists every note", workspace.store.note(extra.file) == nil && names == [next] && workspace.bar.query.isEmpty && workspace.store.count == total - 1 && shown.count == total - 1, "\(names) \(next) \(workspace.bar.query)")
    }
    checkAddingLink()
    do { // Strikethrough
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false)
        let view = workspace.focused.text, before = text
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        type("\n\n1. ~~Built [[Letters]] once~~ (done), ~ 5 ~ 6, ~~ not ~~")
        func struck(_ words: String) -> Bool {
            let range = (text as NSString).range(of: words)
            return range.length > 0 && (range.location..<NSMaxRange(range)).allSatisfy { view.textStorage!.attribute(.strikethroughStyle, at: $0, effectiveRange: nil) != nil }
        }
        check("text between ~~ is struck through, with the link in it", struck("Built [[Letters]] once"))
        check("nothing else is struck through", !struck("~~B") && !struck("(done)") && !struck("5") && !struck("not"))
        shoot("70-strikethrough-light", dark: false)
        view.setSelectedRange((text as NSString).range(of: "(done)"))
        press("x", [.command, .option]); wait(0.1)
        check("Option-Cmd-X strikes the selection through", text.contains("~~(done)~~") && struck("(done)"), text)
        press("x", [.command, .option]); wait(0.1)
        check("again takes it off", text.contains("~~ (done), ") && !struck("(done)"), text)
        view.setSelectedRange((text as NSString).range(of: "~~Built")); type("Built"); wait(0.1)
        check("deleting the marks takes the line away", !struck("Built"), text)
        view.selectAll(nil); type(before); wait(0.1)
    }
    do { // Every edge between panes can be dragged
        while workspace.strip.panes.count > 1 { press("w", [.command]) }
        let strip = workspace.strip
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: strip.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
            wait(0.03)
        }
        func drag(_ from: NSPoint, _ x: CGFloat, _ y: CGFloat = 0) {
            mouse(.leftMouseDown, from); mouse(.leftMouseDragged, NSPoint(x: from.x + x / 2, y: from.y + y / 2)); mouse(.leftMouseDragged, NSPoint(x: from.x + x, y: from.y + y)); mouse(.leftMouseUp, NSPoint(x: from.x + x, y: from.y + y))
        }
        func double(_ at: NSPoint) { for clicks in 1...2 { mouse(.leftMouseDown, at, clicks: clicks); mouse(.leftMouseUp, at, clicks: clicks) } } // macOS sends a second click to the view that got the first
        /// Whether the panes fill the row without gaps or overlaps.
        func isWhole() -> Bool {
            let area = strip.panes.reduce(0) { $0 + $1.frame.width * $1.frame.height }
            return area == strip.bounds.width * strip.bounds.height
        }
        let whole = strip.bounds.width, tall = strip.bounds.height
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false)
        press("d", [.command]); wait(0.1)
        check("Cmd-D gives both panes half", frames().map(\.width) == [whole / 2, whole / 2], "\(frames())")
        let caret = window.firstResponder, words = text
        for near in [-3, 3] as [CGFloat] {
            let start = strip.panes[1].frame.minX
            drag(NSPoint(x: start + near, y: 300), 90)
            check("the edge between them moves with the mouse, from \(near < 0 ? "its left" : "its right")", frames()[0].width == start + 90 && isWhole(), "\(frames())")
        }
        check("dragging leaves the caret and text alone", window.firstResponder === caret && text == words)
        shoot("68-resized-light", dark: false)
        press("d", [.command, .shift]); wait(0.1)
        let right = strip.panes[1].frame.minX
        check("Shift-Cmd-D halves the pane it splits, and its column keeps its width", right == whole / 2 + 180 && frames()[1].height == tall / 2 && frames()[2].height == tall / 2 && frames()[0].height == tall, "\(frames())")
        drag(NSPoint(x: right + 100, y: tall / 2), 0, 120)
        check("the edge between panes above each other moves too", frames()[1].height == tall / 2 + 120 && frames()[2].minY == tall / 2 + 120 && frames()[0].height == tall && isWhole(), "\(frames())")
        drag(NSPoint(x: right, y: 100), -60)
        check("the edge beside them moves both", frames()[1].minX == right - 60 && frames()[2].minX == right - 60 && isWhole(), "\(frames())")
        shoot("69-resized-stack-light", dark: false)
        let chosen = frames()
        let next = try Workspace(folder: folder, defaults: defaults)
        next.window.contentView!.layoutSubtreeIfNeeded()
        check("the sizes are the same after a restart", next.strip.panes.map(\.frame) == chosen, "\(next.strip.panes.map(\.frame)) \(chosen)")
        next.window.close()
        press("/", code: 44, [.option]); wait(0.1)
        let over = strip.panes.last!
        check("an overflow in a column keeps the sizes of the panes around it", over.part == .overflow && over.frame.width == 320 && over.frame.maxX == whole && frames()[1].height == chosen[1].height, "\(frames())")
        let first = frames()[0].width, edge = over.frame.minX
        drag(NSPoint(x: edge, y: over.frame.midY), 40)
        check("dragging its edge changes only it and its note", over.frame.width == 280 && frames()[0].width == first && strip.panes[2].frame.maxX == edge + 40, "\(frames())")
        double(NSPoint(x: over.frame.minX, y: over.frame.midY))
        check("a double click brings the overflow back to its usual width", over.frame.width == 320 && frames()[0].width == first, "\(frames())")
        escape(); wait(0.1)
        double(NSPoint(x: frames()[1].minX, y: 100)); double(NSPoint(x: frames()[1].minX + 100, y: frames()[2].minY))
        check("a double click makes the two sides equal", frames()[0].width == whole / 2 && frames()[1].height == tall / 2 && isWhole(), "\(frames())")
        drag(NSPoint(x: whole / 2, y: 100), -2000); drag(NSPoint(x: frames()[1].minX + 300, y: tall / 2), 0, 2000)
        check("no pane can be dragged away", frames()[0].width == 200 && frames()[2].height == 100 && isWhole(), "\(frames())")
        drag(NSPoint(x: 200, y: 100), 100)
        let size = window.frame
        window.setContentSize(NSSize(width: 760, height: 420)); wait(0.1); window.setFrame(size, display: true); wait(0.1)
        check("a smaller window and back keeps the sizes", frames()[0].width == 300, "\(frames())")
        press("w", [.command]); wait(0.1)
        press("d", [.command]); wait(0.1)
        check("a new pane still gets a fair share", strip.panes.count == 3 && frames().map(\.width).reduce(0, +) >= whole && abs(frames()[2].width - strip.panes.map(\.frame.width).reduce(0, +) / 3) <= 1, "\(frames())")
        while strip.panes.count > 1 { press("w", [.command]) }
        check("one pane fills the row again", frames() == [strip.bounds], "\(frames())")
    }
    do { // The search lines up with the window's buttons
        window.contentView!.layoutSubtreeIfNeeded()
        let button = window.standardWindowButton(.closeButton)!, middle = window.frame.height - button.convert(button.bounds, to: nil).midY
        /// The middle of a capital letter as drawn in a field, from the top of the window.
        func letters(_ field: NSTextField) -> CGFloat {
            let old = field.stringValue
            defer { field.stringValue = old }
            field.stringValue = "HHHH"
            let image = field.bitmapImageRepForCachingDisplay(in: field.bounds)!
            field.cacheDisplay(in: field.bounds, to: image)
            let rows = (0..<image.pixelsHigh).filter { y in (0..<image.pixelsWide).contains { (image.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.5 } }
            guard let first = rows.first, let last = rows.last else { return -1 }
            let scale = CGFloat(image.pixelsHigh) / field.bounds.height
            let top = window.frame.height - field.convert(field.bounds, to: nil).maxY
            return top + CGFloat(first + last + 1) / 2 / scale
        }
        let places = views(in: workspace.bar).compactMap { $0 as? NSTextField }.map(letters)
        check("the search and the count are level with the window's buttons", places.count == 2 && places.allSatisfy { abs($0 - middle) <= 0.75 }, "buttons \(middle), text \(places)")
    }
    do { // Bold and italic
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false)
        let view = workspace.focused.text, before = text
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        type("\n\nOne *strong* and **older** and _slanted here_ and _*bothways*_ and *also _within_ it*, not some_file_name, 2 * 3 * 4, `*code*` or https://a.com/_path_/x.")
        func look(_ words: String) -> String {
            let font = view.textStorage!.attribute(.font, at: (text as NSString).range(of: words).location, effectiveRange: nil) as! NSFont, name = font.fontName.lowercased()
            return (name.contains("bold") ? "bold" : "") + (name.contains("italic") || name.contains("oblique") ? "italic" : "")
        }
        let looks = ["strong", "older", "slanted", "bothways", "also", "within", "file", "3 *", "code", "path"].map(look)
        check("*text* is bold and _text_ is italic, and both can be combined", looks == ["bold", "bold", "italic", "bolditalic", "bold", "bolditalic", "", "", "", ""], "\(looks)")
        shoot("73-bold-light", dark: false)
        view.setSelectedRange((text as NSString).range(of: "One")); workspace.toggleBold(nil); wait(0.05)
        check("Bold puts single asterisks around the selection", text.contains("*One* *strong*"), text)
        workspace.toggleBold(nil); view.setSelectedRange((text as NSString).range(of: "older")); workspace.toggleBold(nil); wait(0.05)
        check("and takes either kind away", text.contains("One *strong* and older and"), text)
        view.setSelectedRange((text as NSString).range(of: "One")); press("i", [.command]); wait(0.05)
        check("Cmd-I uses underscores", text.contains("_One_ *strong*"), text)
        view.selectAll(nil); type(before); wait(0.1)
    }
    do { // The four places
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); escape(); press("1", [.command]); wait(0.1)
        let list = workspace.list, view = workspace.focused.text, before = text
        func place(_ title: String) -> Place? { workspace.store.titled(title)?.place }
        let date = workspace.store.titled("Letters")!.modified, count = shown.count, row = list.selectedRow!, below = shown[row + 1]
        view.setSelectedRange(NSRange(location: 4, length: 0))
        press("m", [.command, .shift]); wait(0.1)
        check("Shift-Cmd-M asks where the note goes", workspace.placePicker?.list.choices.map(\.title) == ["J  Journal", "R  Reading", "I  Ideas", "E  Essays", "L  Lists"], "\(workspace.placePicker?.list.choices.map(\.title) ?? [])")
        shoot("80-move-light", dark: false); shoot("80-move")
        type("i"); wait(0.1)
        check("one letter moves it", place("Letters") == .ideas && text == before.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n#place/ideas" + (before.hasSuffix("\n") ? "\n" : ""), text)
        check("the caret stays, and the list still shows the journal without it", window.firstResponder === view && view.selectedRange().location == 4 && workspace.place == .place(.journal) && shown.count == count - 1 && !shown.contains("Letters"), "\(shown)")
        check("it says so, and the note keeps its date", workspace.toast.text == "Moved to Ideas" && abs(workspace.store.titled("Letters")!.modified.timeIntervalSince(date)) < 1, workspace.toast.text)
        shoot("81-moved-light", dark: false)
        press("z", [.command]); wait(0.1)
        check("Cmd-Z moves it back", place("Letters") == .journal && text == before && shown.count == count, text)
        press("m", [.command, .shift]); wait(0.05); escape(); wait(0.05)
        check("Escape moves nothing", place("Letters") == .journal && workspace.placePicker == nil && window.firstResponder === view)
        workspace.move([workspace.focused.file], to: .ideas); press("j", [.command]); wait(0.1)
        check("after a move, Cmd-J goes on with the next note", names == [below], "\(names) \(below)")
        let next = shown[list.selectedRow! + 1]
        press("m", [.command, .shift]); wait(0.05); type("l"); wait(0.1)
        check("while stepping, the next note is shown at once", place(below) == .lists && names == [next], "\(names) \(next)")
        press("3", [.command]); wait(0.1)
        check("Cmd-2 shows the ideas", workspace.place == .place(.ideas) && shown == ["Letters"], "\(shown)")
        press("5", [.command]); wait(0.1)
        check("Cmd-4 shows the lists", shown == [below], "\(shown)")
        press("4", [.command]); wait(0.1)
        check("a place can be empty", shown.isEmpty)
        press("6", [.command]); wait(0.1)
        check("Cmd-6 shows the notes of every place", workspace.place == .all && workspace.placeBar.shown == .all && list.notes.count == workspace.store.count && shown.contains("Letters") && shown.contains(below), "\(shown)")
        press("g", [.command, .option]); wait(0.1)
        check("Option-Cmd-G groups all of them by topic", workspace.isGrouped && !list.headings.isEmpty && list.notes.count == workspace.store.count, "\(list.headings)")
        shoot("84-all-notes-light", dark: false); shoot("84-all-notes")
        press("g", [.command, .option]); wait(0.1)
        do {
            let next = try Workspace(folder: folder, defaults: defaults)
            check("all notes are shown again after a restart", next.place == .all && next.list.notes.count == workspace.store.count)
            next.window.close()
        }
        press("4", [.command]); wait(0.1)
        workspace.showSearch(nil); type("letters"); wait(0.1)
        check("a search looks in every place", shown.contains("Letters") && workspace.placeBar.shown == nil, "\(shown)")
        escape(); press("3", [.command]); press("g", [.command, .option]); wait(0.1)
        check("Option-Cmd-G groups only the notes of this place", workspace.place == .place(.ideas) && workspace.isGrouped && list.headings == ["No topic yet"] && shown == ["Letters"], "\(list.headings) \(shown)")
        press("1", [.command]); wait(0.1)
        check("another place keeps its own setting", list.headings.isEmpty && !workspace.isGrouped)
        press("3", [.command]); wait(0.1)
        check("and the first is still grouped", list.headings == ["No topic yet"])
        press("g", [.command, .option]); wait(0.1)
        check("Option-Cmd-G again ungroups it", list.headings.isEmpty && shown == ["Letters"])
        press("1", [.command]); wait(0.1)
        // Two notes dropped on a name.
        let two = Array(list.notes.suffix(2)), board = NSPasteboard(name: .init("offshoot-check-notes-\(getpid())"))
        board.clearContents()
        board.writeObjects(two.map { note in let item = NSPasteboardItem(); item.setString(note.file, forType: PlaceBar.dragged); return item })
        let bar = workspace.placeBar, name = bar.frame(of: .essays), drag = Drag(board, at: bar.convert(NSPoint(x: name.midX, y: name.midY), to: nil))
        check("a place takes notes dragged onto it", bar.draggingEntered(drag) == .move && bar.target == .essays)
        check("and moves them all", bar.performDragOperation(drag) && two.allSatisfy { place($0.title) == .essays } && workspace.toast.text == "Moved 2 notes to Essays", workspace.toast.text)
        focusText(); press("z", [.command]); wait(0.1)
        check("one Cmd-Z takes both back", two.allSatisfy { place($0.title) == .journal })
        list.select(two.map(\.file)); press("m", [.command, .shift]); wait(0.05); type("e"); wait(0.1)
        check("notes selected together move together", two.allSatisfy { place($0.title) == .essays })
        for note in workspace.store.find("", order: .created) where note.place != .journal { _ = try workspace.store.move(note.file, to: .journal) }
        try workspace.store.save(); workspace.reload(); press("1", [.command]); wait(0.1)
    }
    do { // Topics and the index
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); wait(0.1)
        let list = workspace.list, all = workspace.store.find("", order: .created).count
        func topic(_ title: String) -> String? { workspace.store.titled(title)?.topic }
        let view = workspace.focused.text
        view.setSelectedRange(NSRange(location: 4, length: 0))
        press("t", [.command, .shift]); wait(0.1)
        check("Shift-Cmd-T asks for the topic and lists all ten", workspace.topicPicker?.list.choices.map(\.title) == Topic.started.map(\.name), "\(workspace.topicPicker?.list.choices.map(\.title) ?? [])")
        shoot("71-topic-light", dark: false); shoot("71-topic")
        type("liv"); enter(); wait(0.1)
        check("typing and Return set it", topic("Letters") == "living" && text.contains("#topic/living"), text)
        check("the caret is back where it was", window.firstResponder === view && view.selectedRange().location == 4 && workspace.topicPicker == nil)
        press("t", [.command, .shift]); wait(0.05); escape(); wait(0.05)
        check("Escape changes nothing", topic("Letters") == "living" && window.firstResponder === view && workspace.topicPicker == nil)
        press("t", [.command, .shift]); wait(0.05); type("Side projects"); enter(); wait(0.1)
        check("a new name makes a new topic, in place of the old one", topic("Letters") == "side-projects" && !text.contains("living"), text)
        press("z", [.command]); wait(0.1)
        check("Cmd-Z brings the old one back", topic("Letters") == "living", text)
        for (title, name) in [("Board games", "culture"), ("Morning pages", "living")] {
            workspace.textView(workspace.focused.text, openLink: title, beside: false); wait(0.05)
            press("t", [.command, .shift]); wait(0.05); type(name); enter(); wait(0.1)
        }
        press("g", [.command, .option]); wait(0.1)
        check("Option-Cmd-G groups the notes by topic, unfinished ones first", list.headings == ["No topic yet", "living", "culture"] && list.notes.count == all && list.total == all, "\(list.headings) \(list.notes.count) of \(all)")
        check("the notes of a topic are together", list.notes.suffix(3).map(\.title) == ["Letters", "Morning pages", "Board games"], "\(list.notes.map(\.title))")
        shoot("72-index-light", dark: false); shoot("72-index")
        func click(_ heading: String) {
            let table = views(in: list).compactMap { $0 as? NSTableView }[0]
            guard let row = (0..<table.numberOfRows).first(where: { table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityLabel() == heading }) else { return check("finds the heading \(heading)", false) }
            table.scrollRowToVisible(row)
            let place = table.convert(NSPoint(x: 60, y: table.rect(ofRow: row).midY), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            window.contentView!.hitTest(place)?.mouseDown(with: event(.leftMouseDown)); wait(0.1) // a window in the background uses up its first click
        }
        click("No topic yet")
        check("clicking a heading hides its notes but still counts them", list.notes.map(\.title) == ["Letters", "Morning pages", "Board games"] && list.total == all && list.headings.count == 3, "\(list.notes.map(\.title))")
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); escape(); wait(0.1)
        press("j", [.command]); wait(0.1)
        check("Cmd-J follows the index", workspace.store.note(workspace.focused.file)?.title == "Morning pages", workspace.focused.file)
        let next = try Workspace(folder: folder, defaults: defaults)
        next.refreshList()
        check("the index and its folds are the same after a restart", next.bar.query.isEmpty ? next.list.headings == list.headings && next.list.notes.count == 3 : next.isGrouped, "\(next.list.headings) \(next.bar.query)")
        next.window.close()
        click("No topic yet")
        workspace.showSearch(nil); type("azul"); wait(0.1)
        check("a search lists what it finds, without topics", list.headings.isEmpty && list.notes.first?.title == "Board games", "\(list.headings) \(list.notes.map(\.title))")
        escape(); wait(0.1)
        check("Escape brings the index back", list.headings.count == 3)
        let before = workspace.store.titled("Letters")!.modified
        workspace.renameTopic(nil); wait(0.05); type("liv"); enter(); wait(0.05)
        check("renaming asks for the new name", workspace.topicPicker?.task == .rename("living"))
        type("culture"); wait(0.05)
        check("and says when that joins two topics", workspace.topicPicker?.list.choices.first == .init(title: "Merge into “culture”", detail: "changes 2 notes", isNew: true), "\(workspace.topicPicker?.list.choices ?? [])")
        enter(); wait(0.1)
        let file = workspace.store.titled("Letters")!.file
        let saved = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        check("every note of the topic changes, on disk too, and keeps its date", topic("Letters") == "culture" && topic("Morning pages") == "culture" && saved.contains("#topic/culture") && list.headings == ["No topic yet", "culture"]
            && abs(workspace.store.titled("Letters")!.modified.timeIntervalSince(before)) < 1, "\(list.headings) \(saved)")
        press("g", [.command, .option]); wait(0.1)
        check("Option-Cmd-G again brings the plain list back", list.headings.isEmpty && list.notes.count == all)
        for title in ["Letters", "Board games", "Morning pages"] { let file = workspace.store.titled(title)!.file; _ = try workspace.store.setTopic(nil, on: file) }
        try workspace.store.save(); workspace.reload(); wait(0.1)
    }
    do { // Topics one after another, and tags as they are typed
        let list = workspace.list
        func topic(_ title: String) -> String? { workspace.store.titled(title)?.topic }
        func title() -> String { workspace.store.note(workspace.focused.file)?.title ?? "" }
        press("g", [.command, .option]); wait(0.1)
        let titles = list.notes.map(\.title)
        workspace.textView(workspace.focused.text, openLink: titles[1], beside: false); escape(); wait(0.1)
        let date = workspace.store.titled(titles[1])!.modified
        press("t", [.command, .shift]); wait(0.05); type("world"); enter(); wait(0.1)
        check("after a topic is set, the next note without one is shown", topic(titles[1]) == "world" && title() == titles[2] && list.selectedRow == 1, "\(titles) \(title())")
        check("which is no edit of the note", workspace.store.titled(titles[1])!.modified == date)
        press("t", [.command, .shift]); wait(0.05); type("ai"); enter(); wait(0.1)
        check("and so on", topic(titles[2]) == "ai" && title() == titles[3], title())
        press("z", [.command]); wait(0.1)
        check("Cmd-Z takes the last topic back and returns to its note", topic(titles[2]) == nil && title() == titles[2] && topic(titles[1]) == "world", title())
        press("g", [.command, .option]); wait(0.1)
        _ = try workspace.store.setTopic(nil, on: workspace.store.titled(titles[1])!.file)
        try workspace.store.save(); workspace.reload(); wait(0.1)

        workspace.newNote(nil); type("Tagged as typed\nSome words "); type("#cul"); wait(0.1)
        let card = views(in: window.contentView!).compactMap { $0 as? ChoiceList }.first { !$0.isHiddenOrHasHiddenAncestor }
        check("typing # suggests tags", card?.choices.first == .init(title: "#topic/culture", detail: "books, music, games, art"), "\(card?.choices ?? [])")
        shoot("73-tags-light", dark: false); shoot("73-tags")
        enter(); wait(0.1)
        check("Return completes one", text.hasSuffix("Some words #topic/culture") && topic("Tagged as typed") == "culture", text)
        enter(); type("More #wor"); wait(0.1); enter(); wait(0.1)
        check("another topic replaces it, so there is one", topic("Tagged as typed") == "work" && text.components(separatedBy: "#topic/").count == 2 && text.hasSuffix("More"), text)
        type(" #cal"); wait(0.1); enter(); wait(0.1)
        check("other tags in use are suggested too", text.hasSuffix("More #calm"), text)
        enter(); type("#calm"); wait(0.1); enter(); type("x"); wait(0.1)
        check("Return after a whole tag starts a new line", text.hasSuffix("#calm\nx"), text)
        type(" #cul"); wait(0.1); escape(); wait(0.05); enter(); wait(0.1)
        check("Escape closes the list and leaves what was typed", text.hasSuffix("x #cul\n"), text)
        let whole = NSRange(location: 0, length: (text as NSString).length)
        workspace.focused.text.replace(whole, with: "# Tagged as typed\ntags: #topic/ai\n\nFirst  last\n\nEnd"); wait(0.1)
        workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).range(of: " last").location, length: 0))
        type("#cul"); wait(0.1); enter(); wait(0.1); type("|")
        check("the cursor stays where the tag was typed when a topic above it changes", text == "# Tagged as typed\ntags: #topic/culture\n\nFirst| last\n\nEnd", text)
        workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).range(of: "End").location, length: 0))
        type("#wor"); wait(0.1); enter(); wait(0.1); type("|")
        check("at the start of a line too", text == "# Tagged as typed\ntags: #topic/culture\n\nFirst| last\n\n#wor\n|End" || text == "# Tagged as typed\ntags: #topic/work\n\nFirst| last\n\n|End", text)
        workspace.focused.text.setSelectedRange(NSRange(location: (text as NSString).length, length: 0)); enter()
        type("# "); wait(0.05)
        check("a heading suggests nothing", !views(in: window.contentView!).contains { ($0 as? ChoiceList).map { !$0.isHiddenOrHasHiddenAncestor } ?? false })
        try workspace.store.trash(workspace.focused.file); workspace.reload(); wait(0.1)
        workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); escape(); press("1", [.command]); wait(0.1)
    }
    do { // A right-click in the list
        let list = workspace.list, table = views(in: list).compactMap { $0 as? NSTableView }[0]
        for title in ["Right one", "Right two", "Right three", "Right four", "Right five"] { _ = try workspace.store.create(title: title) }
        try workspace.store.save()
        workspace.textView(workspace.focused.text, openLink: "Right four", beside: false); escape(); press("1", [.command]); wait(0.1)
        func menu(_ title: String) -> [NSMenuItem] { workspace.store.titled(title).map { menu(file: $0.file) } ?? [] }
        func menu(file: String) -> [NSMenuItem] {
            guard let row = (0..<table.numberOfRows).first(where: { list.tableView(table, pasteboardWriterForRow: $0).flatMap { ($0 as? NSPasteboardItem)?.string(forType: PlaceBar.dragged) } == file }) else { return [] }
            table.scrollRowToVisible(row)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: table.convert(NSPoint(x: 60, y: table.rect(ofRow: row).midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            return table.menu(for: event)?.items ?? []
        }
        func choose(_ name: String, _ title: String) { (menu(title).first { $0.title == name } as? ActionItem)?.run(); wait(0.1) }
        let open = names, before = text
        check("a right-click offers what can be done with a note", menu("Right one").filter { !$0.isSeparatorItem }.map(\.title) == ["Open Beside", "Copy Link to Note", "Copy Link for Other Apps", "Rename", "Move to", "Topic", "Pin to Top", "Show in Finder", "Move to Trash"], "\(menu("Right one").map(\.title))")
        choose("Copy Link to Note", "Right one")
        check("it copies a link to the note clicked", NSPasteboard.general.string(forType: .string) == "[[Right one]]", NSPasteboard.general.string(forType: .string) ?? "")
        choose("Pin to Top", "Right one")
        check("and pins it", workspace.store.titled("Right one")?.isPinned == true && list.notes.first?.title == "Right one" && menu("Right one").contains { $0.title == "Unpin" })
        (menu("Right one").first { $0.title == "Move to" }?.submenu?.items.first { $0.title == "Ideas" } as? ActionItem)?.run(); wait(0.1)
        check("and moves it", workspace.store.titled("Right one")?.place == .ideas && workspace.toast.text == "Moved to Ideas")
        func chooseTopic(_ name: String, _ title: String, menu named: String = "Topic") { (menu(title).first { $0.title == named }?.submenu?.items.first { $0.title == name } as? ActionItem)?.run(); wait(0.1) }
        check("Topic lists the topics", menu("Right two").first { $0.title == "Topic" }?.submenu?.items.prefix(10).map(\.title) == Topic.started.map(\.name))
        chooseTopic("culture", "Right two")
        check("and sets its topic", workspace.store.titled("Right two")?.topic == "culture" && workspace.store.titled("Letters")?.topic == nil)
        check("the open note stays as it is", names == open && text == before, "\(names)")
        choose("Move to Trash", "Right two")
        check("the note clicked goes to the Trash, and not the open one", workspace.store.titled("Right two") == nil && names == open && text == before && !shown.contains("Right two") && workspace.toast.text == "Moved “Right two” to the Trash", workspace.toast.text)
        choose("Open Beside", "Right three")
        check("it opens beside", names == open + ["Right three"], "\(names)")
        workspace.textView(workspace.focused.text, openLink: "Right four", beside: false); escape(); wait(0.1)
        choose("Move to Trash", "Right four")
        check("the open note can be deleted this way too", workspace.store.titled("Right four") == nil && !names.contains("Right four"), "\(names)")
        // A new note is listed once it is saved. Its file is renamed when more of its heading is typed.
        workspace.newNote(nil); type("Just"); wait(0.8); type(" typed")
        let pin = menu(file: workspace.focused.file).first { $0.title == "Pin to Top" } as? ActionItem
        pin?.run(); wait(0.8)
        check("a note can be pinned right after it is typed", pin != nil && workspace.store.titled("Just typed")?.isPinned == true, "\(pin == nil ? "not listed" : "") \(names)")
        workspace.newNote(nil); type("Typed"); wait(0.8); type(" next")
        let typed = menu(file: workspace.focused.file).first { $0.title == "Move to Trash" } as? ActionItem
        typed?.run(); wait(0.1)
        check("and deleted right after it is typed", typed != nil && workspace.store.titled("Typed next") == nil && workspace.store.titled("Typed") == nil, "\(typed == nil ? "not listed" : "") \(names)")
        workspace.newNote(nil); type("Typed third"); workspace.chooseTopic(nil); wait(0.8); type("culture"); enter(); wait(0.1)
        check("and given a topic, however long that takes", workspace.store.titled("Typed third")?.topic == "culture")
        for title in ["Just typed", "Typed third"] { if let file = workspace.store.titled(title)?.file { try workspace.store.trash(file) } }
        workspace.reload(); press("1", [.command]); wait(0.1)
        let two = ["Right three", "Right five"].map { workspace.store.titled($0)!.file }
        list.select(two)
        check("on several selected notes it acts on all", menu("Right five").filter { !$0.isSeparatorItem }.map(\.title) == ["Move 2 Notes to", "Topic of 2 Notes", "Copy Links to 2 Notes", "Move 2 Notes to Trash"], "\(menu("Right five").map(\.title))")
        list.select(two); chooseTopic("world", "Right five", menu: "Topic of 2 Notes")
        check("and gives them all a topic", two.allSatisfy { workspace.store.note($0)?.topic == "world" } && workspace.toast.text == "2 notes: world", workspace.toast.text)
        focusText(); press("z", [.command]); wait(0.1)
        check("which Cmd-Z takes back from all", two.allSatisfy { workspace.store.note($0)?.topic == nil })
        list.select(two); choose("Move 2 Notes to Trash", "Right five")
        check("and deletes them all", two.allSatisfy { workspace.store.note($0) == nil })
        check("on another note it acts on that one alone", { list.select(Array(list.notes.prefix(2).map(\.file))); return menu(list.notes.last!.title).contains { $0.title == "Rename" } }())
        if let file = workspace.store.titled("Right one")?.file { try workspace.store.trash(file) }
        try workspace.store.save(); workspace.reload(); wait(0.1)
    }
    let items = app.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.filter { !$0.keyEquivalent.isEmpty && $0.action != #selector(Workspace.showSearch) }
    let keys = items.map { "\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent)" }
    check("no two commands share a shortcut", Set(keys).count == keys.count, "\(Dictionary(grouping: items, by: { "\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent)" }).filter { $1.count > 1 }.mapValues { $0.map(\.title) })")
    while workspace.strip.panes.count > 1 { press("w", [.command]) }
}

do {
    let send: RelatedSearch.Send = { body in
        let state = (try JSONSerialization.jsonObject(with: body) as! [String: Any])["state"] as! [String: Any]
        if state["question"] != nil { // answered by the same two notes each time
            let texts = (state["passages"] as? [String: [String: String]])?.mapValues { ["Board games", "Letters"].contains($0["note"]!) ? 0.9 : 0.1 }
                ?? (state["quote"] as? String).map { _ in ["quote": 0.9] } ?? (state["sentences"] as! [String: String]).mapValues { _ in 0.9 }.merging(["whole": 0.9]) { $1 }
            return (try JSONSerialization.data(withJSONObject: ["answers": texts.mapValues { ["noul": $0] }]), 200)
        }
        let answers = (state["notes"] as! [String: [String: String]]).mapValues { ["noul": ["Board games": 0.95, "Letters": 0.9, "Weekly plan": 0.6, "Long showers": 0.99][$0["title"]!] ?? 0.1] }
        let ideas = (state["notes"] as! [String: [String: String]]).filter { $0.value["title"] == "Letters" }.map { ($0.key.replacingOccurrences(of: "note", with: "idea"), ["noul": 0.9]) }
        return (try JSONSerialization.data(withJSONObject: ["answers": (state["search"] as! String).contains("postman") ? answers.merging(ideas) { $1 } : answers]), 200)
    }
    let related = try Workspace(folder: folder, defaults: UserDefaults(suiteName: suite + "-related")!, related: RelatedSearch(send: send))
    func titles() -> [String] { related.list.notes.map(\.title) }
    func search(_ text: String) { related.bar.query = text; related.bar.onChange?() }
    related.showSearch(nil)
    search("shower")
    check("text matches are listed at once", Set(titles()) == ["Long showers", "Out of reach"] && related.list.headings.isEmpty, "\(titles())")
    let matches = titles(), chosen = related.list.selectedRow
    let latest = Date().addingTimeInterval(RelatedSearch.limit + 1) // a busy Mac takes longer, and the search itself ends at its limit
    repeat { wait(0.05) } while related.related.state == .searching && Date() < latest
    check("related notes are added below", titles() == matches + ["Board games", "Letters", "Weekly plan"] && related.list.headings == ["Related", "Possibly related"], "\(titles()) \(related.list.headings)")
    check("the selection stays when they arrive", related.list.selectedRow == chosen)
    related.list.select(row: matches.count - 1); related.selectNext(nil)
    check("the arrows step over headings", related.store.note(related.focused.file)?.title == "Board games" && related.list.selectedRow != nil, related.store.note(related.focused.file)?.title ?? "")
    search("writing to the postman helps")
    let until = Date().addingTimeInterval(RelatedSearch.limit + 1)
    repeat { wait(0.05) } while related.related.state == .searching && Date() < until
    check("a note with the same idea comes first", related.list.headings.first == "Same idea" && titles().first == "Letters", "\(titles()) \(related.list.headings)")
    check("and Return would still create", related.bar.hintText.hasPrefix("↩ create"), related.bar.hintText)
    related.bar.onKey?(.down); wait(0.1)
    related.bar.onKey?(.mark); wait(0.1)
    check("Option-Return marks a note to link to", related.list.marked.count == 1 && related.bar.hintText == "↩ create, linked to 1 note", related.bar.hintText)
    for dark in [false, true] {
        related.window.setFrameOrigin(NSPoint(x: -4000, y: 0)); related.window.orderFrontRegardless()
        related.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); wait(0.3)
        let view = related.window.contentView!, image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(dark ? "96-idea.png" : "96-idea-light.png"))
    }
    related.bar.onKey?(.open); wait(0.1)
    check("Return then creates a note that starts with the link", related.focused.text.string == "# writing to the postman helps\n\n[[Letters]]\n\n" && related.focused.text.selectedRange().location == (related.focused.text.string as NSString).length && related.list.marked.isEmpty, related.focused.text.string)
    try related.store.trash(related.focused.file); related.reload(); related.showSearch(nil)
    search("#calm"); wait(0.6)
    check("a tag lists only the notes that have it", related.list.headings.isEmpty && titles().count == 2, "\(titles())")
    search("What do I like to do?")
    check("a question says that it is looking", related.bar.hintText.contains("looking for answers"), related.bar.hintText)
    wait(0.9)
    let sentences = related.list.answers
    check("a question lists the notes that answer it, oldest first", related.list.headings.first == "May answer it, oldest first" && Set(titles().prefix(2)) == ["Board games", "Letters"] && related.list.notes[0].created <= related.list.notes[1].created, "\(titles()) \(related.list.headings)")
    check("with a sentence that is in the note", sentences.count == 2 && sentences.allSatisfy { related.store.note($0.key)!.text.contains($0.value.sentence) }, "\(sentences)")
    related.selectNext(nil); wait(0.1)
    check("the arrows show the note at that sentence", related.focused.file == related.list.notes[0].file && sentences[related.focused.file].map { NSMaxRange(NoteStore.place(of: $0, in: related.focused.text.string)!) } == related.focused.text.selectedRange().location)
    let made = related.store.count
    search("What else do I like to do?"); related.bar.onKey?(.open); wait(0.9)
    check("Return while it looks makes no note", related.store.count == made)
    search(""); wait(0.1)
    check("clearing the search removes the headings", related.list.headings.isEmpty && titles().count == related.store.find("", order: .created).count)
    related.close()
    UserDefaults.standard.removePersistentDomain(forName: suite + "-related")
    // Claude's question
    final class Asked: @unchecked Sendable { var count = 0 }
    let asked = Asked()
    let keyItem = app.mainMenu!.items.first!.submenu!.items.first { $0.title == "TypeSafe API Key…" }
    let keySheet = Workspace.keyAlert("Your TypeSafe API key", .typeSafe)
    check("the TypeSafe key can be entered from the menu, hidden as it is typed", keyItem?.action == #selector(Workspace.enterTypeSafeKey) && keySheet.alert.informativeText.contains("#private") && keySheet.alert.accessoryView === keySheet.field)
    let asking = try Workspace(folder: folder, defaults: UserDefaults(suiteName: suite + "-asking")!, asker: Asker(key: { "key" }) { request in
        asked.count += 1
        let text = "What were you doing the last time a list calmed you, before you had done anything on it? (\(asked.count))"
        return (try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": text]]]), 200)
    })
    asking.window.setFrameOrigin(NSPoint(x: -4000, y: 0)); asking.window.orderFrontRegardless()
    asking.textView(asking.focused.text, openLink: "Letters", beside: false); wait(0.1)
    let before = asking.focused.text.string
    asking.askQuestion(nil)
    check("asking says that it is thinking", asking.questionCard.text == "Thinking of a question…", asking.questionCard.text)
    wait(0.3)
    check("then shows one question, and writes nothing", asking.questionCard.text.hasSuffix("(1)") && asking.focused.text.string == before && asking.window.firstResponder === asking.focused.text, asking.questionCard.text)
    for dark in [false, true] {
        asking.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); wait(0.3)
        let view = asking.window.contentView!, image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(dark ? "91-asked.png" : "91-asked-light.png"))
    }
    asking.askQuestion(nil); wait(0.3)
    check("asking again gives another", asking.questionCard.text.hasSuffix("(2)"), asking.questionCard.text)
    check("Escape closes it", asking.textView(asking.focused.text, handles: #selector(NSResponder.cancelOperation)) && asking.questionCard.isHidden)
    asking.askQuestion(nil); asking.closeQuestion(); wait(0.3)
    check("a question that comes after it was closed stays away", asking.questionCard.isHidden)
    asking.close()
    UserDefaults.standard.removePersistentDomain(forName: suite + "-asking")
    checkChangeLog()
}

do { // Publishing, to a made-up website folder
    let place = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-check-site-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: place) }
    try FileManager.default.createDirectory(at: place.appendingPathComponent("notes"), withIntermediateDirectories: true)
    func script(_ text: String) throws {
        let file = place.appendingPathComponent("publish.sh")
        try ("#!/bin/bash\n" + text).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    try script("echo \"$1\" >> log")
    // A stand-in for the website's builder: each page is its note's last version.
    try """
    import json, sys
    from pathlib import Path
    out = Path(sys.argv[1]); out.mkdir()
    for note in Path("notes").glob("*/note.json"):
        kind = json.loads(note.read_text())["kind"]
        (out / ("index.html" if kind == "home" else note.parent.name + ".html")).write_text("<p>" + kind + ": " + sorted(note.parent.glob("*.md"))[-1].read_text())
    """.write(to: place.appendingPathComponent("build.py"), atomically: true, encoding: .utf8)
    let publisher = Publisher(folder: place)
    check("a website folder needs both scripts", Publisher.canPublish(to: Publisher.standardFolder) && !Publisher.canPublish(to: folder))
    workspace.publisher = publisher
    func click(_ title: String) {
        guard let sheet = window.attachedSheet, let button = views(in: sheet.contentView!).compactMap({ $0 as? NSButton }).first(where: { $0.title == title }) else { return check("the sheet has a \(title) button", false) }
        button.performClick(nil)
        for _ in 0..<100 where window.attachedSheet === sheet || publisher.isWorking { wait() }
        wait(0.2)
    }
    var bar: PublishBar? { workspace.focused.web?.publishBar }
    /// Opens the preview, or brings it up to date.
    func preview() {
        let old = bar?.preview
        workspace.publishNote(nil)
        for _ in 0..<200 where window.attachedSheet == nil && (bar == nil || bar?.preview === old) { wait() }
        wait(0.2)
    }
    func publish() {
        guard let bar else { return check("the preview is open", false) }
        bar.publish.performClick(nil)
        for _ in 0..<100 where publisher.isWorking || workspace.publisher?.isWorking == true { wait() }
        wait(0.2)
    }
    func pageText() -> String {
        guard let web = workspace.focused.web?.web else { return "" }
        for _ in 0..<100 where web.isLoading { wait() }
        var said: String?
        web.evaluateJavaScript("document.body.innerText") { text, _ in said = text as? String ?? "" }
        for _ in 0..<100 where said == nil { wait() }
        return said ?? ""
    }
    func previews() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("offshoot-preview-") }.count }
    let previewsBefore = previews()
    func sheetText() -> String { window.attachedSheet.map { views(in: $0.contentView!).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n") } ?? "" }
    func title(_ action: Selector) -> (String, Bool) {
        let item = app.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.first { $0.action == action }!
        return { (item.title, $0) }(workspace.validateMenuItem(item))
    }
    /// The label above the note that says its latest text is not public.
    func label() -> NSButton? { views(in: workspace.focused).compactMap { $0 as? NSButton }.first { !$0.isHidden && $0.title.hasPrefix("Not on the website yet") } }
    let note = try workspace.store.create(title: "Records"), hidden = try workspace.store.create(title: "Unfinished thoughts")
    try workspace.store.update(note.file, text: "# Records\n\n- Blonde\n- Sour\n- See [[Unfinished thoughts]]")
    workspace.textView(workspace.focused.text, openLink: "Records", beside: false); wait(0.1)
    check("an unpublished note offers Publish and not Unpublish", title(#selector(Workspace.publishNote)) == ("Publish…", true) && !title(#selector(Workspace.unpublishNote)).1)
    check("a Journal note has no website label", label() == nil)
    preview()
    check("a Journal note must be moved before it is published", sheetText().contains("Move this note to Essays or Lists first") && bar == nil, sheetText())
    click("OK")
    workspace.move([workspace.focused.file], to: .lists); wait(0.1)
    workspace.textView(workspace.focused.text, openLink: "Records", beside: false); wait(0.1)
    check("a list that was never published says so", label() != nil)
    shoot("69-website-label-light", dark: false); shoot("69-website-label")
    label()?.performClick(nil)
    for _ in 0..<200 where bar == nil { wait() }
    wait(0.2)
    check("its button opens the private preview and publishes nothing", bar != nil && publisher.site.records().isEmpty)
    bar?.cancel.performClick(nil); wait(0.2)
    preview()
    check("the preview shows the page beside the note", pageText().contains("list: - Blonde") && workspace.focused.noteState == .shown, pageText())
    check("it says what publishing will do", bar?.sentence.stringValue == "This adds a page under Lists.", bar?.sentence.stringValue ?? "none")
    check("and names the links that will not work", bar?.details.stringValue.contains("1 link goes to unpublished notes, so only the words will show: Unfinished thoughts.") == true)
    check("the keyboard stays with the note", window.firstResponder === workspace.focused.text)
    check("a preview publishes nothing", publisher.site.records().isEmpty && !FileManager.default.fileExists(atPath: place.path + "/log"))
    shoot("61-preview-light", dark: false); shoot("61-preview")
    bar?.cancel.performClick(nil); wait(0.2)
    workspace.toggleLinked(nil); wait(0.2)
    check("a panel is beside the note", workspace.focused.side != nil)
    preview()
    check("Publish shows the preview also when a panel was there", workspace.focused.web?.isHidden == false && workspace.focused.side == nil && bar != nil)
    workspace.toggleLinked(nil); wait(0.2); preview()
    check("and again when a panel was opened over the preview", workspace.focused.web?.isHidden == false && workspace.focused.side == nil)
    caret("Blonde"); type("s"); wait(0.1)
    publish()
    check("Publish after an edit shows the new text instead", sheetText().contains("changed since this preview") && publisher.site.records().isEmpty, sheetText())
    click("OK"); for _ in 0..<100 where !pageText().contains("Bslonde") { wait() }
    check("the preview then has the edit", pageText().contains("Bslonde"), pageText())
    press("z", [.command]); preview()
    check("Refresh follows the note", !pageText().contains("Bslonde") && pageText().contains("Blonde"), pageText())
    bar?.cancel.performClick(nil); wait(0.2)
    check("closing the preview publishes nothing and removes its files", bar == nil && workspace.focused.web == nil && publisher.site.records().isEmpty && previews() == previewsBefore, "\(previews()) \(previewsBefore)")
    preview(); publish()
    check("Publish puts a list on the website", publisher.site.records()["records"]?.kind == .list && (try? String(contentsOf: place.appendingPathComponent("log"), encoding: .utf8)) == "Publish Records\n")
    check("the menu then says Publish Changes", title(#selector(Workspace.publishNote)) == ("Publish Changes…", true) && title(#selector(Workspace.unpublishNote)).1)
    func isMarked(_ title: String) -> Bool { workspace.list.published.contains(workspace.store.titled(title)?.file ?? "none") }
    check("only the published note is marked in the list", isMarked("Records") && workspace.list.published.count == 1, "\(workspace.list.published)")
    check("the label goes away once the note is published", label() == nil)
    caret("Blonde"); type("s"); wait(0.9)
    check("an edit after publishing brings it back", label() != nil)
    press("z", [.command]); wait(0.9)
    check("and undoing the edit takes it away", label() == nil, text)
    let search = NSMenuItem(); search.representedObject = "is:published"
    workspace.runSavedSearch(search); wait(0.1)
    check("the Website notes search lists what is on the website", workspace.list.notes.map(\.title) == ["Records"], "\(workspace.list.notes.map(\.title))")
    shoot("62-published-light", dark: false); shoot("62-published")
    escape(); wait(0.1)
    try workspace.store.update(note.file, text: "# Records\n\n- Blonde\n- Currents\n- Awake\n- See [[Unfinished thoughts]]\n\n#place/lists")
    preview()
    check("publishing again says what changed", bar?.details.stringValue.contains("2 added, 1 removed") == true && bar?.sentence.stringValue == "This replaces the page under Lists.", bar?.details.stringValue ?? "none")
    try script("echo 'GitHub could not be reached' >&2; exit 1")
    let before = try String(contentsOf: place.appendingPathComponent("notes/records/note.json"), encoding: .utf8)
    publish(); wait(0.3)
    check("a failure is shown and changes nothing", sheetText().contains("GitHub could not be reached") && (try? String(contentsOf: place.appendingPathComponent("notes/records/note.json"), encoding: .utf8)) == before
        && (try? FileManager.default.contentsOfDirectory(atPath: place.path + "/notes/records").count) == 2, sheetText())
    click("OK")
    try script("exit 0")
    workspace.unpublishNote(nil); wait(0.4); click("Unpublish")
    check("Unpublish takes the mark away", workspace.list.published.isEmpty)
    check("and the label is back", label() != nil)
    let home = try workspace.store.create(title: "Home")
    try workspace.store.update(home.file, text: "# Home\n\nI walk.")
    workspace.textView(workspace.focused.text, openLink: "Home", beside: false); wait(0.1)
    check("Home has the label in any place", label() != nil && workspace.store.note(home.file)?.place == .journal)
    workspace.textView(workspace.focused.text, openLink: "Records", beside: false); wait(0.1)
    try workspace.store.trash(home.file)
    check("Unpublish takes it off", publisher.site.records().isEmpty && workspace.store.note(note.file) != nil)
    // Emails, to a stand-in for Buttondown.
    final class Post: @unchecked Sendable {
        let lock = NSLock()
        var looks = 0, emails: [URLRequest] = [], liveAfter = 2, answer = 201, key: String? = "test-key"
        func load(_ request: URLRequest) -> (Data, Int) {
            lock.withLock {
                guard request.url!.host() == "api.buttondown.com" else { looks += 1; return (Data(), looks > liveAfter ? 200 : 404) }
                emails.append(request)
                return (Data(#"{"detail": "The key is wrong."}"#.utf8), answer)
            }
        }
    }
    let post = Post()
    let emailing = Publisher(folder: place, notifier: Notifier(site: URL(string: "https://site.test")!, key: { post.key }, pause: 0.05, limit: 1) { post.load($0) })
    workspace.publisher = emailing
    let essay = workspace.store.note(try workspace.store.update(try workspace.store.create(title: "On [quiet] walks").file, text: "# On [quiet] walks\n\nThey help me think."))!
    press("o", [.command]); type("On quiet walks"); enter(); wait(0.1)
    check("the note to publish is open", workspace.focused.file == essay.file, "\(workspace.focused.file) \(essay.file)")
    func tick() -> NSButton? { bar?.notifies }
    workspace.move([workspace.focused.file], to: .essays); wait(0.1)
    workspace.textView(workspace.focused.text, openLink: "On quiet walks", beside: false); wait(0.1)
    preview()
    check("new writing offers to notify subscribers, off by default", tick().map { !$0.isHidden && $0.isEnabled && $0.state == .off } == true)
    publish(); wait(0.5)
    check("without the tick no email goes out", emailing.site.records().count == 1 && post.emails.isEmpty && post.looks == 0)
    preview()
    check("publishing changes does not offer it", tick()?.isHidden == true)
    bar?.cancel.performClick(nil); wait(0.2); workspace.unpublishNote(nil); wait(0.4); click("Unpublish")
    preview(); tick()?.state = .on; publish(); wait(0.8)
    let sent = post.emails.first, body = sent?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
    check("the tick sends one email, once the page is there", post.emails.count == 1 && post.looks == 3, "\(post.emails.count) emails after \(post.looks) looks")
    check("with the title and a link", body == ["subject": "On [quiet] walks", "body": "<!-- buttondown-editor-mode: plaintext -->[On \\[quiet\\] walks](https://site.test/on-quiet-walks.html)", "status": "about_to_send"] && sent?.value(forHTTPHeaderField: "Authorization") == "Token test-key", "\(body ?? [:])")
    workspace.unpublishNote(nil); wait(0.4); click("Unpublish")
    post.answer = 403
    preview(); tick()?.state = .on; publish(); wait(0.8)
    check("a refusal is shown, is not repeated, and leaves the page up", sheetText().contains("The key is wrong.") && post.emails.count == 2 && emailing.site.records().count == 1, sheetText())
    click("OK"); workspace.unpublishNote(nil); wait(0.4); click("Unpublish")
    post.liveAfter = .max
    preview(); tick()?.state = .on; publish(); wait(1.6)
    check("no email goes out for a page that never appears", sheetText().contains("no email was sent") && post.emails.count == 2, sheetText())
    click("OK"); workspace.unpublishNote(nil); wait(0.4); click("Unpublish")
    post.key = nil
    preview()
    check("without a key the tick box is greyed out", tick()?.isEnabled == false)
    bar?.cancel.performClick(nil); wait(0.2)
    for file in [note.file, hidden.file, essay.file] { try workspace.store.trash(file) }
    workspace.publisher = nil
    workspace.textView(workspace.focused.text, openLink: "Letters", beside: false); wait(0.1)
}

let countBefore = workspace.store.count
workspace.textView(workspace.focused.text, openLink: "209901010000", beside: false)
check("an ID link to a note that is not here creates nothing", workspace.store.count == countBefore)

checkOutside()

workspace.saveNow()
let open = names
let again = try Workspace(folder: folder, defaults: defaults)
check("reopening restores the panes", again.strip.panes.map { again.store.note($0.file)!.title } == open)
finish()
