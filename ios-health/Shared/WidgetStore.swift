import Foundation
import Security

/// The summary the web app hands over for the home-screen widget. The page formats every value,
/// so the widget only lays it out. Kept in the shared keychain (no App Group needed), readable by the widget.
struct HealthSnapshot: Codable {
    struct Ring: Codable { var label: String; var value: String; var frac: Double?; var color: String }
    struct Stat: Codable {
        var label: String; var value: String; var sub: String
        init(label: String, value: String, sub: String) { self.label = label; self.value = value; self.sub = sub }
        // Missing pieces decode as empty text instead of rejecting the whole summary.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            label = (try? c.decode(String.self, forKey: .label)) ?? ""
            value = (try? c.decode(String.self, forKey: .value)) ?? "—"
            sub = (try? c.decode(String.self, forKey: .sub)) ?? ""
        }
    }
    var v: Int
    var at: String
    var day: String          // yyyy-MM-dd the numbers are for
    var synced: String       // time of the last Garmin sync, e.g. "7:48 PM"
    var rings: [Ring]
    var stats: [Stat]
    var steps: Int?
    var stepsGoal: Int?
    /// Blood pressure, the widget's main subject (absent in summaries from older app versions).
    struct BP: Codable {
        struct Reading: Codable { var value: String; var sub: String; var cat: String; var color: String }
        var latest: Reading?
        var avg7: Stat?
        var avg30: Stat?
        var estimate: Stat?
        var series: [[Int]]
        /// The last 7 days, each day's average reading (nil when nothing was logged). Absent in older summaries.
        struct Day: Codable { var d: String; var s: Int?; var di: Int? }
        var week: [Day]?
    }
    var bp: BP?
    var night: [Stat]?

    static let sample = HealthSnapshot(v: 1, at: "", day: "", synced: "7:48 PM",
        rings: [Ring(label: "Sleep", value: "71%", frac: 0.71, color: "blue"), Ring(label: "Battery", value: "82", frac: 0.82, color: "green"),
                Ring(label: "Strain", value: "7.7", frac: 0.37, color: "amber")],
        stats: [Stat(label: "Asleep", value: "6:03", sub: "11:03 PM – 7:28 AM"), Stat(label: "HRV", value: "48 ms", sub: "30-day avg 52"),
                Stat(label: "Resting HR", value: "55 bpm", sub: ""), Stat(label: "Stress", value: "31", sub: "avg today"),
                Stat(label: "Blood pressure", value: "128/80", sub: "Dec 7"), Stat(label: "Weight", value: "183.7 lb", sub: "7-day 183.9")],
        steps: 6930, stepsGoal: 9000,
        bp: BP(latest: BP.Reading(value: "128/80", sub: "Dec 7 · 7:30 AM · pulse 60", cat: "Stage 1", color: "amber"),
               avg7: Stat(label: "7-day AM", value: "124/81", sub: "6 readings"), avg30: Stat(label: "30-day AM", value: "126/82", sub: "22 readings"),
               estimate: Stat(label: "Estimate now", value: "127/83", sub: "±8 · 7:45 PM"),
               series: [[131, 86], [128, 84], [126, 83], [129, 82], [124, 80], [127, 82], [122, 79], [125, 81], [121, 78], [124, 80], [128, 80], [123, 79], [126, 81], [128, 80]],
               week: [.init(d: "Tue", s: nil, di: nil), .init(d: "Wed", s: 124, di: 82), .init(d: "Thu", s: nil, di: nil), .init(d: "Fri", s: 137, di: 106),
                      .init(d: "Sat", s: 122, di: 88), .init(d: "Sun", s: nil, di: nil), .init(d: "Today", s: 128, di: 94)]),
        night: [Stat(label: "Sleep", value: "6:03", sub: "score 71"), Stat(label: "HRV", value: "48 ms", sub: "avg 52"), Stat(label: "Resting HR", value: "55 bpm", sub: "")])
    static let empty = HealthSnapshot(v: 1, at: "", day: "", synced: "",
        rings: ["Sleep", "Battery", "Strain"].map { Ring(label: $0, value: "—", frac: nil, color: "gray") }, stats: [], steps: nil, stepsGoal: nil, bp: nil, night: nil)
}

enum WidgetStore {
    static let group: String = {
        let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String) ?? ""
        return prefix + "me.jabaya.health.shared"
    }()
    private static func base() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "me.jabaya.health",
         kSecAttrAccount as String: "widget-snapshot", kSecAttrAccessGroup as String: group]
    }
    /// Returns nil when saved, otherwise what went wrong (shown in the app's Settings).
    @discardableResult
    static func save(_ json: Data) -> String? {
        do { _ = try JSONDecoder().decode(HealthSnapshot.self, from: json) } catch { return "summary unreadable: \(error)" }
        let q = base()
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: json] as CFDictionary)
        if status == errSecItemNotFound {
            var add = q; add[kSecValueData as String] = json
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status == errSecSuccess ? nil : "keychain error \(status)"
    }
    static func load() -> HealthSnapshot? {
        var q = base(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(HealthSnapshot.self, from: d)
    }
}
