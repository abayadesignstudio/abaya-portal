import SwiftUI
import UIKit
import Aztec

/// The post writer's text box: a real editor (WordPress's Aztec) in place of a plain box with typed marks.
/// A quote is a property of its paragraph, so its rule runs down every line of it; a bullet or number is drawn
/// beside its item and is not a character, so it cannot be typed over or half-deleted. Return carries a quote or a
/// list on, Return on an empty one ends it, and Delete at the start of an item takes the item's mark away whole.
///
/// The rest of the writer still deals in plain words with a mark before each quoted or listed line ("▎ ", "• ",
/// "1. "): drafts, the word count, `Publish.compose` and the website's draft list are unchanged. This box turns
/// those words into the editor's paragraphs when it opens (`RichText.html`) and back as the member types
/// (`RichText.marked`), so a mark is never on screen.
struct RichField: UIViewRepresentable {
    @Binding var text: String
    var hint = ""
    var size: CGFloat = 20
    var color: Color = T.ink
    var italic = false
    /// The box is never shorter than this.
    var minHeight: CGFloat = 0
    /// The mark the stored words carry before a quoted line: "▎ " in posts, "> " in notes.
    var qmark = "▎ "
    /// A note's editor: the sans. The post writer leaves it off and writes in the serif, as the post is shown.
    var sans = false
    /// A number that takes the keyboard into the box each time it changes.
    var focus = 0
    /// When set, the box takes the keyboard as this turns true and gives it up as it turns false.
    var active: Bool? = nil
    var onFocus: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Aztec.TextView {
        let tv = RichText.editor(size: size, color: UIColor(color), italic: italic, sans: sans)
        tv.delegate = context.coordinator
        tv.accessibilityIdentifier = "compose-field"

        let ph = UILabel()
        ph.text = hint; ph.font = tv.defaultFont; ph.textColor = UIColor(T.muted); ph.numberOfLines = 0
        ph.translatesAutoresizingMaskIntoConstraints = false; ph.isAccessibilityElement = false
        tv.addSubview(ph)
        NSLayoutConstraint.activate([ph.leadingAnchor.constraint(equalTo: tv.leadingAnchor), ph.topAnchor.constraint(equalTo: tv.topAnchor), ph.widthAnchor.constraint(lessThanOrEqualTo: tv.widthAnchor)])

        let c = context.coordinator
        c.view = tv; c.placeholder = ph
        c.load(text)
        c.listen()
        c.wasActive = active; c.wasFocus = focus
        if active == true { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak tv] in if tv?.window != nil { tv?.becomeFirstResponder() } } }
        return tv
    }

    func updateUIView(_ tv: Aztec.TextView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.placeholder?.text = hint
        // words changed from outside (a draft opened, a post split in two): show them. Our own copy coming back is not a change.
        if text != c.sent { c.load(text) }
        if focus != c.wasFocus { c.wasFocus = focus; if !tv.isFirstResponder { DispatchQueue.main.async { tv.becomeFirstResponder() } } }
        if active != c.wasActive {
            c.wasActive = active
            if active == true, !tv.isFirstResponder { DispatchQueue.main.async { tv.becomeFirstResponder() } }
            if active == false, tv.isFirstResponder { DispatchQueue.main.async { tv.resignFirstResponder() } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Aztec.TextView, context: Context) -> CGSize? {
        guard let w = proposal.width, w.isFinite, w > 0 else { return nil }
        let h = uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
        #if DEBUG
        if NSClassFromString("XCTestCase") != nil { print("PROBE[box size] proposed \(proposal) fits \(h) frame \(uiView.frame) length \(uiView.textStorage.length)") }
        #endif
        return CGSize(width: w, height: max(ceil(h), (sans ? writtenSize(size) : typeSize(size)) * 1.5, minHeight))
    }

    static func dismantleUIView(_ tv: Aztec.TextView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichField
        weak var view: Aztec.TextView?
        weak var placeholder: UILabel?
        /// The words this box last handed out (or was last given): the same words coming back are not reloaded.
        var sent: String?
        var wasActive: Bool?
        var wasFocus = 0
        private var watching: [NSObjectProtocol] = []

        init(_ p: RichField) { parent = p }

        /// Show these words: each marked line becomes a quoted paragraph or a list item.
        func load(_ marked: String) {
            guard let tv = view else { return }
            sent = marked
            tv.setHTML(marked.isEmpty ? "" : RichText.html(marked))
            placeholder?.isHidden = !tv.text.isEmpty
            let end = tv.endOfDocument
            tv.selectedTextRange = tv.textRange(from: end, to: end)
            tv.invalidateIntrinsicContentSize()
        }

        /// Hand the words out (with their marks) if they have changed.
        func push() {
            guard let tv = view else { return }
            let s = RichText.marked(tv, quote: parent.qmark)
            if s != sent { sent = s; parent.text = s }
        }

        func listen() {
            let nc = NotificationCenter.default
            func on(_ n: Notification.Name, _ run: @escaping (Aztec.TextView, Notification) -> Void) {
                watching.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                    MainActor.assumeIsolated {                       // delivered on the main queue
                        guard let self, let tv = self.view else { return }
                        if n == .lotmFlushTyping { self.push(); return }
                        guard tv.isFirstResponder else { return }
                        run(tv, note); self.changed(tv)
                        // A tool changed the paragraph under the cursor without a key being pressed: tell the keyboard,
                        // so it looks again at where the cursor is (a new bullet or quote starts with a capital).
                        if n == .lotmQuote || n == .lotmList { tv.inputDelegate?.selectionWillChange(tv); tv.inputDelegate?.selectionDidChange(tv) }
                    }
                })
            }
            on(.lotmFlushTyping) { _, _ in }
            on(.lotmQuote) { tv, _ in tv.toggleBlockquote(range: tv.selectedRange); Haptic.tap() }
            on(.lotmList) { tv, n in
                if (n.object as? String) == "number" { tv.toggleOrderedList(range: tv.selectedRange) } else { tv.toggleUnorderedList(range: tv.selectedRange) }
                Haptic.tap()
            }
            on(.lotmInsert) { tv, n in
                guard let s = n.object as? String else { return }
                // a # starts a new word: never glued to the one before it
                let at = tv.selectedRange.location, all = tv.text as NSString
                let glued = s == "#" && at > 0 && at <= all.length && !(all.substring(with: NSRange(location: at - 1, length: 1)).first?.isWhitespace ?? true)
                tv.insertText(glued ? " #" : s)
            }
            on(.lotmMention) { tv, n in
                // a member chosen from the @ list: the name replaces what was typed after the @
                guard let name = n.object as? String else { return }
                let at = tv.selectedRange.location, all = tv.text as NSString
                let before = all.substring(to: min(at, all.length)) as NSString
                let a = before.range(of: "@", options: .backwards)
                guard a.location != NSNotFound else { return }
                tv.selectedRange = NSRange(location: a.location, length: at - a.location)
                tv.insertText("@" + name + " ")
            }
        }
        func stop() { watching.forEach(NotificationCenter.default.removeObserver); watching = [] }

        private func changed(_ tv: Aztec.TextView) {
            placeholder?.isHidden = !tv.text.isEmpty
            tv.invalidateIntrinsicContentSize()
            push()
        }
        func textViewDidChange(_ textView: UITextView) {
            guard let tv = view else { return }
            changed(tv)
            // typing at the end: the writer keeps the last line above the keyboard
            if tv.selectedRange.location >= (tv.text as NSString).length { NotificationCenter.default.post(name: .lotmTypedAtEnd, object: nil) }
        }
        func textViewDidBeginEditing(_ textView: UITextView) { WriteFocus.on = true; parent.onFocus(true) }
        func textViewDidEndEditing(_ textView: UITextView) { WriteFocus.on = false; push(); parent.onFocus(false) }
    }
}

