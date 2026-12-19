import SwiftUI
import AVFoundation
import PDFKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Previews for what is sent in chat, made on the sender's phone and sealed inside the message like its words: a video's
/// first frame and length, a document's first page (and a PDF's page count), a recording's length, a link's title, site
/// and picture. Nobody else's phone fetches anything to show them, so a link's site never learns who saw it.
enum ChatPreview {
    /// A small JPEG (at most 360 pt on its longer side), kept small because it travels inside the message.
    static func jpeg(_ img: UIImage, max side: CGFloat = 360) -> Data? {
        let k = min(1, side / max(img.size.width, img.size.height, 1))
        let size = CGSize(width: max(1, (img.size.width * k).rounded()), height: max(1, (img.size.height * k).rounded()))
        let f = UIGraphicsImageRendererFormat.default(); f.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        return out.jpegData(compressionQuality: 0.6)
    }

    /// What a file's preview adds to its message: "th" (the picture, base64), "w"/"h" (its shape), "d" (seconds), "pg" (pages).
    static func make(_ data: Data, name: String, mime: String) async -> [String: Any] {
        var out: [String: Any] = [:]
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lotm-preview-\(UUID().uuidString)-\(name.replacingOccurrences(of: "/", with: "-"))")
        guard (try? data.write(to: tmp)) != nil else { return out }
        defer { try? FileManager.default.removeItem(at: tmp) }
        var picture: UIImage?
        if mime.hasPrefix("video/") || mime.hasPrefix("audio/") {
            let asset = AVURLAsset(url: tmp)
            if let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0 { out["d"] = d.seconds }
            if mime.hasPrefix("video/") {
                let g = AVAssetImageGenerator(asset: asset); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 720, height: 720)
                if let r = try? await g.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)) { picture = UIImage(cgImage: r.image) }
            }
        } else if mime == "application/pdf" || name.lowercased().hasSuffix(".pdf"), let doc = PDFDocument(data: data), let page = doc.page(at: 0) {
            out["pg"] = doc.pageCount
            picture = page.thumbnail(of: CGSize(width: 600, height: 600), for: .mediaBox)
        } else {
            let req = QLThumbnailGenerator.Request(fileAt: tmp, size: CGSize(width: 360, height: 360), scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req).uiImage
        }
        if let picture, let j = jpeg(picture) {
            out["th"] = j.base64EncodedString(); out["w"] = Double(picture.size.width); out["h"] = Double(picture.size.height)
        }
        return out
    }

    /// The first web address in a message, read through the club's link reader: "u", "t" (title), "s" (site), "th" (picture).
    @MainActor static func link(in text: String) async -> [String: Any]? {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let hit = det.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let url = hit.url,
              url.scheme == "http" || url.scheme == "https" else { return nil }
        var out: [String: Any] = ["u": url.absoluteString, "s": url.host?.replacingOccurrences(of: "www.", with: "") ?? ""]
        if let m = await LinkMeta.get(url) {
            if let t = m.title, !t.isEmpty { out["t"] = String(t.prefix(200)) }
            if let p = m.publication, !p.isEmpty { out["s"] = String(p.prefix(80)) }
            if let iu = m.image, let (d, _) = try? await URLSession.shared.data(from: iu), let img = UIImage(data: d), let j = jpeg(img, max: 480) {
                out["th"] = j.base64EncodedString()
            }
        }
        return out
    }

    static func time(_ s: Double) -> String { let t = Int(s.rounded()); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }
}

/// A link in a message, as a card: its picture, title and site. Tap opens it.
struct ChatLinkCard: View {
    let link: CLink
    var body: some View {
        Button { openInApp(link.url) } label: {
            VStack(alignment: .leading, spacing: 0) {
                if let d = link.thumb, let img = UIImage(data: d) {
                    Image(uiImage: img).resizable().scaledToFill().frame(width: 250, height: 140).clipped()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title ?? link.url.absoluteString).font(.sans(15, .semibold)).foregroundStyle(T.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text(link.site ?? link.url.host ?? "").font(.sans(12)).foregroundStyle(T.muted).lineLimit(1)
                }
                .padding(.horizontal, 12).padding(.vertical, 9).frame(width: 250, alignment: .leading)
            }
            .background(T.card).clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
        }
        .buttonStyle(Press(scale: 0.98)).accessibilityLabel("Link: \(link.title ?? link.url.host ?? "")").accessibilityIdentifier("chat-link")
    }
}

