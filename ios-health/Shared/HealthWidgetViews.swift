import SwiftUI

/// Widget layouts, shared by the widget extension and the app's preview screen (used by the simulator test).
enum HP {
    static let bg = Color(red: 11 / 255, green: 13 / 255, blue: 16 / 255)
    static let card = Color(red: 21 / 255, green: 25 / 255, blue: 30 / 255)
    static let ink = Color(red: 232 / 255, green: 236 / 255, blue: 239 / 255)
    static let muted = Color(red: 138 / 255, green: 148 / 255, blue: 158 / 255)
    static let track = Color(red: 31 / 255, green: 38 / 255, blue: 45 / 255)
    static func tone(_ s: String) -> Color {
        switch s {
        case "blue": return Color(red: 74 / 255, green: 158 / 255, blue: 1)
        case "green": return Color(red: 61 / 255, green: 220 / 255, blue: 151 / 255)
        case "amber": return Color(red: 245 / 255, green: 165 / 255, blue: 36 / 255)
        case "red": return Color(red: 229 / 255, green: 72 / 255, blue: 77 / 255)
        default: return muted
        }
    }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

struct RingView: View {
    let ring: HealthSnapshot.Ring
    let size: CGFloat
    var body: some View {
        let w = size * 0.1
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(HP.track, lineWidth: w)
                if let f = ring.frac, f > 0 {
                    Circle().trim(from: 0, to: min(1, f)).stroke(HP.tone(ring.color), style: StrokeStyle(lineWidth: w, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(ring.value).font(HP.mono(size * 0.27)).foregroundStyle(HP.ink).minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, w * 1.4)
            }
            .frame(width: size, height: size)
            Text(ring.label.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(HP.ink)
        }
        .frame(maxWidth: .infinity)
    }
}

struct StepsBar: View {
    let steps: Int?, goal: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("Steps").font(.system(size: 12)).foregroundStyle(HP.muted)
                Spacer()
                Text(steps.map { $0.formatted() } ?? "—").font(HP.mono(13)).foregroundStyle(HP.ink)
                + Text(goal.map { " / \($0.formatted())" } ?? "").font(.system(size: 11)).foregroundStyle(HP.muted)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(HP.track)
                    Capsule().fill(HP.tone("green"))
                        .frame(width: g.size.width * min(1, Double(steps ?? 0) / Double(max(1, goal ?? 1))))
                }
            }
            .frame(height: 6)
        }
    }
}