/// The editor, with one habit of Notes and Pages added: Delete at the very start of a list item or a quoted paragraph
/// takes its bullet, number or rule away and leaves the words where they are; a second Delete joins the lines.
final class WriterView: Aztec.TextView {
    /// Held at its top: the box grows with the writing, so there is never anything to scroll to. (Left alone, a text
    /// view moves itself to the cursor's line before the page has made the box taller, and hides its first line.)
    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set { super.contentOffset = .zero }
    }
    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) { super.setContentOffset(.zero, animated: false) }
    /// The cursor is as tall as a line of words, and stands on that line. (The editor makes it as tall as the whole
    /// line's box, which includes the space between lines and paragraphs; on the empty line after a list it was half as
    /// tall again as the words, Joshua, Dec 22.)
    override func caretRect(for position: UITextPosition) -> CGRect {
        var r = super.caretRect(for: position)
        let font = (typingAttributes[.font] as? UIFont) ?? defaultFont
        let h = ceil(font.lineHeight)
        guard r.height > h else { return r }
        let all = text as NSString
        var i = offset(from: beginningOfDocument, to: position)
        // at the end of the last line, stand where its last letter stands
        if i == all.length, i > 0, all.character(at: i - 1) != 0x0A, all.character(at: i - 1) != 0x2029 { i -= 1 }
        if i < all.length, layoutManager.isValidGlyphIndex(layoutManager.glyphIndexForCharacter(at: i)) {
            let g = layoutManager.glyphIndexForCharacter(at: i)
            let line = layoutManager.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let baseline = line.origin.y + layoutManager.location(forGlyphAt: g).y + textContainerInset.top
            r.origin.y = baseline - font.ascender
        }
        r.size.height = h
        return r
    }
    /// Paste brings in the words and nothing else. The editor's own paste takes whatever is on the clipboard: a web
    /// page's formatting, a link, a picture. A post holds none of those, and a picture stopped the app outright (the
    /// editor ends the app when it meets a picture and has nobody to ask about it): Joshua's crash, Jan 1, build 241,
    /// three times running, pasting into a quote. The words go in as if typed, so they take the quote or list they land in.
    override func paste(_ sender: Any?) {
        guard let words = UIPasteboard.general.string, !words.isEmpty else { return }
        insertText(words.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
    }
    override func pasteWithoutFormatting(_ sender: Any?) { paste(sender) }
    /// Only words can be dropped in or pasted by the system's other routes, for the same reason.
    override var pasteConfiguration: UIPasteConfiguration? {
        get { UIPasteConfiguration(forAccepting: NSString.self) }
        set { }
    }
    override func paste(itemProviders: [NSItemProvider]) {
        guard let p = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        _ = p.loadObject(ofClass: NSString.self) { [weak self] s, _ in
            guard let words = s as? String, !words.isEmpty else { return }
            DispatchQueue.main.async { self?.insertText(words) }
        }
    }
    #if DEBUG
    /// The cursor as the editor alone would draw it, for the checks' log.
    func editorsOwnCaret(for position: UITextPosition) -> CGRect { super.caretRect(for: position) }
    #endif
    override func deleteBackward() {
        let sel = selectedRange, all = text as NSString
        if sel.length == 0, sel.location <= all.length, all.paragraphRange(for: NSRange(location: sel.location, length: 0)).location == sel.location {
            let f = formattingIdentifiersForTypingAttributes()
            if f.contains(.unorderedlist) { toggleUnorderedList(range: sel); delegate?.textViewDidChange?(self); return }
            if f.contains(.orderedlist) { toggleOrderedList(range: sel); delegate?.textViewDidChange?(self); return }
            if f.contains(.blockquote) { toggleBlockquote(range: sel); delegate?.textViewDidChange?(self); return }
        }
        super.deleteBackward()
    }
}