/// A video: its first frame with a play button and its length. Tap plays it.
struct ChatVideoCard: View {
    let a: CAtt
    let busy: Bool
    let open: () -> Void
    var body: some View {
        let img = a.thumb.flatMap(UIImage.init(data:))
        let k = img.map { min(250 / max($0.size.width, 1), 320 / max($0.size.height, 1)) } ?? 1
        let size = img.map { CGSize(width: max(120, $0.size.width * k), height: max(90, $0.size.height * k)) } ?? CGSize(width: 250, height: 160)
        Button(action: open) {
            ZStack {
                if let img { Image(uiImage: img).resizable().scaledToFill() } else { T.card }
                Circle().fill(.black.opacity(0.45)).frame(width: 52, height: 52)
                    .overlay(Image(systemName: "play.fill").font(.system(size: 21, weight: .semibold)).foregroundStyle(.white).offset(x: 2))
                    .opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .frame(width: size.width, height: size.height).clipped()
            .overlay(alignment: .bottomTrailing) {
                if let d = a.dur { Text(ChatPreview.time(d)).font(.sans(12, .semibold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(.black.opacity(0.5))).padding(8) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(Press(scale: 0.98)).accessibilityLabel("Video" + (a.dur.map { ", " + ChatPreview.time($0) } ?? "")).accessibilityIdentifier("chat-video")
    }
}

/// A document: its first page above its name, kind and size (a PDF also its pages). Tap opens it.
struct ChatDocCard: View {
    let a: CAtt
    let busy: Bool
    let open: () -> Void
    private var kind: String { (a.name as NSString).pathExtension.uppercased().prefix(5).description }
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                if let d = a.thumb, let img = UIImage(data: d) {
                    Image(uiImage: img).resizable().scaledToFill().frame(width: 250, height: 150, alignment: .top).clipped()
                        .background(Color.white)
                }
                HStack(spacing: 10) {
                    Text(kind.isEmpty ? "FILE" : kind).font(.sans(10, .bold)).foregroundStyle(T.paper).frame(width: 36, height: 44)
                        .background(RoundedRectangle(cornerRadius: 6).fill(T.ink))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).font(.sans(14, .semibold)).foregroundStyle(T.ink).lineLimit(1).truncationMode(.middle)
                        Text(([a.pages.map { "\($0) page\($0 == 1 ? "" : "s")" }, ByteCountFormatter.string(fromByteCount: Int64(a.size), countStyle: .file)].compactMap { $0 }).joined(separator: " · "))
                            .font(.sans(12)).foregroundStyle(T.muted)
                    }
                    Spacer(minLength: 0)
                    if busy { ProgressView().tint(T.muted) }
                }
                .padding(10)
            }
            .frame(width: 250)
            .background(T.card).clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(T.rule))
        }
        .buttonStyle(Press(scale: 0.98)).accessibilityLabel("File: \(a.name)").accessibilityIdentifier("chat-file")
    }
}

/// A recording or song, played right in the chat: play/pause, how far along, how long.
@MainActor final class ChatAudio: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playing = false
    @Published var loading = false
    @Published var at: Double = 0
    private var player: AVAudioPlayer?
    private var tick: Timer?
    func toggle(_ load: @escaping () async -> URL?) {
        if let p = player { if p.isPlaying { p.pause(); stopTick(); playing = false } else { play(p) }; return }
        loading = true
        Task {
            defer { loading = false }
            guard let u = await load(), let p = try? AVAudioPlayer(contentsOf: u) else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            p.delegate = self; player = p; play(p)
        }
    }
    private func play(_ p: AVAudioPlayer) {
        p.play(); playing = true
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.at = self?.player?.currentTime ?? 0 } }
    }
    private func stopTick() { tick?.invalidate(); tick = nil }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stopTick(); self.playing = false; self.at = 0 }
    }
    func stop() { player?.stop(); stopTick(); playing = false }
}

struct ChatAudioCard: View {
    let a: CAtt
    let mine: Bool
    let load: () async -> URL?
    @StateObject private var audio = ChatAudio()
    var body: some View {
        let total = max(a.dur ?? 0, 0.1)
        HStack(spacing: 10) {
            Button { audio.toggle(load) } label: {
                ZStack {
                    Circle().fill(mine ? T.paper : T.ink).frame(width: 38, height: 38)
                    if audio.loading { ProgressView().tint(mine ? T.ink : T.paper) }
                    else { Image(systemName: audio.playing ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(mine ? T.ink : T.paper).offset(x: audio.playing ? 0 : 1) }
                }
            }
            .buttonStyle(Press(scale: 0.92)).accessibilityLabel(audio.playing ? "Pause" : "Play").accessibilityIdentifier("chat-audio-play")
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill((mine ? T.paper : T.ink).opacity(0.25))
                        Capsule().fill(mine ? T.paper : T.ink).frame(width: g.size.width * CGFloat(min(1, audio.at / total)))
                    }
                }
                .frame(height: 4)
                Text(ChatPreview.time(audio.playing || audio.at > 0 ? audio.at : (a.dur ?? 0))).font(.sans(12, .medium)).monospacedDigit()
                    .foregroundStyle((mine ? T.paper : T.ink).opacity(0.75))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8).frame(width: 220)
        .background(RoundedRectangle(cornerRadius: 18).fill(mine ? T.ink : T.card))
        .onDisappear { audio.stop() }
    }
}