struct StatCell: View {
    let stat: HealthSnapshot.Stat
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stat.label).font(.system(size: 11)).foregroundStyle(HP.muted).lineLimit(1)
            Text(stat.value).font(HP.mono(16)).foregroundStyle(HP.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(stat.sub.isEmpty ? " " : stat.sub).font(.system(size: 10)).foregroundStyle(HP.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WidgetHeader: View {
    let snap: HealthSnapshot, now: Date
    var stale: Bool {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return !snap.day.isEmpty && snap.day != f.string(from: now)
    }
    var body: some View {
        HStack {
            Text("BLOOD PRESSURE").font(.system(size: 11, weight: .semibold)).tracking(1.4).foregroundStyle(HP.muted)
            Spacer()
            Text(snap.day.isEmpty && snap.synced.isEmpty ? "Open the app to fill this" : stale ? "Open the app to update" : "Updated \(snap.synced)")
                .font(.system(size: 11)).foregroundStyle(stale ? HP.tone("amber") : HP.muted)
        }
    }
}

/// Each reading as a bar from diastolic to systolic, coloured by AHA category and labelled at both ends;
/// the latest is bright and earlier ones dimmed. Dashed lines mark the 130/80 goal.
struct BPBars: View {
    let series: [[Int]]
    var numbers = true
    static func color(_ s: Int, _ d: Int) -> Color {
        if s >= 140 || d >= 90 { return HP.tone("red") }
        if s >= 130 || d >= 80 { return Color(red: 244 / 255, green: 114 / 255, blue: 48 / 255) }
        if s >= 120 { return HP.tone("amber") }
        return HP.tone("green")
    }
    var body: some View {
        GeometryReader { g in
            let rows = series.filter { $0.count == 2 }
            let vals = rows.flatMap { $0 } + [130, 80]
            let lo = Double((vals.min() ?? 70) - 6), hi = Double((vals.max() ?? 140) + 6)
            let top: CGFloat = 14, bot: CGFloat = 14
            let y = { (v: Int) -> CGFloat in top + (g.size.height - top - bot) * (1 - CGFloat((Double(v) - lo) / max(1, hi - lo))) }
            let step = g.size.width / CGFloat(max(1, rows.count)), bw = min(22, step * 0.6)
            ZStack(alignment: .topLeading) {
                ForEach([130, 80], id: \.self) { gv in
                    Path { p in p.move(to: CGPoint(x: 0, y: y(gv))); p.addLine(to: CGPoint(x: g.size.width, y: y(gv))) }
                        .stroke(HP.muted.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { pair in
                    let i = pair.offset, r = pair.element
                    let last = i == rows.count - 1, cx = step * (CGFloat(i) + 0.5)
                    let ys = y(r[0]), yd = y(r[1])
                    Group {
                        RoundedRectangle(cornerRadius: min(6, bw / 3)).fill(BPBars.color(r[0], r[1]))
                            .frame(width: bw, height: max(3, yd - ys)).position(x: cx, y: (ys + yd) / 2)
                        if numbers || last {
                            Text("\(r[0])").font(HP.mono(last ? 11 : 9)).foregroundStyle(HP.ink).fixedSize().position(x: cx, y: ys - 7)
                            Text("\(r[1])").font(HP.mono(last ? 11 : 9)).foregroundStyle(HP.ink).fixedSize().position(x: cx, y: yd + 7)
                        }
                    }
                    .opacity(last ? 1 : 0.38)
                }
            }
        }
    }
}

func parseBP(_ v: String?) -> (s: Int, d: Int)? {
    guard let p = v?.split(separator: "/").compactMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), p.count == 2 else { return nil }
    return (p[0], p[1])
}

/// Same scale as the app: systolic 90→190 along the arc, diastolic mapped onto it (80↔130, 90↔140, 120↔180);
/// whichever number is worse places the marker.
enum Gauge {
    static let segs: [(Double, Double, Color)] = [(0, 0.3, HP.tone("green")), (0.3, 0.4, HP.tone("amber")),
        (0.4, 0.5, Color(red: 244 / 255, green: 114 / 255, blue: 48 / 255)), (0.5, 0.9, HP.tone("red")), (0.9, 1, Color(red: 142 / 255, green: 27 / 255, blue: 31 / 255))]
    static func eq(_ s: Int, _ d: Int) -> Double {
        let dd = Double(d)
        let de = d < 80 ? min(119, 90 + (dd - 50)) : d < 90 ? 130 + (dd - 80) : 140 + (dd - 90) * 4 / 3
        return max(Double(s), de)
    }
    static func frac(_ s: Int, _ d: Int) -> Double { min(1, max(0, (eq(s, d) - 90) / 100)) }
    static func cat(_ s: Int, _ d: Int) -> String {
        if s >= 180 || d >= 120 { return "Crisis range" }
        if s >= 140 || d >= 90 { return "Stage 2" }
        if s >= 130 || d >= 80 { return "Stage 1" }
        return s >= 120 ? "Elevated" : "Normal"
    }
    static func color(_ s: Int, _ d: Int) -> Color {
        if s >= 180 || d >= 120 { return segs[4].2 }
        return BPBars.color(s, d)
    }
    /// "Stage 1 · diastolic": the range, and which number puts you there.
    static func label(_ s: Int, _ d: Int) -> String {
        let c = cat(s, d)
        if c == "Normal" { return c }
        let sc = cat(s, 0), dc = cat(0, d)
        return "\(c) · " + (sc == c && dc == c ? "both numbers" : dc == c ? "diastolic" : "systolic")
    }
}

struct GaugeArc: View {
    var main: (s: Int, d: Int)?
    var est: (s: Int, d: Int)?
    var labels = true
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, lw = max(5, w * 0.045)
            let r = min(w / 2, g.size.height) - lw / 2 - 2
            let c = CGPoint(x: w / 2, y: g.size.height - (labels ? 12 : 2))
            let pt = { (f: Double) -> CGPoint in CGPoint(x: c.x + r * cos(.pi * (1 + f)), y: c.y + r * sin(.pi * (1 + f))) }
            ZStack {
                ForEach(0..<Gauge.segs.count, id: \.self) { i in
                    let sg = Gauge.segs[i]
                    Path { p in p.addArc(center: c, radius: r, startAngle: .radians(.pi * (1 + sg.0)), endAngle: .radians(.pi * (1 + sg.1)), clockwise: false) }
                        .stroke(sg.2, lineWidth: lw)
                }
                if let e = est {
                    Circle().fill(HP.bg).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: lw * 1.1, height: lw * 1.1).position(pt(Gauge.frac(e.s, e.d)))
                }
                if let m = main {
                    Circle().fill(.white).overlay(Circle().stroke(HP.bg, lineWidth: 2.5)).frame(width: lw * 1.7, height: lw * 1.7).position(pt(Gauge.frac(m.s, m.d)))
                }
                if labels {
                    Text("Normal").font(.system(size: 9)).foregroundStyle(HP.muted).position(x: c.x - r, y: c.y + 9)
                    Text("Crisis").font(.system(size: 9)).foregroundStyle(HP.muted).position(x: c.x + r, y: c.y + 9)
                }
            }
        }
    }
}

