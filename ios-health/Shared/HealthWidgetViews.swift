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
            Text("HEALTH").font(.system(size: 11, weight: .semibold)).tracking(1.4).foregroundStyle(HP.muted)
            Spacer()
            Text(snap.day.isEmpty && snap.synced.isEmpty ? "Open the app to fill this" : stale ? "Open the app to update" : "Synced \(snap.synced)")
                .font(.system(size: 11)).foregroundStyle(stale ? HP.tone("amber") : HP.muted)
        }
    }
}

struct HealthLargeView: View {
    let snap: HealthSnapshot
    var now = Date()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WidgetHeader(snap: snap, now: now)
            HStack(spacing: 4) { ForEach(Array(snap.rings.prefix(3).enumerated()), id: \.offset) { RingView(ring: $0.element, size: 70) } }
            StepsBar(steps: snap.steps, goal: snap.stepsGoal)
            Rectangle().fill(HP.track).frame(height: 1)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(0..<2, id: \.self) { r in
                    GridRow {
                        ForEach(0..<3, id: \.self) { c in
                            let i = r * 3 + c
                            if i < snap.stats.count { StatCell(stat: snap.stats[i]) } else { Color.clear }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct HealthMediumView: View {
    let snap: HealthSnapshot
    var now = Date()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(snap: snap, now: now)
            HStack(spacing: 4) { ForEach(Array(snap.rings.prefix(3).enumerated()), id: \.offset) { RingView(ring: $0.element, size: 58) } }
            StepsBar(steps: snap.steps, goal: snap.stepsGoal)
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
