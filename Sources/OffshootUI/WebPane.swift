import AppKit
import OffshootCore
import OffshootStyle
import PDFKit
import WebKit

/// A web page, shown to the left of the note about it.
final class WebPane: NSView, WKNavigationDelegate, WKUIDelegate {
    var onFocus: (() -> Void)?
    /// The page's address or title changed, or it finished loading.
    var onChange: (() -> Void)?
    /// The first page has loaded, with its title.
    var onTitle: ((String) -> Void)?
    var onNote: (() -> Void)?

    let web: WKWebView
    /// Shown instead of the web view when the address is that of a PDF.
    private(set) var pdf: ReadingPDF?
    private var pdfURL: URL?, download: URLSessionDataTask?
    /// What gets the keyboard.
    var page: NSView { pdf ?? web }
    /// Letters were typed with words of the page selected.
    var onWrite: ((_ typed: String, Quote) -> Void)?
    /// The words selected in a web page, unless he is typing in the page itself.
    private var picked = ""
    var showsHeader = true { didSet { titleField.isHidden = !showsHeader; needsLayout = true } }
    /// The passage to go to once it can be found.
    private var aim: (quote: String, tries: Int, missing: () -> Void)?
    private let titleField = NSTextField(labelWithString: "")
    let message = NSTextField(wrappingLabelWithString: "")
    private let divider = HairlineView()
    private var observers: [NSKeyValueObservation] = []
    /// Set when the page is a preview of what publishing would make.
    var publishBar: PublishBar? { didSet { oldValue?.removeFromSuperview(); if let publishBar { addSubview(publishBar) }; needsLayout = true } }
    private var asked: URL
    /// Where the address asked for led, which differs after a redirect.
    private var arrived: URL?
    /// The page that `title` belongs to.
    private var titled: URL?
    private let noteButton = NSButton()
    private var quotes: [String] = []
    /// The page's name without the site's.
    private(set) var title = ""
    private static let world = WKContentWorld.world(name: "offshoot")

