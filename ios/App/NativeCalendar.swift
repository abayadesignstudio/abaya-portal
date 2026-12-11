import SwiftUI
import UIKit

// Native Calendar tab (the app's home screen). The portal's own calendar stays loaded underneath as the data layer:
// it sends this screen a snapshot of the days ("cal" message) and carries out what the screen asks ("calAct").
// So filters, permissions and the Google Calendar merge live in one place (staff/HomeCalendars.tsx), and the
// add / edit sheets are still the portal's. This file draws List, Day, Month and the details card.
//
// App UX standard, as applied here:
//  1 pulse to confirm      ticking a task draws its check (250 ms) and pulses (1 -> 1.04 -> 1, 300 ms), with a haptic
//  2 expand the same item  the tapped row's surface grows into the details card (matchedGeometryEffect)
//  3 icon crossfade        circle <-> check: scale 0.25 + 4 pt blur, 200 ms, overlapped
//  4 rubber band           lists use the system bounce; the details card stretches past its top and springs back
//  5 mask reveal           the details card's rows wipe in from the top
//  6 stage the focus       the card dims and blurs everything behind it, the portal's header and tab bar included
//  7 frequency             List / Day / Month and the people menu change at once; only the selection pill moves
//  8 Fitts                 44 pt targets; the card's main action is full width at the bottom
//  9 Hick                  three header controls; at most three actions on the card, the rest under More
// 10 Doherty               ticks show at once and roll back, with a shake and an error haptic, if the save fails
// 11 sliding pills         segmented control, week strip and month grid share one pill each (250 ms ease in-out)
// Reduce Motion turns every one of these into an instant change.

// MARK: - Motion tokens

enum Motion {
    static let instant = 0.1, fast = 0.2, pillTime = 0.25, base = 0.3, slow = 0.45
    static func easeOut(_ d: Double = Motion.base) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }
    static let pill = Animation.timingCurve(0.65, 0, 0.35, 1, duration: pillTime)
    static let spring = Animation.interpolatingSpring(stiffness: 300, damping: 30)
    static var off: Bool { UIAccessibility.isReduceMotionEnabled }
    /// The animation to use, or none when the person has Reduce Motion on.
    static func on(_ a: Animation) -> Animation? { off ? nil : a }
}

// MARK: - Model

