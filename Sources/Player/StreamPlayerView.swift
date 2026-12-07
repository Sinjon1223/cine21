import SwiftUI
import AVKit
import AVFoundation

public struct StreamPlayerView: View {
    let title: String
    let links: [ExtractorLink]

    @State private var selectedLinkIndex = 0
    @State private var player = AVPlayer()
    @State private var playbackRate: Float = 1.0
    @Environment(\.dismiss) private var dismiss

    private static let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            if links.isEmpty {
                ContentUnavailableView("No Streams", systemImage: "play.slash", description: Text("No playable links were found."))
            } else {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            }

            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                }
                Text(title)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Spacer()

                if links.count > 1, links.indices.contains(selectedLinkIndex) {
                    Menu(links[selectedLinkIndex].qualityLabel) {
                        ForEach(Array(links.enumerated()), id: \.offset) { idx, link in
                            Button("\(link.source) • \(link.qualityLabel)") {
                                selectedLinkIndex = idx
                                loadSelectedLink(resumeAt: player.currentTime())
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !links.isEmpty {
                    Button("+85s") { skipForward(seconds: 85) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                    Menu(Self.rateLabel(playbackRate)) {
                        ForEach(Self.rates, id: \.self) { rate in
                            Button(Self.rateLabel(rate)) { setRate(rate) }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding()
            .background(.ultraThinMaterial)
        }
        .onAppear { loadSelectedLink() }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    /// "%g" prints 0.75 → "0.75x", 1.25 → "1.25x", 1 → "1x" (the old "%.2g" printed 1.25 as "1.2x").
    private static func rateLabel(_ rate: Float) -> String {
        String(format: "%gx", rate)
    }

    private func setRate(_ rate: Float) {
        playbackRate = rate
        // defaultRate is what play() uses, so the choice survives pause/resume and link switches.
        player.defaultRate = rate
        if player.timeControlStatus != .paused {
            player.rate = rate
        }
    }

    private func skipForward(seconds: Double) {
        var target = CMTimeAdd(player.currentTime(), CMTime(seconds: seconds, preferredTimescale: 600))
        if let duration = player.currentItem?.duration, duration.isNumeric, CMTimeCompare(target, duration) > 0 {
            target = duration
        }
        player.seek(to: target)
    }

    private func loadSelectedLink(resumeAt time: CMTime? = nil) {
        guard links.indices.contains(selectedLinkIndex) else { return }
        let link = links[selectedLinkIndex]
        var headers = link.headers
        if let referer = link.referer, !referer.isEmpty, headers["Referer"] == nil {
            headers["Referer"] = referer
        }
        let asset = AVURLAsset(url: link.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        if let time, time.isNumeric, time.seconds > 0 {
            player.seek(to: time)
        }
        player.defaultRate = playbackRate
        player.play()
    }
}