/// The two forms of a post's words: lines with a mark before each quoted or listed one (what the app stores and
/// posts from), and the editor's own paragraphs.
enum RichText {
    /// The editor as the writer shows it: the club's serif for a post (the sans for a note), cream ink, a cream rule beside a quote, no background.
    @MainActor static func editor(size: CGFloat, color: UIColor = UIColor(T.ink), italic: Bool = false, sans: Bool = false) -> Aztec.TextView {
        // The writer is set as what it writes will be shown: a post in the serif, a note in the sans (Joshua, Jan 1).
        let pt = typeSize(size)
        let font = sans ? UIFont.written(size, italic: italic) : (UIFont(name: italic ? "EBGaramond-Italic" : "EBGaramond-Regular", size: pt) ?? UIFont.systemFont(ofSize: pt))
        let lead = sans ? writtenLead(size) : pt * 0.16
        let para = Aztec.ParagraphStyle.default
        para.lineSpacing = lead
        para.regularLineSpacing = lead
        // A Return starts the next line straight under the last, as the post shows it (`Written`): the editor's own
        // style puts 8 pt after a paragraph and 8 before the next, which the post never had (Joshua, Dec 31).
        para.regularParagraphSpacing = 2
        para.regularParagraphSpacingBefore = 0
        para.blockquoteParagraphSpacing = 2
        para.blockquoteParagraphSpacingBefore = 2
        let tv = WriterView(defaultFont: font, defaultParagraphStyle: para, defaultMissingImage: UIImage())
        let ink = color
        tv.backgroundColor = .clear
        tv.textColor = ink
        tv.tintColor = ink
        tv.blockquoteBorderColors = [ink.withAlphaComponent(0.85)]
        tv.blockquoteBackgroundColor = .clear
        tv.blockquoteBorderWidth = 3
        // The page scrolls, not the box: the box is always as tall as its words (sizeThatFits) and is held at its top
        // (WriterView.contentOffset). Scrolling itself stays switched on: with it off, a text view on the older text
        // system (which this editor uses) drew nothing in the picture tests, Apple's own included.
        tv.isScrollEnabled = true
        tv.bounces = false
        tv.alwaysBounceVertical = false
        tv.showsVerticalScrollIndicator = false
        tv.showsHorizontalScrollIndicator = false
        tv.contentInsetAdjustmentBehavior = .never
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.autocapitalizationType = .sentences
        tv.keyboardAppearance = .dark
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return tv
    }