/// What the gauge marks: the 7-day morning average, or the latest cuff reading when there is no morning average yet.
struct GaugeData {
    let title: String, main: (s: Int, d: Int)?, est: (s: Int, d: Int)?, sub: String
    init(_ bp: HealthSnapshot.BP) {
        if let a = parseBP(bp.avg7?.value) { title = "7-day morning avg"; main = a; sub = bp.avg7?.sub ?? "" }
        else if let l = parseBP(bp.latest?.value) { title = "Latest reading"; main = l; sub = "" }
        else { title = "Blood pressure"; main = nil; sub = "" }
        est = parseBP(bp.estimate?.value)
    }
}

/// Gauge with the number and its range inside the arc.
struct GaugeHero: View {
    let gd: GaugeData
    var size: CGFloat = 34
    var labels = true
    var body: some View {
        ZStack(alignment: .bottom) {
            GaugeArc(main: gd.main, est: gd.est, labels: labels)
            VStack(spacing: 1) {
                Text(gd.title).font(.system(size: 10)).foregroundStyle(HP.muted).lineLimit(1)
                Text(gd.main.map { "\($0.s)/\($0.d)" } ?? "—").font(HP.mono(size)).foregroundStyle(HP.ink).lineLimit(1).minimumScaleFactor(0.6)
                if let m = gd.main {
                    Text(Gauge.label(m.s, m.d)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Gauge.color(m.s, m.d)).lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Text("Log a reading in the app").font(.system(size: 10)).foregroundStyle(HP.muted)
                }
            }
            .padding(.bottom, labels ? 6 : 0)
        }
    }
}

struct Tile: View {
    let label: String, value: String, hollow: Bool
    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                if hollow { Circle().stroke(.white, lineWidth: 1.5).frame(width: 7, height: 7) }
                Text(label).font(.system(size: 10)).foregroundStyle(HP.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(value).font(HP.mono(15)).foregroundStyle(HP.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9).fill(HP.card))
    }
}

