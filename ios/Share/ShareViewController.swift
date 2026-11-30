import SwiftUI
import UIKit
import UniformTypeIdentifiers

// "Share → Abaya": turn selected text, a link or a web page into an event, task, milestone, deliverable or project note,
// without leaving the app you're in. Saves through the widget function with this phone's link (WidgetLink.token,
// made when the Abaya app is opened signed in).

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(close: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) })
        let host = UIHostingController(rootView: ShareForm(m: model))
        addChild(host); view.addSubview(host.view); host.didMove(toParent: self)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                     host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        overrideUserInterfaceStyle = .dark
        model.read(extensionContext?.inputItems as? [NSExtensionItem] ?? [])
        Task { await model.loadOptions() }
    }
}

// MARK: - Model

struct SProject: Identifiable, Hashable, Decodable { let id: String, number: String, name: String, color: String }
struct SPerson: Identifiable, Hashable, Decodable { let id: String, name: String, me: Bool }

enum Kind: String, CaseIterable, Identifiable {
    case event, task, milestone, deliverable, note
    var id: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var needsProject: Bool { self == .milestone || self == .deliverable || self == .note }
    var hasDate: Bool { self != .note }
    var hasTime: Bool { self == .event || self == .task }
}

@MainActor final class ShareModel: ObservableObject {
    @Published var kind: Kind = .task
    @Published var title = ""
    @Published var notes = ""
    @Published var location = ""
    @Published var hasDate = false
    @Published var date = Date()
    @Published var hasTime = false
    @Published var time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @Published var projectId = ""
    @Published var assignee = ""
    @Published var projects: [SProject] = []
    @Published var people: [SPerson] = []
    @Published var error = ""
    @Published var busy = false
    @Published var done = ""
    @Published var linked = true
    private var source: String?
    let close: () -> Void
    init(close: @escaping () -> Void) { self.close = close }