    private static func esc(_ s: Substring) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
    /// Marked lines as HTML for the editor (the same paragraphs a post is stored as, without the stored form's mark).
    static func html(_ marked: String) -> String { render(blocks(marked: marked)) }

    // MARK: one form for a post (Dec 22)
    //
    // A post is stored as exactly the paragraphs the writer held, and drawn and reopened from that stored form:
    //   writer ⇄ marked lines ⇄ blocks ⇄ stored HTML (asides.body_html, beginning with `storedMark`)
    // Each step is exact in both directions (`testOneFormRoundTrip`). Nothing is added, dropped or restyled on the way:
    // every Return is a paragraph, an empty line is kept as an empty line, a quote is the paragraphs that were quoted.
    // Posts written before this (no mark) keep their old reading (`quoteMarked` + `Paras`).

    /// One piece of a post, as the writer holds it.
    enum Block: Equatable, Hashable, Codable {
        case para(String)            // one paragraph (one line as typed)
        case gap                     // an empty line
        case quote([String])         // the paragraphs of one quoted passage ("" for an empty line inside it)
        case bullets([String])
        case numbers([String])
    }
    static let storedMark = "<!--lotm:w2-->"

    /// Marked lines ("▎ " or "> " before a quoted line, "• " or "1. " before an item) as blocks. A bullet written tight
    /// against its words ("•word", as the old box allowed) is still read as an item. Empty lines at either end are dropped.
    static func blocks(marked: String) -> [Block] {
        var out: [Block] = []
        for raw in marked.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            var t = Substring(raw), kind = ""
            if t.hasPrefix("▎") { kind = "q"; t = t.dropFirst(); if t.hasPrefix(" ") { t = t.dropFirst() } }
            else if t.hasPrefix("> ") { kind = "q"; t = t.dropFirst(2) }
            else if t.hasPrefix("•") { kind = "ul"; t = t.dropFirst(); if t.hasPrefix(" ") { t = t.dropFirst() } }
            else if let m = t.range(of: #"^\d{1,3}\. "#, options: .regularExpression) { kind = "ol"; t = t[m.upperBound...] }
            let words = String(t)
            switch (kind, out.last) {
            case ("q", .quote(let a)): out[out.count - 1] = .quote(a + [words])
            case ("ul", .bullets(let a)): out[out.count - 1] = .bullets(a + [words])
            case ("ol", .numbers(let a)): out[out.count - 1] = .numbers(a + [words])
            case ("q", _): out.append(.quote([words]))
            case ("ul", _): out.append(.bullets([words]))
            case ("ol", _): out.append(.numbers([words]))
            default: out.append(words.trimmingCharacters(in: .whitespaces).isEmpty ? .gap : .para(words))
            }
        }
        while out.first == .gap { out.removeFirst() }
        while out.last == .gap { out.removeLast() }
        return out
    }
    /// Blocks as marked lines, for the writer.
    static func marked(_ blocks: [Block], quote mark: String = "▎ ") -> String {
        blocks.flatMap { b -> [String] in
            switch b {
            case .para(let t): return [t]
            case .gap: return [""]
            case .quote(let a): return a.map { mark + $0 }
            case .bullets(let a): return a.map { "• " + $0 }
            case .numbers(let a): return a.enumerated().map { "\($0.offset + 1). \($0.element)" }
            }
        }.joined(separator: "\n")
    }
    /// The plain words of a post (for search, previews, notifications and the website's fallback): a quoted passage in
    /// quotation marks, since plain words have no line to draw.
    static func plain(_ blocks: [Block]) -> String {
        blocks.map { b -> String in
            switch b {
            case .para(let t): return t
            case .gap: return ""
            case .quote(let a): return "\u{201C}" + a.joined(separator: "\n") + "\u{201D}"
            case .bullets(let a): return a.map { "• " + $0 }.joined(separator: "\n")
            case .numbers(let a): return a.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            }
        }.joined(separator: "\n")
    }
    private static func render(_ blocks: [Block]) -> String {
        func p(_ t: String) -> String { "<p>" + (t.isEmpty ? "<br>" : esc(Substring(t))) + "</p>" }
        return blocks.map { b -> String in
            switch b {
            case .para(let t): return p(t)
            case .gap: return "<p><br></p>"
            case .quote(let a): return "<blockquote>" + a.map(p).joined() + "</blockquote>"
            case .bullets(let a): return "<ul>" + a.map { "<li>" + esc(Substring($0)) + "</li>" }.joined() + "</ul>"
            case .numbers(let a): return "<ol>" + a.map { "<li>" + esc(Substring($0)) + "</li>" }.joined() + "</ol>"
            }
        }.joined()
    }
    /// The form a post is stored in.
    static func stored(_ blocks: [Block]) -> String { storedMark + render(blocks) }
    /// A stored post's blocks; nil for a post that was not stored in this form.
    static func blocks(stored html: String?) -> [Block]? {
        guard let html, html.hasPrefix(storedMark) else { return nil }
        let rest = String(html.dropFirst(storedMark.count))
        func plainText(_ h: String) -> String {
            var t = h.replacingOccurrences(of: "<br>", with: "").replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] { t = t.replacingOccurrences(of: a, with: b) }
            return t
        }
        func inner(_ h: String, _ tag: String) -> [String] {
            var out: [String] = [], scan = h[...]
            while let a = scan.range(of: "<\(tag)>"), let b = scan.range(of: "</\(tag)>", range: a.upperBound..<scan.endIndex) {
                out.append(plainText(String(scan[a.upperBound..<b.lowerBound]))); scan = scan[b.upperBound...]
            }
            return out
        }
        var out: [Block] = [], scan = rest[...]
        while !scan.isEmpty {
            if scan.hasPrefix("<blockquote>"), let e = scan.range(of: "</blockquote>") {
                out.append(.quote(inner(String(scan[scan.index(scan.startIndex, offsetBy: 12)..<e.lowerBound]), "p"))); scan = scan[e.upperBound...]
            } else if scan.hasPrefix("<ul>"), let e = scan.range(of: "</ul>") {
                out.append(.bullets(inner(String(scan[scan.index(scan.startIndex, offsetBy: 4)..<e.lowerBound]), "li"))); scan = scan[e.upperBound...]
            } else if scan.hasPrefix("<ol>"), let e = scan.range(of: "</ol>") {
                out.append(.numbers(inner(String(scan[scan.index(scan.startIndex, offsetBy: 4)..<e.lowerBound]), "li"))); scan = scan[e.upperBound...]
            } else if scan.hasPrefix("<p>"), let e = scan.range(of: "</p>") {
                let body = String(scan[scan.index(scan.startIndex, offsetBy: 3)..<e.lowerBound])
                out.append(body == "<br>" ? .gap : .para(plainText(body))); scan = scan[e.upperBound...]
            } else { return nil }          // not what this app writes: read it the old way
        }
        return out
    }

    /// The editor's paragraphs as marked lines.
    @MainActor static func marked(_ tv: Aztec.TextView, quote mark: String = "▎ ") -> String {
        let all = tv.text as NSString
        var lines: [String] = [], n = 0, i = 0
        let held = "\u{0}"                                             // stands for an empty quoted line until the end is known
        while i < all.length {
            let r = all.paragraphRange(for: NSRange(location: i, length: 0))
            var s = all.substring(with: r)
            while let l = s.unicodeScalars.last, l == "\n" || l == "\r" || l == "\u{2029}" { s.unicodeScalars.removeLast() }
            s = s.replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{200B}", with: "")
            // the editor reports the formats of the character before the place asked about: ask one past the paragraph's first
            let f = tv.formattingIdentifiersAtIndex(r.location + 1)
            let quote = f.contains(.blockquote), numbered = f.contains(.orderedlist), bullet = f.contains(.unorderedlist)
            if s.isEmpty || s == "\u{2028}" { /* counted below */ } else { n = numbered ? n + 1 : 0 }
            let parts = s == "\u{2028}" ? [""] : s.components(separatedBy: "\u{2028}")       // a soft line break inside a paragraph
            // an empty paragraph has nothing to mark (the editor also keeps a closing line after a list or quote)
            // (an empty line inside a quoted passage stays quoted: it is settled below, once it is known whether words follow)
            if s.isEmpty || s == "\u{2028}" { lines.append(quote ? held : ""); i = NSMaxRange(r); if !numbered { n = 0 }; continue }
            for (k, p) in parts.enumerated() {
                if quote { lines.append(mark + p) }
                else if numbered { lines.append(k == 0 ? "\(n). " + p : p) }
                else if bullet { lines.append(k == 0 ? "• " + p : p) }
                else { lines.append(p) }
            }
            i = NSMaxRange(r)
        }
        // an empty quoted line with quoted words after it belongs to the quote; at the end it is the editor's closing line
        for k in lines.indices where lines[k] == held {
            let next = lines[(k + 1)...].first { $0 != held && !$0.isEmpty }
            lines[k] = next?.hasPrefix(mark) == true ? mark : ""
        }
        while lines.last == "" { lines.removeLast() }                  // nothing is kept of empty lines at the end
        return lines.joined(separator: "\n")
    }
}