func hexColor(_ s: String?) -> Color {
    let h = (s ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return Color(red: 0.6, green: 0.64, blue: 0.7) }
    return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
}
private func text(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
func dayAdd(_ k: String, _ n: Int) -> String { dayISO(Calendar.current.date(byAdding: .day, value: n, to: dateOf(k)) ?? dateOf(k)) }
private func fmt(_ k: String, _ f: String) -> String {
    let d = DateFormatter(); d.locale = Locale(identifier: "en_US"); d.dateFormat = f
    return d.string(from: dateOf(k))
}
/// "19:00" -> "7:00 PM"
private func time12(_ t: String) -> String {
    let p = t.split(separator: ":").compactMap { Int($0) }
    guard p.count >= 2 else { return t }
    return String(format: "%d:%02d %@", (p[0] + 11) % 12 + 1, p[1], p[0] % 24 < 12 ? "AM" : "PM")
}
private func minutes(_ t: String?) -> Int? {
    guard let t else { return nil }
    let p = t.split(separator: ":").compactMap { Int($0) }
    return p.count >= 2 ? p[0] * 60 + p[1] : nil
}

struct Face: Equatable {
    let url: String, ini: String
    init(_ o: [String: Any]) { url = (o["url"] as? String) ?? ""; ini = (o["ini"] as? String) ?? "" }
}
struct CalItem: Identifiable, Equatable {
    let id: String, kind: String, title: String, day: String
    let at: String?, end: String?
    var done: Bool
    let canToggle: Bool, canEdit: Bool
    let colorHex: String?, tag: String?, who: [String], when: String?, location: String?, notes: String?, link: String?
    let projectId: String?, pn: String?, pname: String?, pcHex: String?
    let faces: [Face], mcHex: String?
    var color: Color { hexColor(colorHex) }
    /// One row on screen (an event that spans days has a row on each)
    var key: String { id + "@" + day }

    init?(_ o: [String: Any]) {
        guard let id = o["id"] as? String, let title = o["title"] as? String else { return nil }
        self.id = id; self.title = title
        kind = (o["kind"] as? String) ?? "event"; day = (o["day"] as? String) ?? ""
        at = text(o["at"]); end = text(o["end"])
        done = (o["done"] as? Bool) ?? false
        canToggle = (o["canToggle"] as? Bool) ?? false; canEdit = (o["canEdit"] as? Bool) ?? false
        colorHex = text(o["color"]); tag = text(o["tag"]); who = (o["who"] as? [String]) ?? []
        when = text(o["when"]); location = text(o["location"]); notes = text(o["notes"]); link = text(o["link"])
        projectId = text(o["projectId"]); pn = text(o["pn"]); pname = text(o["pname"]); pcHex = text(o["pc"])
        faces = ((o["faces"] as? [[String: Any]]) ?? []).map { Face($0) }; mcHex = text(o["mc"])
    }
    var kindWord: String {
        switch kind { case "task": return "Task"; case "milestone": return "Milestone"; case "deliverable": return "Deliverable"; case "bill": return "Bill"; default: return "Event" }
    }
    var symbol: String {
        switch kind { case "task": return "circle"; case "milestone": return "flag"; case "deliverable": return "shippingbox"; case "bill": return "dollarsign.circle"; default: return "calendar" }
    }
}
struct CalDay: Identifiable, Equatable { let k: String; var items: [CalItem]; var id: String { k } }
struct CalPerson: Identifiable, Equatable { let id: String, name: String, face: Face }

@MainActor final class CalModel: ObservableObject {
    static let shared = CalModel()
    @Published var today = dayISO(Date())
    @Published var cursor = dayISO(Date())
    @Published var view = "list"
    @Published var who = "all"
    @Published var people: [CalPerson] = []
    @Published var days: [CalDay] = []
    @Published var late: [CalItem] = []
    @Published var loaded = false
    @Published var navyTheme = Theme.navy
    /// where the portal's header ends and its tab bar begins: the screen draws between them
    @Published var top: CGFloat = 0
    @Published var bottom: CGFloat = 0
    @Published var detail: CalItem? { didSet { onModal?(detail != nil) } }
    @Published var detailKey = ""
    @Published var errorId = ""
    @Published var errorTick = 0
    @Published var errorText = ""
    var onModal: ((Bool) -> Void)?
    private var pending: [String: Bool] = [:] // ticks shown before the portal has saved them
    private var localAt = Date.distantPast    // when the person last changed day / view / person here

    func apply(_ o: [String: Any]) {
        today = (o["today"] as? String) ?? today
        if Date().timeIntervalSince(localAt) > 1.2 { // a snapshot that was already on its way must not undo a tap
            if let c = o["cursor"] as? String, c != cursor { cursor = c }
            if let v = o["view"] as? String, v != view { view = v }
            if let w = o["who"] as? String, w != who { who = w }
        }
        people = ((o["people"] as? [[String: Any]]) ?? []).compactMap { p in
            guard let id = p["id"] as? String else { return nil }
            return CalPerson(id: id, name: (p["name"] as? String) ?? "", face: Face(p))
        }
        var seen: [String: Bool] = [:]
        func parse(_ raw: Any?) -> [CalItem] {
            ((raw as? [[String: Any]]) ?? []).compactMap { CalItem($0) }.map { it in
                seen[it.id] = it.done
                guard let want = pending[it.id], want != it.done else { return it }
                var x = it; x.done = want; return x
            }
        }
        let newDays = ((o["days"] as? [[String: Any]]) ?? []).compactMap { d -> CalDay? in
            guard let k = d["k"] as? String else { return nil }
            return CalDay(k: k, items: parse(d["items"]))
        }
        let newLate = parse(o["late"])
        for (id, want) in pending where seen[id] == want || seen[id] == nil { pending[id] = nil }
        if newDays != days { days = newDays }
        if newLate != late { late = newLate }
        if !((o["loading"] as? Bool) ?? false) || !newDays.isEmpty { loaded = true }
        if let d = detail, let fresh = find(d.id, day: d.day) { if fresh != d { detail = fresh } }
    }
    func items(_ k: String) -> [CalItem] { days.first { $0.k == k }?.items ?? [] }
    func busy(_ k: String) -> Bool { !items(k).isEmpty }
    private func find(_ id: String, day: String) -> CalItem? {
        items(day).first { $0.id == id } ?? late.first { $0.id == id } ?? days.lazy.flatMap { $0.items }.first { $0.id == id }
    }

    func act(_ a: String, _ extra: [String: Any] = [:]) {
        var msg: [String: Any] = ["type": "calAct", "act": a]
        for (k, v) in extra { msg[k] = v }
        PortalController.current?.send(msg)
    }
    func setCursor(_ k: String) { guard k != cursor else { return }; localAt = Date(); cursor = k; act("cursor", ["day": k]) }
    func setView(_ v: String) { guard v != view else { return }; localAt = Date(); view = v; act("view", ["view": v]) }
    func setWho(_ id: String) { guard id != who else { return }; localAt = Date(); who = id; act("who", ["id": id]) }
    /// arrows: a week at a time in List and Day, a month at a time in Month
    func shift(_ n: Int) {
        if view == "month" {
            let cal = Calendar.current
            let first = cal.date(from: cal.dateComponents([.year, .month], from: dateOf(cursor))) ?? dateOf(cursor)
            setCursor(dayISO(cal.date(byAdding: .month, value: n, to: first) ?? first))
        } else { setCursor(dayAdd(cursor, 7 * n)) }
    }

    /// Tick or untick: shown at once, saved by the portal, undone if the portal reports a failure.
    func toggle(_ it: CalItem) {
        let next = !it.done
        pending[it.id] = next
        setDone(it.id, next)
        if next { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        act("toggle", ["id": it.id, "done": next])
    }
    private func setDone(_ id: String, _ v: Bool) {
        for i in days.indices { for j in days[i].items.indices where days[i].items[j].id == id { days[i].items[j].done = v } }
        for j in late.indices where late[j].id == id { late[j].done = v }
        if var d = detail, d.id == id { d.done = v; detail = d }
    }
    func failed(_ id: String, _ msg: String) {
        if let want = pending[id] { pending[id] = nil; setDone(id, !want) }
        errorText = msg.isEmpty ? "That didn't save. Try again." : msg
        errorId = id; errorTick += 1
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.errorText = "" }
    }

    func open(_ it: CalItem, key: String) { withAnimation(Motion.on(Motion.easeOut())) { detailKey = key; detail = it } }
    func close() { withAnimation(Motion.on(Motion.easeOut(Motion.fast))) { detail = nil } }
}

// MARK: - Colours

private var sheetFill: Color { Theme.navy ? Color(red: 10 / 255, green: 46 / 255, blue: 72 / 255) : Color(red: 0.95, green: 0.95, blue: 0.97) }
private var cellFill: Color { Theme.navy ? Color(red: 22 / 255, green: 69 / 255, blue: 102 / 255) : .white }
private var trayFill: Color { Color(red: 118 / 255, green: 118 / 255, blue: 128 / 255).opacity(0.24) }
private var pillFill: Color { Theme.navy ? Color(red: 42 / 255, green: 93 / 255, blue: 130 / 255) : .white }
private var hairline: Color { Theme.navy ? Color.white.opacity(0.14) : Color.black.opacity(0.12) }

// MARK: - Small pieces

/// The check that draws itself when something is ticked
struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.2, y: r.minY + r.height * 0.54))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: r.minY + r.height * 0.75))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.3))
        return p
    }
}
/// Open circle <-> filled check, crossfaded with scale and blur; the check stroke draws over 250 ms.
struct TickMark: View {
    let done: Bool
    var size: CGFloat = 24
    var body: some View {
        ZStack {
            Circle().strokeBorder(cream, lineWidth: 1.8)
                .opacity(done ? 0 : 1).scaleEffect(done ? 0.25 : 1).blur(radius: done ? 4 : 0)
            ZStack {
                Circle().fill(cream)
                CheckShape().trim(from: 0, to: done ? 1 : 0)
                    .stroke(navy, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .animation(Motion.on(Motion.easeOut(0.25)), value: done)
            }
            .opacity(done ? 1 : 0).scaleEffect(done ? 1 : 0.25).blur(radius: done ? 0 : 4)
        }
        .frame(width: size, height: size)
        .animation(Motion.on(Motion.easeOut(Motion.fast)), value: done)
    }
}
/// Error shake: 8 pt each way, three times
struct Shake: GeometryEffect {
    var t: CGFloat
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 8 * sin(t * .pi * 6), y: 0)) }
}
/// Shares one frame between a row and the details card, unless Reduce Motion is on
struct Hero: ViewModifier {
    let id: String, ns: Namespace.ID
    func body(content: Content) -> some View {
        if Motion.off { content } else { content.matchedGeometryEffect(id: id, in: ns) }
    }
}
struct ProjectPill: View {
    let number: String, colorHex: String?
    var size: CGFloat = 11
    var body: some View {
        Text(number).font(.system(size: size, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(hexColor(colorHex), in: RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Item icons and faces (the same drawings as the website's calendar: components/MarkIcon.tsx)

private func rgb(_ hex: String?) -> (Double, Double, Double) {
    let h = (hex ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return (2 / 255, 37 / 255, 61 / 255) }
    return (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
}
/// `part` of the colour, the rest black (toward: 0) or white (toward: 1)
private func mix(_ hex: String?, _ part: Double, toward: Double) -> Color {
    let c = rgb(hex)
    return Color(red: c.0 * part + toward * (1 - part), green: c.1 * part + toward * (1 - part), blue: c.2 * part + toward * (1 - part))
}
private struct Glyph: Shape {
    let kind: String
    func path(in r: CGRect) -> Path {
        var p = Path()
        if kind == "deliverable" { // paper airplane
            p.move(to: CGPoint(x: 17.6, y: 6.4)); p.addLine(to: CGPoint(x: 5.8, y: 11.2)); p.addLine(to: CGPoint(x: 10.2, y: 12.9)); p.addLine(to: CGPoint(x: 11.9, y: 17.3)); p.closeSubpath()
            p.move(to: CGPoint(x: 17.6, y: 6.4)); p.addLine(to: CGPoint(x: 10.2, y: 12.9))
        } else if kind == "pin" { // map pin, drawn in a 24 x 30 box
            p.move(to: CGPoint(x: 12, y: 28.5))
            p.addCurve(to: CGPoint(x: 3, y: 11.5), control1: CGPoint(x: 12, y: 28.5), control2: CGPoint(x: 3, y: 18.6))
            p.addArc(center: CGPoint(x: 12, y: 11.5), radius: 9, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            p.addCurve(to: CGPoint(x: 12, y: 28.5), control1: CGPoint(x: 21, y: 18.6), control2: CGPoint(x: 12, y: 28.5))
            p.closeSubpath()
        } else if kind == "pincheck" {
            p.move(to: CGPoint(x: 8.2, y: 11.6)); p.addLine(to: CGPoint(x: 10.8, y: 14.2)); p.addLine(to: CGPoint(x: 15.8, y: 9))
        } else { // calendar page
            p.addRoundedRect(in: CGRect(x: 7, y: 8, width: 10, height: 9), cornerSize: CGSize(width: 1.5, height: 1.5))
            p.move(to: CGPoint(x: 7, y: 11)); p.addLine(to: CGPoint(x: 17, y: 11))
            p.move(to: CGPoint(x: 9.5, y: 6.5)); p.addLine(to: CGPoint(x: 9.5, y: 9.5))
            p.move(to: CGPoint(x: 14.5, y: 6.5)); p.addLine(to: CGPoint(x: 14.5, y: 9.5))
        }
        let k = r.width / 24
        return p.applying(CGAffineTransform(scaleX: k, y: k))
    }
}
/// Event = calendar page in a ring, deliverable = paper airplane in a ring (both fill once done), milestone = map pin.
struct MarkIcon: View {
    let it: CalItem
    var size: CGFloat = 24
    var body: some View {
        let mc = mix(it.mcHex, 0.85, toward: 0)
        let line = StrokeStyle(lineWidth: 1.5 * size / 24, lineCap: .round, lineJoin: .round)
        Group {
            if it.kind == "milestone" {
                ZStack {
                    Glyph(kind: "pin").fill(it.done ? hexColor(it.mcHex ?? "#02253d") : mix(it.mcHex, 0.7, toward: 1))
                    Glyph(kind: "pin").stroke(Color(red: 0.11, green: 0.12, blue: 0.14), style: StrokeStyle(lineWidth: 2 * size / 24, lineJoin: .round))
                    if it.done { Glyph(kind: "pincheck").stroke(.white, style: StrokeStyle(lineWidth: 2.4 * size / 24, lineCap: .round, lineJoin: .round)) }
                    else { Circle().fill(.white).overlay(Circle().stroke(Color(red: 0.11, green: 0.12, blue: 0.14), lineWidth: 2 * size / 24)).frame(width: 7.2 * size / 24, height: 7.2 * size / 24).position(x: size / 2, y: 11.5 * size / 24) }
                }
                .frame(width: size, height: size * 1.25)
            } else if it.kind == "bill" {
                Image(systemName: "dollarsign.circle").font(.system(size: size * 0.9)).foregroundStyle(.secondary)
            } else {
                ZStack {
                    Circle().fill(it.done ? mc : .white).padding(size / 24)
                    Circle().strokeBorder(mc, lineWidth: 1.6 * size / 24).padding(size / 48)
                    if it.kind == "deliverable" && it.done { Glyph(kind: "deliverable").fill(.white) }
                    Glyph(kind: it.kind == "deliverable" ? "deliverable" : "event").stroke(it.done ? .white : mc, style: line)
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}
/// Round profile pictures (initials until the picture loads, or when there is none)
struct Faces: View {
    let faces: [Face]
    var size: CGFloat = 22
    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(faces.enumerated()), id: \.offset) { _, f in
                ZStack {
                    Circle().fill(navy)
                    Text(f.ini).font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(.white)
                    if let u = URL(string: f.url), !f.url.isEmpty {
                        AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                }
                .frame(width: size, height: size).clipShape(Circle())
                .overlay(Circle().strokeBorder(surface, lineWidth: 1.5))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - A row

struct CalRow: View {
    let it: CalItem
    @ObservedObject var m: CalModel
    let ns: Namespace.ID
    var scope = ""
    var trailing: String?
    @State private var pulse = false
    @State private var shake: CGFloat = 0
    private var key: String { scope + it.key }

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(it.color).frame(width: 4).padding(.vertical, 2)
            lead
            VStack(alignment: .leading, spacing: 2) {
                if let pn = it.pn {
                    HStack(spacing: 6) {
                        ProjectPill(number: pn, colorHex: it.pcHex)
                        Text(it.pname ?? "").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                HStack(spacing: 8) {
                    if !it.faces.isEmpty { Faces(faces: it.faces) }
                    Text(it.title).font(.system(size: 17)).strikethrough(it.done).foregroundStyle(it.done ? Color.secondary : ink).lineLimit(1)
                    if let tag = it.tag {
                        // the calendar's name, tinted with that calendar's color (My account → Other calendars)
                        Text(tag).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.opacity(0.85)).lineLimit(1).fixedSize()
                            .padding(.horizontal, 8).padding(.vertical, 1)
                            .background(it.color.opacity(0.3), in: Capsule()).overlay(Capsule().strokeBorder(it.color.opacity(0.85), lineWidth: 1))
                    }
                }
            }
            Spacer(minLength: 8)
            Text(trailing ?? it.at.map { time12($0) } ?? "all-day").font(.system(size: 15)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        .padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 6)
        .frame(minHeight: 56)
        .background { if m.detail == nil || m.detailKey != key { Rectangle().fill(surface).modifier(Hero(id: key, ns: ns)) } }
        .contentShape(Rectangle())
        .onTapGesture { m.open(it, key: key) }
        .modifier(Shake(t: shake))
        .onChange(of: m.errorTick) { _, _ in
            guard m.errorId == it.id else { return }
            if Motion.off { return }
            shake = 0
            withAnimation(.linear(duration: 0.4)) { shake = 1 }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var lead: some View {
        if it.kind == "task" {
            Button {
                m.toggle(it)
                guard !Motion.off else { return }
                withAnimation(Motion.easeOut(0.12)) { pulse = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withAnimation(Motion.easeOut(0.18)) { pulse = false } }
            } label: {
                TickMark(done: it.done).scaleEffect(pulse ? 1.04 * 1.12 : 1) // the mark is small, so its pulse is a touch larger than the 1.04 used on buttons
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -8)
            .accessibilityLabel(it.done ? "Mark not done" : "Mark done")
        } else {
            MarkIcon(it: it).frame(width: 28)
        }
    }
}

/// Rows in one rounded panel with hairlines between them
struct CalGroup: View {
    let items: [CalItem]
    @ObservedObject var m: CalModel
    let ns: Namespace.ID
    var scope = ""
    var trailing: ((CalItem) -> String?)?
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.key) { i, it in
                if i > 0 { Rectangle().fill(hairline).frame(height: 0.5).padding(.leading, 24) }
                CalRow(it: it, m: m, ns: ns, scope: scope, trailing: trailing?(it))
            }
        }
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Screen

struct CalScreen: View {
    @ObservedObject var m: CalModel
    @Namespace private var ns
    @State private var seg = "list"
    @State private var lateOpen = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                Color.clear.frame(height: m.top).allowsHitTesting(false)
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(paper).clipped()
                Color.clear.frame(height: m.bottom).allowsHitTesting(false)
            }
            if let it = m.detail {
                // 6 stage the focus: dim and blur everything behind the card
                ZStack { Rectangle().fill(.ultraThinMaterial).opacity(0.55); Color.black.opacity(0.45) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle()).onTapGesture { m.close() }
                    .transition(.opacity)
                    .accessibilityLabel("Close details").accessibilityAddTraits(.isButton)
                CalDetail(it: it, m: m, ns: ns, heroKey: m.detailKey)
                    .transition(Motion.off ? .opacity : .asymmetric(insertion: .opacity, removal: .move(edge: .bottom).combined(with: .opacity)))
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(m.navyTheme ? .dark : .light)
        .onAppear { seg = m.view }
        .onChange(of: m.view) { _, v in if seg != v { seg = v } }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            if m.view == "month" { monthGrid } else { weekStrip }
            segmented
            if !m.errorText.isEmpty {
                Text(m.errorText).font(.system(size: 14)).foregroundStyle(Color(red: 1, green: 0.7, blue: 0.67))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 16).padding(.top, 10)
            }
            // 7: the views themselves swap at once; only the pill above moves
            Group {
                if m.view == "day" { dayView }
                else if m.view == "month" { ScrollView { monthDay.padding(16) } }
                else { listView }
            }
            .transaction { $0.animation = nil }
        }
    }

    // MARK: header — people | ‹ date › | filter

    private var title: String { m.view == "month" ? fmt(m.cursor, "MMMM yyyy") : m.cursor == m.today ? "Today" : fmt(m.cursor, "EEEE") }
    private var subtitle: String? { m.view == "month" ? nil : m.cursor == m.today ? fmt(m.cursor, "EEE, MMM d") : fmt(m.cursor, "MMM d, yyyy") }

    private var header: some View {
        HStack(spacing: 0) {
            Menu {
                Button { m.setWho("all") } label: { if m.who == "all" { Label("Everyone", systemImage: "checkmark") } else { Text("Everyone") } }
                ForEach(m.people) { p in
                    Button { m.setWho(p.id) } label: { if m.who == p.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) } }
                }
            } label: {
                Group {
                    if let p = m.people.first(where: { $0.id == m.who }) { Faces(faces: [p.face], size: 30) }
                    else { Image(systemName: "person.2").font(.system(size: 20)) }
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Whose calendar")
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                Button { m.shift(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(m.view == "month" ? "Previous month" : "Previous week")
                Button { m.setCursor(m.today) } label: {
                    VStack(spacing: 0) {
                        Text(title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                        if let s = subtitle { Text(s).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .frame(minWidth: 108, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint("Goes to today")
                Button { m.shift(1) } label: { Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(m.view == "month" ? "Next month" : "Next week")
            }
            .background(trayFill, in: Capsule())
            Spacer(minLength: 4)
            Button { m.act("filters") } label: {
                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Calendars to show")
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .padding(.horizontal, 10).padding(.top, 8)
    }

    // MARK: week strip and month grid (11: the selected day's circle slides)

    private func dayCell(_ k: String, inMonth: Bool = true, letter: String? = nil, pill: String) -> some View {
        let on = k == m.cursor, isToday = k == m.today
        return Button { withAnimation(Motion.on(Motion.pill)) { m.setCursor(k) } } label: {
            VStack(spacing: 3) {
                if let letter { Text(letter).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
                Text(String(Int(k.suffix(2)) ?? 0)).font(.system(size: 17, weight: on || isToday ? .bold : .medium))
                    .foregroundStyle(on ? navy : inMonth ? ink : Color.secondary.opacity(0.6))
                    .frame(width: 36, height: 36)
                    .background { if on { Circle().fill(cream).matchedGeometryEffect(id: pill, in: ns) } }
                    .overlay { if isToday && !on { Circle().strokeBorder(cream, lineWidth: 1.5) } }
                Circle().fill(m.busy(k) && inMonth ? Color.secondary.opacity(0.8) : .clear).frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fmt(k, "EEEE, MMMM d") + (m.busy(k) ? ", has items" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private var weekStrip: some View {
        let d = dateOf(m.cursor)
        let sunday = dayAdd(m.cursor, -(Calendar.current.component(.weekday, from: d) - 1))
        let letters = ["S", "M", "T", "W", "T", "F", "S"]
        return HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in dayCell(dayAdd(sunday, i), letter: letters[i], pill: "weekPill") } }
            .padding(.horizontal, 10).padding(.top, 8)
    }
    private var monthGrid: some View {
        let cal = Calendar.current
        let first = cal.date(from: cal.dateComponents([.year, .month], from: dateOf(m.cursor))) ?? dateOf(m.cursor)
        let firstK = dayISO(first)
        let offset = cal.component(.weekday, from: first) - 1
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let rows = Int(ceil(Double(offset + count) / 7))
        let start = dayAdd(firstK, -offset)
        let month = String(firstK.prefix(7))
        return VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, l in Text(l).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity) } }
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 0) { ForEach(0..<7, id: \.self) { c in
                    let k = dayAdd(start, r * 7 + c)
                    dayCell(k, inMonth: k.hasPrefix(month), pill: "monthPill")
                } }
            }
        }
        .padding(.horizontal, 10).padding(.top, 10)
    }

    // MARK: List / Day / Month (11: one pill slides; the content swaps at once)

    private var segmented: some View {
        HStack(spacing: 0) {
            ForEach([("list", "List"), ("day", "Day"), ("month", "Month")], id: \.0) { k, label in
                Button {
                    withAnimation(Motion.on(Motion.pill)) { seg = k }
                    m.setView(k)
                } label: {
                    Text(label).font(.system(size: 13, weight: seg == k ? .semibold : .medium)).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background { if seg == k { RoundedRectangle(cornerRadius: 7).fill(pillFill).shadow(color: .black.opacity(0.2), radius: 3, y: 1).matchedGeometryEffect(id: "segPill", in: ns) } }
                        .contentShape(Rectangle().inset(by: -8)) // 44 pt tall to the touch
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(seg == k ? .isSelected : [])
            }
        }
        .padding(2)
        .background(trayFill, in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, 16).padding(.top, 10)
    }

    // MARK: List

    private func dayLabel(_ k: String) -> String {
        if k == m.today { return "Today" }
        if k == dayAdd(m.today, 1) { return "Tomorrow · " + fmt(k, "EEE, MMM d") }
        return fmt(k, "EEEE, MMM d")
    }
    private func sectionTitle(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
    private var listView: some View {
        let until = dayAdd(m.cursor, 35)
        let list = m.days.filter { $0.k >= m.cursor && $0.k < until && !$0.items.isEmpty }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if !m.late.isEmpty { lateBar }
                ForEach(list) { d in
                    VStack(spacing: 0) {
                        sectionTitle(dayLabel(d.k))
                        CalGroup(items: d.items, m: m, ns: ns)
                    }
                }
                if list.isEmpty {
                    Group {
                        if m.loaded { Text("Nothing scheduled in the next few weeks.").foregroundStyle(.secondary) } else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(16)
        }
        .refreshable { await m.act("hello"); try? await Task.sleep(nanoseconds: 600_000_000) }
    }
    private var lateBar: some View {
        VStack(spacing: 8) {
            Button { lateOpen.toggle() } label: {
                HStack(spacing: 10) {
                    Circle().fill(Color(red: 1, green: 0.54, blue: 0.4)).frame(width: 8, height: 8)
                    (Text("\(m.late.count)").bold() + Text(m.late.count == 1 ? " earlier task not done" : " earlier tasks not done")).font(.system(size: 15)).foregroundStyle(ink)
                    Spacer()
                    Image(systemName: lateOpen ? "chevron.up" : "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).frame(minHeight: 44).background(surface, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if lateOpen { CalGroup(items: m.late, m: m, ns: ns, scope: "late:", trailing: { fmt($0.day, "MMM d") }) }
        }
    }

    // MARK: Month: the chosen day under the grid

    private var monthDay: some View {
        let items = m.items(m.cursor)
        return VStack(spacing: 0) {
            sectionTitle(fmt(m.cursor, "EEEE, MMM d"))
            if items.isEmpty { Text(m.loaded ? "Nothing scheduled." : "Loading…").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 24) }
            else { CalGroup(items: items, m: m, ns: ns) }
        }
    }

    // MARK: Day: all-day strip, then the hours

    private let hourH: CGFloat = 52
    private struct Block: Identifiable { let it: CalItem; let a: Int, b: Int; var col = 0, cols = 1; var id: String { it.key } }
    private func blocks(_ items: [CalItem]) -> [Block] {
        var out: [Block] = []
        var cluster: [Int] = [], ends: [Int] = [], clusterEnd = -1
        func flush() { for i in cluster { out[i].cols = max(1, ends.count) }; cluster = []; ends = [] }
        for it in items.sorted(by: { ($0.at ?? "") < ($1.at ?? "") }) {
            guard let a = minutes(it.at) else { continue }
            let b = max(minutes(it.end) ?? (a + 30), a + 30)
            if a >= clusterEnd { flush(); clusterEnd = -1 }
            var col = ends.firstIndex { $0 <= a } ?? ends.count
            if col == ends.count { ends.append(b) } else { ends[col] = b }
            col = min(col, 3)
            out.append(Block(it: it, a: a, b: min(b, 1440), col: col))
            cluster.append(out.count - 1)
            clusterEnd = max(clusterEnd, b)
        }
        flush()
        return out
    }
    private var dayView: some View {
        let items = m.items(m.cursor)
        let allDay = items.filter { $0.at == nil }
        let timed = blocks(items)
        let nowMin = Calendar.current.component(.hour, from: Date()) * 60 + Calendar.current.component(.minute, from: Date())
        return VStack(spacing: 0) {
            if !allDay.isEmpty { CalGroup(items: allDay, m: m, ns: ns, scope: "day:").padding(.horizontal, 16).padding(.top, 12) }
            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(h == 0 ? "" : "\((h + 11) % 12 + 1) \(h < 12 ? "AM" : "PM")").font(.system(size: 11)).foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .trailing).offset(y: -7)
                                    Rectangle().fill(hairline).frame(height: 0.5)
                                }
                                .frame(height: hourH, alignment: .top).id(h)
                            }
                        }
                        GeometryReader { geo in
                            let w = max(0, geo.size.width - 56)
                            ForEach(timed) { b in
                                let bw = w / CGFloat(min(b.cols, 4))
                                Button { m.open(b.it, key: "day:" + b.it.key) } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(b.it.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink).lineLimit(2)
                                        if b.b - b.a >= 45 { Text(time12(b.it.at ?? "") + (b.it.pn.map { " · " + $0 } ?? "")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                    .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 4)
                                    .frame(width: max(0, bw - 3), height: max(24, CGFloat(b.b - b.a) / 60 * hourH - 2), alignment: .topLeading)
                                    .background(b.it.color.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(b.it.color).frame(width: 4).padding(.vertical, 3).padding(.leading, 1) }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .offset(x: 56 + CGFloat(b.col) * bw, y: CGFloat(b.a) / 60 * hourH + 1)
                            }
                            if m.cursor == m.today {
                                HStack(spacing: 0) { Circle().fill(.red).frame(width: 8, height: 8); Rectangle().fill(.red).frame(height: 1.5) }
                                    .offset(x: 48, y: CGFloat(nowMin) / 60 * hourH - 4).accessibilityHidden(true)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 24)
                }
                .onAppear { proxy.scrollTo(7, anchor: .top) }
                .onChange(of: m.cursor) { _, _ in proxy.scrollTo(7, anchor: .top) }
            }
        }
    }
}

// MARK: - Details card (half the screen; drag down to close)

struct CalDetail: View {
    let it: CalItem
    @ObservedObject var m: CalModel
    let ns: Namespace.ID
    let heroKey: String
    @State private var drag: CGFloat = 0
    @State private var shown = false
    @State private var pulse = false

    private struct Act: Identifiable { let id: String, label: String; let run: () -> Void }
    private var actions: [Act] {
        var a: [Act] = []
        if it.canEdit { a.append(Act(id: "edit", label: "Edit") { m.close(); m.act("edit", ["id": it.id]) }) }
        if let pid = it.projectId { a.append(Act(id: "project", label: "Open project") { m.close(); PortalController.current?.send(["type": "calNav", "id": pid]) }) }
        if let l = it.link, let url = URL(string: l) { a.append(Act(id: "google", label: "Open in Google Calendar") { UIApplication.shared.open(url) }) }
        return a
    }
    private var rows: [(String, String)] {
        var r: [(String, String)] = []
        r.append(("When", it.when ?? (fmt(it.day, "EEE, MMM d") + (it.at.map { " · " + time12($0) } ?? ""))))
        if !it.who.isEmpty { r.append((it.kind == "event" ? "With" : "Assigned", it.who.joined(separator: ", "))) }
        if let l = it.location { r.append(("Where", l)) }
        if it.canToggle { r.append(("Status", it.done ? "Done" : "Open")) }
        return r
    }

    var body: some View {
        let acts = actions
        let shownActs = Array(acts.prefix(it.canToggle ? 2 : 3)) // 9: at most three actions in view
        let more = Array(acts.dropFirst(shownActs.count))
        return VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5).frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 14)
            HStack(spacing: 8) {
                if it.kind == "task" { Image(systemName: "circle").font(.system(size: 13, weight: .semibold)) } else { MarkIcon(it: it, size: 20) }
                Text(it.kindWord).font(.system(size: 13, weight: .semibold))
                Spacer()
                Faces(faces: it.faces, size: 28)
            }
            .foregroundStyle(.secondary)
            Text(it.title).font(.system(size: 24, weight: .bold)).foregroundStyle(ink).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
            if let pn = it.pn {
                HStack(spacing: 8) { ProjectPill(number: pn, colorHex: it.pcHex, size: 13); Text(it.pname ?? "").font(.system(size: 16)).foregroundStyle(.secondary).lineLimit(1) }.padding(.top, 8)
            }
            // 5: the rows wipe in from the top
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    if i > 0 { Rectangle().fill(hairline).frame(height: 0.5).padding(.leading, 16) }
                    HStack(alignment: .top, spacing: 12) {
                        Text(r.0).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
                        Text(r.1).foregroundStyle(ink).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 17)).padding(.horizontal, 16).padding(.vertical, 11)
                }
                if let n = it.notes {
                    Rectangle().fill(hairline).frame(height: 0.5).padding(.leading, 16)
                    Text(n).font(.system(size: 16)).foregroundStyle(ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 11)
                }
            }
            .background(cellFill, in: RoundedRectangle(cornerRadius: 10))
            .mask(Rectangle().scaleEffect(x: 1, y: shown ? 1 : 0, anchor: .top))
            .padding(.top, 20)
            Spacer(minLength: 20)
            // 8: actions sit at the bottom, full width
            VStack(spacing: 10) {
                if it.canToggle {
                    Button {
                        m.toggle(it)
                        guard !Motion.off else { return }
                        withAnimation(Motion.easeOut(0.12)) { pulse = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withAnimation(Motion.easeOut(0.18)) { pulse = false } }
                    } label: {
                        HStack(spacing: 8) {
                            if it.done { CheckShape().trim(from: 0, to: 1).stroke(navy, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)).frame(width: 20, height: 20).transition(.opacity) }
                            Text(it.done ? "Done" : "Mark complete").font(.system(size: 17, weight: .semibold))
                        }
                        .foregroundStyle(navy).frame(maxWidth: .infinity, minHeight: 50).background(cream, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .scaleEffect(pulse ? 1.04 : 1)
                    .accessibilityHint(it.done ? "Marks it not done" : "")
                }
                ForEach(shownActs) { a in
                    Button(action: a.run) { Text(a.label).font(.system(size: 17, weight: .medium)).foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 50).background(trayFill, in: RoundedRectangle(cornerRadius: 12)) }
                }
                if !more.isEmpty {
                    Menu { ForEach(more) { a in Button(a.label, action: a.run) } } label: { Text("More").font(.system(size: 17, weight: .medium)).foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 44) }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.bottom, 34)
        .frame(maxWidth: .infinity, minHeight: UIScreen.main.bounds.height * 0.5, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .background { UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14).fill(sheetFill).modifier(Hero(id: heroKey, ns: ns)) }
        // 4: follows the finger down; stretches a little upward with rising resistance, then springs back
        .offset(y: drag >= 0 ? drag : -24 * (1 - exp(drag / 48)))
        .gesture(DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation.height }
            .onEnded { v in
                if v.translation.height > 120 || v.predictedEndTranslation.height > 320 { m.close() }
                withAnimation(Motion.on(Motion.spring)) { drag = 0 }
            })
        .onAppear { withAnimation(Motion.on(Motion.easeOut().delay(0.06))) { shown = true }; if Motion.off { shown = true } }
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: - Hosting

/// Full-screen container for the calendar. Outside the calendar's own area (the portal's header and tab bar) touches
/// pass through to the web page, except while the details card is up, when the whole screen belongs to the card.
final class CalContainer: UIView {
    var top: CGFloat = 0, bottom: CGFloat = 0
    var modal = false
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !modal && (point.y < top || point.y > bounds.height - bottom) { return nil }
        return super.hitTest(point, with: event)
    }
}