    init(url: URL) {
        asked = url
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15" // some sites refuse browsers they do not know
        configuration.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        let view = PageView(frame: .zero, configuration: configuration)
        web = view
        super.init(frame: .zero)
        view.onFocus = { [weak self] in self?.onFocus?() }
        view.onType = { [weak self] typed in
            guard let self, let onWrite = self.onWrite, !self.picked.isEmpty, self.publishBar == nil else { return false }
            let quote = self.quote(self.picked)
            self.picked = ""
            self.call("getSelection().removeAllRanges()")
            onWrite(typed, quote)
            return true
        }
        configuration.userContentController.add(Messages { [weak self] in self?.picked = $0 }, contentWorld: Self.world, name: "picked")
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = true
        web.underPageBackgroundColor = Theme.background
        titleField.font = Theme.font(12)
        titleField.textColor = Theme.secondary
        titleField.lineBreakMode = .byTruncatingTail
        message.font = Theme.font(14)
        message.textColor = Theme.secondary
        message.alignment = .center
        message.isHidden = true
        noteButton.isBordered = false
        noteButton.setButtonType(.momentaryChange)
        noteButton.target = self
        noteButton.action = #selector(noteClicked)
        noteButton.isHidden = true
        [web, titleField, noteButton, message, divider].forEach(addSubview)
        observers = [web.observe(\.url) { [weak self] _, _ in self?.pageChanged() }, web.observe(\.title) { [weak self] _, _ in self?.pageChanged(); self?.nameLate() }]
        setFocused(false)
        load(url)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    var showsDivider = false { didSet { divider.isHidden = !showsDivider } }
    var url: URL { pdfURL ?? web.url ?? asked }
    /// The page's address, and the one that was asked for when it led here.
    var addresses: [URL] { arrived.map(WebPage.key) == WebPage.key(url) ? [url, asked] : [url] }
    /// The name for a note about this page; nil until the page has one.
    var noteTitle: String? {
        if titled.map(WebPage.key) == WebPage.key(url) { return title }
        return web.isLoading || web.title?.isEmpty != false ? nil : WebPage.name(web.title!, at: url)
    }

    /// The offer to open the note about this page; nil when that note is showing.
    func offerNote(_ label: String?) {
        let label = label.map { $0 + "  ⌘↩" } ?? ""
        guard noteButton.title != label || noteButton.isHidden != label.isEmpty else { return }
        noteButton.isHidden = label.isEmpty
        noteButton.attributedTitle = NSAttributedString(string: label, attributes: [.font: Theme.font(11), .foregroundColor: Theme.secondary])
        needsLayout = true
    }

    @objc private func noteClicked() { onNote?() }

    /// A click on the bar above the page, or on the message in its place, goes to the page.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === titleField || hit === message ? self : hit
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(page) }

    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: page) == true }

    func setFocused(_ focused: Bool) { titleField.alphaValue = focused ? 1 : Theme.unfocusedAlpha }

    func load(_ url: URL) {
        closePDF()
        asked = url
        arrived = nil
        message.isHidden = true
        web.alphaValue = 1
        if url.isFileURL {
            titleField.stringValue = "Preview, only on this Mac"
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            return
        }
        titleField.stringValue = "Loading " + (url.host() ?? "") + "…"
        web.load(URLRequest(url: url))
    }

    override func layout() {
        super.layout()
        let top = showsHeader ? Theme.headerHeight : 0
        let room = noteButton.isHidden ? 0 : ceil(noteButton.attributedTitle.size().width) + 4
        noteButton.frame = NSRect(x: bounds.width - 20 - room, y: 16, width: room, height: 18)
        titleField.frame = NSRect(x: 20, y: 16, width: max(0, bounds.width - 40 - (room == 0 ? 0 : room + 16)), height: 18)
        let used = publishBar?.fit(width: bounds.width) ?? 0
        publishBar?.frame = NSRect(x: 0, y: top, width: bounds.width, height: used)
        web.frame = NSRect(x: showsDivider ? 1 : 0, y: top + used, width: bounds.width - (showsDivider ? 1 : 0), height: max(0, bounds.height - top - used))
        pdf?.frame = web.frame
        message.frame = NSRect(x: 40, y: bounds.height * 0.4, width: max(0, bounds.width - 80), height: 80)
        divider.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
    }

    // MARK: Text of the page

    /// The selected text, or nil when nothing is selected or the page is not made of text, as with a PDF.
    func selection(_ done: @escaping (String?) -> Void) {
        if let pdf { return done(pdf.words) }
        call("const text = getSelection().toString(); getSelection().collapseToEnd(); return text") { result in
            let text = result as? String ?? ""
            done(text.allSatisfy(\.isWhitespace) ? nil : text)
        }
    }

    /// Marks passages in the page, now and as more of it loads.
    func mark(_ quotes: [String]) {
        guard quotes != self.quotes else { return }
        self.quotes = quotes
        sendMarks()
    }

    func quote(_ text: String) -> Quote {
        let words = text.components(separatedBy: .newlines).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return Quote(words, title: title.isEmpty ? noteTitle ?? "" : title, url: URL(string: WebPage.plain(url)))
    }

    /// Scrolls to a passage, now or once the page has it. `missing` is called when it does not turn up.
    func go(toQuote quote: String, missing: @escaping () -> Void) {
        aim = (quote, 0, missing)
        if pdf != nil || !web.isLoading && web.url != nil { tryAim() }
    }

    private func tryAim() {
        guard let (quote, tries, missing) = aim else { return }
        func again(_ isFound: Bool) {
            guard aim?.quote == quote else { return }
            if isFound { aim = nil } else if tries >= 12 || pdf != nil { aim = nil; missing() } else {
                aim?.tries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.tryAim() }
            }
        }
        if let pdf { return again(pdf.go(toQuote: quote)) }
        call("return offshoot.go(quote)", ["quote": quote]) { again($0 as? Bool == true) }
    }

    // MARK: PDFs

    private func openPDF(_ url: URL) {
        titleField.stringValue = "Loading " + (url.host() ?? "") + "…"
        web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self else { return }
            var request = URLRequest(url: url)
            let own = cookies.filter { url.host()?.hasSuffix($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))) == true }
            for (name, value) in HTTPCookie.requestHeaderFields(with: own) { request.setValue(value, forHTTPHeaderField: name) }
            self.download?.cancel()
            self.download = URLSession.shared.dataTask(with: request) { data, _, error in
                let document = data.flatMap(PDFDocument.init(data:))
                DispatchQueue.main.async { [weak self] in
                    if let document { self?.show(document, from: url) } else if (error as? URLError)?.code != .cancelled { self?.failed(error ?? URLError(.cannotDecodeContentData)) }
                }
            }
            self.download?.resume()
        }
    }

    private func show(_ document: PDFDocument, from url: URL) {
        let hadFocus = hasFocus, view = ReadingPDF(frame: web.frame)
        view.document = document
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.backgroundColor = Theme.background
        view.onFocus = { [weak self] in self?.onFocus?() }
        view.onType = { [weak self] typed in
            guard let self, let words = self.pdf?.words else { return }
            self.pdf?.clearSelection()
            self.onWrite?(typed, self.quote(words))
        }
        pdf?.removeFromSuperview()
        (pdf, pdfURL) = (view, url)
        addSubview(view, positioned: .below, relativeTo: divider)
        web.isHidden = true
        (title, titled) = (Self.title(of: document, at: url), url)
        titleField.stringValue = title + "  ·  " + (url.host() ?? "")
        needsLayout = true
        layoutSubtreeIfNeeded()
        if hadFocus { window?.makeFirstResponder(view) }
        onTitle?(title)
        onChange?()
        sendMarks()
        tryAim()
    }

    private static func title(of document: PDFDocument, at url: URL) -> String {
        let named = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if named.count > 3, !named.lowercased().hasSuffix(".pdf"), !named.hasPrefix("Microsoft Word") { return named }
        let first = (document.page(at: 0)?.string ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.count > 3 && $0.contains(where: \.isLetter) }
        return first.map { String($0.prefix(100)) } ?? url.deletingPathExtension().lastPathComponent
    }

    private func closePDF() {
        download?.cancel()
        guard let view = pdf else { return }
        let hadFocus = hasFocus
        view.removeFromSuperview()
        (pdf, pdfURL) = (nil, nil)
        web.isHidden = false
        if hadFocus { window?.makeFirstResponder(web) }
    }

    func goBack() {
        guard pdf != nil, let before = web.url else { web.goBack(); return }
        closePDF()
        asked = before
        pageChanged()
        sendMarks()
    }

    private func sendMarks() {
        if let pdf { return pdf.mark(quotes) }
        call("offshoot.show(quotes)", ["quotes": quotes])
    }

    func call(_ script: String, _ arguments: [String: Any] = [:], _ done: ((Any?) -> Void)? = nil) {
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: Self.world) { done?(try? $0.get()) }
    }

    private func pageChanged() {
        guard let host = web.url?.host() else { return }
        if let title = web.title, !title.isEmpty { titleField.stringValue = title + "  ·  " + host }
        onChange?()
    }

    /// X names a post only some time after its page has loaded.
    private func nameLate() {
        guard WebPage.name("", at: url) == nil, let name = WebPage.name(web.title ?? "", at: url), titled.map(WebPage.key) != WebPage.key(url) || name != title else { return }
        (title, titled) = (name, url)
        onTitle?(name)
        onChange?()
    }

    // MARK: Loading

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { if arrived == nil { arrived = webView.url } }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        call("return offshoot.title()") { [weak self] result in
            guard let self else { return }
            guard WebPage.name("", at: self.url) != nil else { self.nameLate(); self.onChange?(); self.sendMarks(); return self.tryAim() }
            let title = result as? String ?? ""
            self.title = title.isEmpty ? self.url.host() ?? "Page" : title
            self.titled = self.url
            self.onTitle?(self.title)
            self.onChange?()
            self.sendMarks()
            self.tryAim()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let error = error as NSError
        // Replaced by another page, handed to the browser, or taken over by a media player.
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && [102, 204].contains(error.code) { return }
        titleField.stringValue = asked.host() ?? ""
        message.stringValue = "This page couldn’t be opened.\n\(error.localizedDescription)"
        message.isHidden = false
        web.alphaValue = 0 // a hidden view would lose the keyboard to another pane
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if asked.isFileURL, let url = action.request.url, !url.isFileURL {
            // A preview stays on this Mac: its links open in the browser, and its sign-up form is not sent.
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            return decisionHandler(.cancel)
        }
        guard let url = action.request.url, let scheme = url.scheme, !(asked.isFileURL ? ["file"] : ["http", "https", "about", "data", "blob"]).contains(scheme) else { return decisionHandler(.allow) }
        if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) } // such as mailto:
        decisionHandler(.cancel)
    }

    /// Files the page view cannot show are left to the browser to download.
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, response.response.mimeType == "application/pdf", let url = response.response.url, !url.isFileURL {
            decisionHandler(.cancel)
            return openPDF(url)
        }
        if response.canShowMIMEType { return decisionHandler(.allow) }
        if response.isForMainFrame, let url = response.response.url { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }

    /// Links that ask for a new window open here.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }

    /// Finds quoted passages by their letters alone, because a page's own spacing differs from that of copied text.
    /// The marks are drawn over the page and do not change it.
    private static let script = #"""
    var offshoot = (() => {
        let quotes = [], timer = null, watching = false;
        const letters = text => { let out = ""; for (const c of text) if (!/\s/.test(c)) { const l = c.toLowerCase(); out += l.length === c.length ? l : c } return out };
        function index() {
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, node => {
                const parent = node.parentElement;
                return !parent || parent.closest("script,style,noscript,textarea") || (parent.checkVisibility && !parent.checkVisibility()) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
            });
            let text = "", places = [];
            for (let node; node = walker.nextNode();) {
                const value = node.nodeValue;
                for (let i = 0; i < value.length; i++) if (!/\s/.test(value[i])) {
                    const l = value[i].toLowerCase();
                    text += l.length === 1 ? l : value[i];
                    places.push(node, i);
                }
            }
            return { text, places };
        }
        const plain = text => { let out = "", at = []; for (let i = 0; i < text.length; i++) if (/[\p{L}\p{N}]/u.test(text[i])) { out += text[i]; at.push(i) } return { out, at } };
        // Signs and small additions, such as numbers of footnotes, may differ from what was copied.
        function near(needle, loose) {
            const want = plain(needle).out, part = 24;
            const whole = want.length >= 3 ? loose.out.indexOf(want) : -1;
            if (whole >= 0) return [loose.at[whole], loose.at[whole + want.length - 1]];
            if (want.length <= 2 * part) return null;
            const hits = [];
            for (let i = 0; i <= want.length - part; i += 6) { const at = loose.out.indexOf(want.slice(i, i + part)); if (at >= 0) hits.push(at) }
            const end = loose.out.indexOf(want.slice(-part)); if (end >= 0) hits.push(end);
            if (hits.length < 2) return null;
            const a = hits[0], b = hits[hits.length - 1];
            return b > a && b - a < want.length * 1.4 ? [loose.at[a], loose.at[b + part - 1]] : null;
        }
        function ranges(wanted) {
            const { text, places } = index(), found = [];
            let loose = null;
            for (const quote of wanted) {
                const needle = letters(quote);
                let at = needle ? text.indexOf(needle) : -1, end = at + needle.length - 1;
                if (at < 0) { const hit = near(needle, loose ??= plain(text)); if (!hit) continue; [at, end] = hit }
                const range = document.createRange();
                range.setStart(places[2 * at], places[2 * at + 1]);
                range.setEnd(places[2 * end], places[2 * end + 1] + 1);
                found.push(range);
            }
            return found;
        }
        function draw() {
            if (!document.body || !window.CSS || !CSS.highlights) return 0;
            if (!watching) {
                watching = true;
                const sheet = new CSSStyleSheet();
                sheet.replaceSync("::highlight(offshoot) { background-color: rgba(255, 212, 60, 0.45); } ::highlight(offshoot-now) { background-color: rgba(120, 170, 255, 0.5); }");
                document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
                new MutationObserver(() => { if (quotes.length) { clearTimeout(timer); timer = setTimeout(draw, 500) } })
                    .observe(document.body, { childList: true, subtree: true, characterData: true });
            }
            const found = quotes.length ? ranges(quotes) : [];
            CSS.highlights.set("offshoot", new Highlight(...found));
            return found.length;
        }
        let told = null, now = "";
        document.addEventListener("selectionchange", () => {
            clearTimeout(told);
            told = setTimeout(() => {
                const active = document.activeElement, writes = active && (active.isContentEditable || /^(input|textarea|select)$/i.test(active.tagName));
                window.webkit.messageHandlers.picked.postMessage(writes ? "" : getSelection().toString());
            }, 30);
        });
        return {
            go(quote) {
                if (!document.body) return false;
                draw();
                const range = ranges([quote])[0];
                if (!range) return false;
                if (window.CSS && CSS.highlights) CSS.highlights.set("offshoot-now", new Highlight(range));
                now = quote;
                (range.startContainer.parentElement || document.body).scrollIntoView({ block: "center" });
                const top = range.getBoundingClientRect().top, wanted = innerHeight / 3;
                if (top < 0 || top > innerHeight * 0.7) scrollBy(0, top - wanted);
                return true;
            },
            show(wanted) {
                // A passage taken out of the note loses the mark of having been gone to.
                if (quotes.includes(now) && !wanted.includes(now)) { now = ""; if (window.CSS && CSS.highlights) CSS.highlights.delete("offshoot-now") }
                quotes = wanted;
                return draw();
            },
            marked() { return [...(CSS.highlights.get("offshoot") || [])].map(range => range.toString()) },
            title() {
                const meta = name => (document.querySelector(`meta[property="${name}"]`) || {}).content || "";
                const title = (meta("og:title") || document.title || "").trim();
                const parts = title.split(/\s+[-–—|·]\s+/), last = parts[parts.length - 1].toLowerCase().replace(/\s/g, "");
                const site = meta("og:site_name").toLowerCase().replace(/\s/g, "");
                const isSite = parts.length > 1 && (last === site || location.hostname.split(".").includes(last));
                return isSite ? title.slice(0, title.length - parts[parts.length - 1].length).replace(/\s+[-–—|·]\s+$/, "") : title;
            },
        };
    })();
    """#
}

/// Passes on what the page says, without keeping the pane alive.
private final class Messages: NSObject, WKScriptMessageHandler {
    let work: (String) -> Void
    init(_ work: @escaping (String) -> Void) { self.work = work }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let text = message.body as? String ?? ""
        work(text.allSatisfy(\.isWhitespace) ? "" : text)
    }
}

private final class PageView: WKWebView {
    var onFocus: (() -> Void)?
    /// Returns whether the letters started a thought.
    var onType: ((String) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if let typed = Typed.letters(event), onType?(typed) == true { return }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }

    /// The app's shortcuts come before the page's own.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        window?.firstResponder === self && NSApp.mainMenu?.performKeyEquivalent(with: event) == true || super.performKeyEquivalent(with: event)
    }
}
