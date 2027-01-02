/// Runs in a web page that is read beside a note, on the Mac and the iPhone.
package enum PageScript {
    /// Finds quoted passages by their letters alone, because a page's own spacing differs from that of copied text.
    /// The marks are drawn over the page and do not change it.
    package static let source = #"""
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