    // what was shared
    func read(_ items: [NSExtensionItem]) {
        for item in items {
            if let t = item.attributedContentText?.string, !t.isEmpty { Task { @MainActor in self.adopt(t) } }
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
                    p.loadItem(forTypeIdentifier: UTType.propertyList.identifier) { obj, _ in
                        guard let d = obj as? NSDictionary, let r = d[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary else { return }
                        let sel = r["selection"] as? String ?? "", url = r["url"] as? String, title = r["title"] as? String
                        Task { @MainActor in self.source = url; self.adopt(sel.isEmpty ? (title ?? "") : sel) }
                    }
                } else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    p.loadItem(forTypeIdentifier: UTType.plainText.identifier) { obj, _ in
                        if let s = obj as? String { Task { @MainActor in self.adopt(s) } }
                    }
                } else if p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    p.loadItem(forTypeIdentifier: UTType.url.identifier) { obj, _ in
                        if let u = obj as? URL { Task { @MainActor in if self.source == nil { self.source = u.absoluteString }; if self.title.isEmpty { self.title = u.host ?? u.absoluteString } } }
                    }
                }
            }
        }
    }

    /// Title from the first line; the full text goes in the notes; dates, times and addresses are picked out like Mail does.
    private func adopt(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, notes.isEmpty else { return }
        let first = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
        title = first.count > 90 ? String(first.prefix(87)) + "…" : first
        notes = s
        let range = NSRange(s.startIndex..., in: s)
        if let dd = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let m = dd.firstMatch(in: s, range: range), let d = m.date {
            hasDate = true; date = d
            let phrase = (Range(m.range, in: s).map { String(s[$0]) } ?? "").lowercased()
            if phrase.range(of: #"\d:\d\d|\d\s*(am|pm|a\.m\.|p\.m\.)|noon|midnight|o'clock"#, options: .regularExpression) != nil {
                hasTime = true; time = d; kind = .event
            }
        }
        if let ad = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue),
           let m = ad.firstMatch(in: s, range: range), let r = Range(m.range, in: s) {
            location = String(s[r]).replacingOccurrences(of: "\n", with: ", ")
            if hasDate { kind = .event }
        }
    }

    func loadOptions() async {
        guard WidgetLink.token != nil else { linked = false; return }
        do {
            let d = try await post(["action": "share-options"])
            struct O: Decodable { let projects: [SProject]; let people: [SPerson] }
            let o = try JSONDecoder().decode(O.self, from: d)
            projects = o.projects; people = o.people
            if assignee.isEmpty { assignee = o.people.first { $0.me }?.id ?? "" }
        } catch { self.error = error.localizedDescription }
    }

    var canSave: Bool {
        !busy && (kind == .note ? !(title + notes).trimmingCharacters(in: .whitespaces).isEmpty : !title.trimmingCharacters(in: .whitespaces).isEmpty)
            && (!kind.needsProject || !projectId.isEmpty) && (kind != .event && kind != .milestone && kind != .deliverable || hasDate)
    }

    func save() async {
        busy = true; error = ""; defer { busy = false }
        let df = DateFormatter(); df.calendar = Calendar(identifier: .gregorian); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.locale = Locale(identifier: "en_US_POSIX"); tf.dateFormat = "HH:mm"
        var item: [String: Any] = ["kind": kind.rawValue, "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
                                   "notes": [notes == title ? "" : notes, source.map { "Source: \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                                   "time_zone": TimeZone.current.identifier]
        if !projectId.isEmpty { item["project_id"] = projectId }
        if kind.hasDate && hasDate { item["date"] = df.string(from: date) }
        if kind.hasTime && hasDate && hasTime { item["time"] = tf.string(from: time) }
        if kind == .event && !location.isEmpty { item["location"] = location }
        if kind == .task && !assignee.isEmpty { item["assignee"] = assignee }
        do {
            let d = try await post(["action": "share", "item": item])
            let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            if let e = o?["error"] as? String { error = e; return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            done = (o?["message"] as? String) ?? "Added."
            try? await Task.sleep(nanoseconds: 900_000_000)
            close()
        } catch { self.error = error.localizedDescription }
    }

    private func post(_ body: [String: Any]) async throws -> Data {
        guard let token = WidgetLink.token else { linked = false; throw NSError(domain: "Abaya", code: 1, userInfo: [NSLocalizedDescriptionKey: "Open the Abaya app once to link this phone."]) }
        var r = URLRequest(url: WidgetLink.endpoint, timeoutInterval: 25)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(token, forHTTPHeaderField: "x-widget-token")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { linked = false; throw NSError(domain: "Abaya", code: 401, userInfo: [NSLocalizedDescriptionKey: "Open the Abaya app once to link this phone."]) }
        if code >= 300, let e = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["error"] as? String {
            throw NSError(domain: "Abaya", code: code, userInfo: [NSLocalizedDescriptionKey: e])
        }
        return d
    }
}

// MARK: - Form

private let navyC = Color(red: 2 / 255, green: 37 / 255, blue: 61 / 255)
private let creamC = Color(red: 237 / 255, green: 230 / 255, blue: 214 / 255)
private func hex(_ s: String) -> Color {
    var v: UInt64 = 0; Scanner(string: s.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
    return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
}

struct ShareForm: View {
    @ObservedObject var m: ShareModel
    var body: some View {
        NavigationStack {
            Group {
                if !m.done.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                        Text(m.done).font(.headline).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !m.linked {
                    VStack(spacing: 12) {
                        Image(systemName: "link").font(.system(size: 40)).foregroundStyle(creamC)
                        Text("Open the Abaya app once").font(.headline)
                        Text("Signing in to the Abaya app links this phone, then Share → Abaya works from any app.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { form }
            }
            .background(navyC)
            .scrollContentBackground(.hidden)
            .navigationTitle("Add to Abaya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(navyC, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { m.close() }.tint(creamC) }
                if m.linked && m.done.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { Task { await m.save() } } label: { m.busy ? AnyView(ProgressView()) : AnyView(Text("Add").bold()) }
                            .tint(creamC).disabled(!m.canSave)
                    }
                }
            }
        }
        .tint(creamC)
    }

    private var form: some View {
        Form {
            Section {
                Picker("Type", selection: $m.kind) { ForEach(Kind.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            Section {
                TextField(m.kind == .note ? "Note heading (optional)" : "Title", text: $m.title, axis: .vertical).font(.system(size: 19, weight: .semibold))
                if m.kind == .event { TextField("Location", text: $m.location) }
            }
            if m.kind.hasDate {
                Section {
                    Toggle("Date", isOn: $m.hasDate.animation())
                    if m.hasDate {
                        DatePicker("Date", selection: $m.date, displayedComponents: .date).datePickerStyle(.compact)
                        if m.kind.hasTime {
                            Toggle("Time", isOn: $m.hasTime.animation())
                            if m.hasTime { DatePicker("Starts", selection: $m.time, displayedComponents: .hourAndMinute) }
                        }
                    }
                } footer: { if m.kind == .event && m.hasDate && !m.hasTime { Text("All-day event in your Google Calendar.") } }
            }
            Section {
                NavigationLink {
                    ProjectPicker(m: m)
                } label: {
                    HStack {
                        Text("Project")
                        Spacer()
                        if let p = m.projects.first(where: { $0.id == m.projectId }) {
                            Text(p.number).font(.system(size: 13, weight: .heavy)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(hex(p.color), in: RoundedRectangle(cornerRadius: 5))
                            Text(p.name).foregroundStyle(.secondary).lineLimit(1)
                        } else { Text(m.kind.needsProject ? "Required" : "None").foregroundStyle(m.kind.needsProject ? .orange : .secondary) }
                    }
                }
                if m.kind == .task && !m.people.isEmpty {
                    Picker("Assign to", selection: $m.assignee) { ForEach(m.people) { Text($0.me ? "\($0.name) (me)" : $0.name).tag($0.id) } }
                }
            }
            Section {
                TextField("Notes", text: $m.notes, axis: .vertical).lineLimit(3...10).font(.subheadline)
            } header: { Text(m.kind == .note ? "Note" : "Notes") } footer: { if m.kind == .note { Text("Internal note on the project. The client never sees it.") } }
            if !m.error.isEmpty { Section { Text(m.error).foregroundStyle(.red) } }
        }
    }
}

struct ProjectPicker: View {
    @ObservedObject var m: ShareModel
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    var body: some View {
        List {
            if !m.kind.needsProject { Button("None") { m.projectId = ""; dismiss() } }
            ForEach(m.projects.filter { q.isEmpty || $0.number.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }) { p in
                Button { m.projectId = p.id; dismiss() } label: {
                    HStack(spacing: 10) {
                        Text(p.number).font(.system(size: 13, weight: .heavy)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(hex(p.color), in: RoundedRectangle(cornerRadius: 5))
                        Text(p.name).foregroundStyle(.primary).lineLimit(1)
                        Spacer()
                        if p.id == m.projectId { Image(systemName: "checkmark").foregroundStyle(creamC) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(navyC)
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects")
        .navigationTitle("Project")
    }
}