struct WeekRow: View {
    let week: [HealthSnapshot.BP.Day]
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(week.enumerated()), id: \.offset) { pair in
                let w = pair.element
                VStack(spacing: 2) {
                    Text(w.d).font(.system(size: 9)).foregroundStyle(w.d == "Today" ? HP.ink : HP.muted).lineLimit(1)
                    if let s = w.s, let d = w.di {
                        Circle().fill(Gauge.color(s, d)).frame(width: 13, height: 13)
                        Text("\(s)\n\(d)").font(HP.mono(9)).foregroundStyle(HP.ink).multilineTextAlignment(.center).lineSpacing(-1)
                    } else {
                        Circle().stroke(HP.track, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2.5])).frame(width: 13, height: 13)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

func estimateTile(_ bp: HealthSnapshot.BP) -> Tile {
    let pm = bp.estimate?.sub.components(separatedBy: " · ").first ?? ""
    return Tile(label: "Estimate now \(pm)", value: bp.estimate?.value ?? "—", hollow: bp.estimate != nil)
}
func latestTile(_ bp: HealthSnapshot.BP) -> Tile {
    let t = bp.latest?.sub.components(separatedBy: " · ").dropFirst().first ?? ""
    return Tile(label: t.isEmpty ? "Latest cuff" : "Latest cuff · \(t)", value: bp.latest?.value ?? "—", hollow: false)
}

struct AvgCell: View {
    let label: String, stat: HealthSnapshot.Stat?
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text((stat?.label).flatMap { $0.isEmpty ? nil : $0 } ?? label).font(.system(size: 10)).foregroundStyle(HP.muted)
            Text(stat?.value ?? "—").font(HP.mono(16)).foregroundStyle(HP.ink)
            Text(stat?.sub ?? " ").font(.system(size: 9)).foregroundStyle(HP.muted)
        }
    }
}

enum PillColor {
    static let est = Color(red: 185 / 255, green: 168 / 255, blue: 1)
    static let estInk = Color(red: 34 / 255, green: 26 / 255, blue: 61 / 255)
    static let cuff = Color(red: 1, green: 176 / 255, blue: 138 / 255)
    static let cuffInk = Color(red: 58 / 255, green: 30 / 255, blue: 16 / 255)
}

/// A filled pill for one number: the estimate (purple) or the latest cuff reading (orange), matching its dot on the scale.
struct BPPill: View {
    let title: String, value: (s: Int, d: Int)?, empty: String, fill: Color, ink: Color
    var size: CGFloat = 24
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10)).foregroundStyle(ink.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.8)
            Text(value.map { "\($0.s)/\($0.d)" } ?? "—").font(HP.mono(size)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.6)
            Text(value.map { Gauge.label($0.s, $0.d) } ?? empty).font(.system(size: 10, weight: .semibold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill))
    }
}

func estPill(_ bp: HealthSnapshot.BP, size: CGFloat = 24) -> BPPill {
    let pm = bp.estimate?.sub.components(separatedBy: " · ").first ?? ""
    return BPPill(title: "Estimate now \(pm)", value: parseBP(bp.estimate?.value), empty: "Needs Garmin HR", fill: PillColor.est, ink: PillColor.estInk, size: size)
}
func cuffPill(_ bp: HealthSnapshot.BP, size: CGFloat = 24) -> BPPill {
    let t = bp.latest?.sub.components(separatedBy: " · ").dropFirst().first ?? ""
    return BPPill(title: t.isEmpty ? "Cuff" : "Cuff · \(t)", value: parseBP(bp.latest?.value), empty: "Log a reading", fill: PillColor.cuff, ink: PillColor.cuffInk, size: size)
}

