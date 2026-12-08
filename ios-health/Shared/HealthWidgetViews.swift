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

/// The big number: the estimate for right now when there is one, otherwise the latest cuff reading.
struct HeroBP: View {
    let bp: HealthSnapshot.BP, size: CGFloat
    static func category(_ v: String) -> (String, Color)? {
        let p = v.split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2 else { return nil }
        let (s, d) = (p[0], p[1])
        let name = s >= 140 || d >= 90 ? "Stage 2 range" : s >= 130 || d >= 80 ? "Stage 1 range" : s >= 120 ? "Elevated range" : "Normal range"
        return (name, BPBars.color(s, d))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let e = bp.estimate {
                Text("ESTIMATE NOW").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HP.muted)
                Text(e.value).font(HP.mono(size)).foregroundStyle(HP.ink).lineLimit(1).minimumScaleFactor(0.6)
                if let c = HeroBP.category(e.value) { Text(c.0).font(.system(size: 12, weight: .semibold)).foregroundStyle(c.1) }
                Text(e.sub).font(.system(size: 10)).foregroundStyle(HP.muted).lineLimit(1).minimumScaleFactor(0.8)
            } else if let l = bp.latest {
                Text("LATEST READING").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HP.muted)
                Text(l.value).font(HP.mono(size)).foregroundStyle(HP.ink).lineLimit(1).minimumScaleFactor(0.6)
                Text(l.cat).font(.system(size: 12, weight: .semibold)).foregroundStyle(HP.tone(l.color))
                Text(l.sub).font(.system(size: 10)).foregroundStyle(HP.muted).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text("—").font(HP.mono(size)).foregroundStyle(HP.ink)
                Text("Log a reading in the app").font(.system(size: 11)).foregroundStyle(HP.muted)
            }
        }
    }
}

/// The latest cuff reading as a small cell (shown when the estimate takes the big number).
func latestStat(_ bp: HealthSnapshot.BP) -> HealthSnapshot.Stat? {
    guard bp.estimate != nil, let l = bp.latest else { return nil }
    return HealthSnapshot.Stat(label: "Latest reading", value: l.value, sub: l.sub.components(separatedBy: " · ").prefix(2).joined(separator: " "))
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

struct HealthLargeView: View {
    let snap: HealthSnapshot
    var now = Date()
    var body: some View {
        let bp = snap.bp ?? HealthSnapshot.BP(latest: nil, avg7: nil, avg30: nil, estimate: nil, series: [])
        VStack(alignment: .leading, spacing: 12) {
            WidgetHeader(snap: snap, now: now)
            HStack(alignment: .top) {
                HeroBP(bp: bp, size: 40)
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    if let l = latestStat(bp) { AvgCell(label: "Latest reading", stat: l) }
                    AvgCell(label: "7-day morning", stat: bp.avg7); AvgCell(label: "30-day morning", stat: bp.avg30)
                }
            }
            if !bp.series.isEmpty { BPBars(series: Array(bp.series.suffix(7))).frame(height: 104) } else { Spacer(minLength: 0) }
            Rectangle().fill(HP.track).frame(height: 1)
            HStack(spacing: 10) {
                Text("LAST NIGHT").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HP.muted).fixedSize()
                ForEach(Array((snap.night ?? []).prefix(3).enumerated()), id: \.offset) { StatCell(stat: $0.element) }
            }
            Spacer(minLength: 0)
        }
    }
}

struct HealthMediumView: View {
    let snap: HealthSnapshot
    var now = Date()
    var body: some View {
        let bp = snap.bp ?? HealthSnapshot.BP(latest: nil, avg7: nil, avg30: nil, estimate: nil, series: [])
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(snap: snap, now: now)
            HStack(alignment: .top, spacing: 12) {
                HeroBP(bp: bp, size: 32)
                if !bp.series.isEmpty { BPBars(series: Array(bp.series.suffix(5)), numbers: false).frame(height: 70) } else { Spacer() }
                VStack(alignment: .trailing, spacing: 6) { AvgCell(label: "Latest", stat: latestStat(bp) ?? bp.avg30); AvgCell(label: "7-day AM", stat: bp.avg7) }
            }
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
                HealthLargeView(snap: .empty).padding(16).frame(width: 364, height: 382).background(HP.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .padding(.top, 60).frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.35))
    }
}