#if DEBUG
/// The editor driven without a screen, for the checks (Snapshots/LOTMSnapshots.swift): type, press Return or Delete,
/// use a tool, and read back the marked words the writer would store.
@MainActor final class RichProbe {
    let view = RichText.editor(size: 20)
    init(_ marked: String = "") { view.frame = CGRect(x: 0, y: 0, width: 340, height: 600); if !marked.isEmpty { view.setHTML(RichText.html(marked)) }; end() }
    private func end() { let e = view.endOfDocument; view.selectedTextRange = view.textRange(from: e, to: e) }
    @discardableResult func type(_ s: String) -> RichProbe { for ch in s { view.insertText(String(ch)) }; return self }
    @discardableResult func delete(_ n: Int = 1) -> RichProbe { for _ in 0..<n { view.deleteBackward() }; return self }
    @discardableResult func quote() -> RichProbe { view.toggleBlockquote(range: view.selectedRange); return self }
    @discardableResult func bullets() -> RichProbe { view.toggleUnorderedList(range: view.selectedRange); return self }
    @discardableResult func numbers() -> RichProbe { view.toggleOrderedList(range: view.selectedRange); return self }
    /// Put the cursor at the start of the last paragraph.
    @discardableResult func home() -> RichProbe {
        let all = view.text as NSString, r = all.paragraphRange(for: NSRange(location: max(0, all.length - 1), length: 0))
        view.selectedRange = NSRange(location: all.length == 0 ? 0 : r.location, length: 0); return self
    }
    /// The cursor where it now stands: its height, the editor's own height for it, and the height of a line of words.
    var caret: (ours: CGFloat, editors: CGFloat, line: CGFloat) {
        view.layoutManager.ensureLayout(for: view.textContainer)
        let at = view.selectedTextRange?.start ?? view.endOfDocument
        let own = (view as? WriterView)?.editorsOwnCaret(for: at).height ?? 0
        return (view.caretRect(for: at).height, own, ceil(((view.typingAttributes[.font] as? UIFont) ?? view.defaultFont).lineHeight))
    }
    /// What a Return adds between two one-line paragraphs, beyond two lines of words and their own line spacing.
    var returnGap: CGFloat {
        let lm = view.layoutManager
        lm.ensureLayout(for: view.textContainer)
        var rects: [CGRect] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { r, _, _, _, _ in rects.append(r) }
        guard rects.count >= 2 else { return -100 }
        let line = ((view.typingAttributes[.font] as? UIFont) ?? view.defaultFont).lineHeight + view.defaultParagraphStyle.regularLineSpacing
        return rects[1].maxY - rects[0].minY - 2 * line
    }
    var marked: String { RichText.marked(view) }
    var markedAsNote: String { RichText.marked(view, quote: "> ") }
    var asView: UIView { view }
    /// What the editor holds and how big it wants to be, for the log.
    var facts: String {
        let fit = view.sizeThatFits(CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude))
        let colour = view.textStorage.length > 0 ? String(describing: view.textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil)) : "none"
        return "length \(view.textStorage.length) fits \(fit) content \(view.contentSize) bounds \(view.bounds) colour \(colour) font \(view.defaultFont.fontName) \(view.defaultFont.pointSize)"
    }
}
#endif