/// Flat scale, spaced like the app's: a dot for the cuff reading and one for the estimate.
struct FlatScale: View {
    let bp: HealthSnapshot.BP
    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { g in
                let w = g.size.width, mid = g.size.height / 2
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(0..<Gauge.segs.count, id: \.self) { i in Rectangle().fill(Gauge.segs[i].2).frame(width: w * (Gauge.segs[i].1 - Gauge.segs[i].0)) }
                    }
                    .frame(height: 9).clipShape(Capsule())
                    ForEach(Array([(parseBP(bp.latest?.value), PillColor.cuff), (parseBP(bp.estimate?.value), PillColor.est)].enumerated()), id: \.offset) { pair in
                        if let v = pair.element.0 {
                            Circle().fill(pair.element.1).overlay(Circle().stroke(HP.bg, lineWidth: 2.5)).frame(width: 15, height: 15)
                                .position(x: w * Gauge.frac(v.s, v.d), y: mid)
                        }
                    }
                }
            }
            .frame(height: 15)
            HStack { Text("Normal"); Spacer(); Text("Crisis") }.font(.system(size: 8)).foregroundStyle(HP.muted)
        }
    }
}

struct HealthLargeView: View {
    let snap: HealthSnapshot
    var now = Date()
    var body: some View {
        let bp = snap.bp ?? HealthSnapshot.BP(latest: nil, avg7: nil, avg30: nil, estimate: nil, series: [], week: nil)
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(snap: snap, now: now)
            HStack(spacing: 8) { estPill(bp, size: 26); cuffPill(bp, size: 26) }
            FlatScale(bp: bp)
            if !bp.series.isEmpty { BPBars(series: Array(bp.series.suffix(7))).frame(maxHeight: .infinity) } else { Spacer(minLength: 0) }
            Rectangle().fill(HP.track).frame(height: 1)
            HStack(spacing: 10) {
                Text("LAST NIGHT").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HP.muted).fixedSize()
                ForEach(Array((snap.night ?? []).prefix(3).enumerated()), id: \.offset) { pair in
                    HStack(spacing: 4) {
                        Text(pair.element.label).font(.system(size: 10)).foregroundStyle(HP.muted).lineLimit(1)
                        Text(pair.element.value).font(HP.mono(12)).foregroundStyle(HP.ink).lineLimit(1).minimumScaleFactor(0.7)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct HealthMediumView: View {
    let snap: HealthSnapshot
    var now = Date()
    var body: some View {
        let bp = snap.bp ?? HealthSnapshot.BP(latest: nil, avg7: nil, avg30: nil, estimate: nil, series: [], week: nil)
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(snap: snap, now: now)
            HStack(spacing: 8) { estPill(bp, size: 24); cuffPill(bp, size: 24) }
            FlatScale(bp: bp)
        }
    }
}

struct HealthSmallView: View {
    let snap: HealthSnapshot
    var body: some View {
        let bp = snap.bp ?? HealthSnapshot.BP(latest: nil, avg7: nil, avg30: nil, estimate: nil, series: [], week: nil)
        VStack(spacing: 8) {
            if bp.estimate != nil { estPill(bp, size: 24) } else { cuffPill(bp, size: 24) }
            FlatScale(bp: bp)
            if bp.estimate != nil, let l = bp.latest { Text("Cuff \(l.value)").font(HP.mono(11)).foregroundStyle(PillColor.cuff).lineLimit(1) }
        }
    }
}

/// Shown instead of the app when launched with `-widgetPreview YES` (simulator test only): both widget sizes at real size.
struct WidgetPreviewScreen: View {
    var body: some View {
        let snap = WidgetStore.load() ?? .sample
        ScrollView {
            VStack(spacing: 24) {
                Text("Widget preview").font(.headline).foregroundStyle(.white)
                HealthLargeView(snap: snap).padding(16).frame(width: 364, height: 382).background(HP.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                HealthMediumView(snap: snap).padding(16).frame(width: 364, height: 170).background(HP.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                HealthSmallView(snap: snap).padding(16).frame(width: 170, height: 170).background(HP.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                HealthLargeView(snap: .empty).padding(16).frame(width: 364, height: 382).background(HP.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .padding(.top, 60).frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.35))
    }
}
