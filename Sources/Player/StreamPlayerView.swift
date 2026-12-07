import SwiftUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers

/// Hosts the AVPlayerLayer (needed for Picture in Picture and fill/fit switching).
struct PlayerLayerView: UIViewRepresentable {
    let engine: PlayerEngine

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.playerLayer.player = engine.player
        view.playerLayer.videoGravity = engine.videoGravity
        engine.attach(layer: view.playerLayer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.videoGravity != engine.videoGravity {
            view.playerLayer.videoGravity = engine.videoGravity
        }
    }
}

public struct StreamPlayerView: View {
    let stream: PlayableStream
    var onExit: (_ position: Double, _ duration: Double) -> Void = { _, _ in }

    @StateObject private var engine = PlayerEngine()
    @Environment(\.dismiss) private var dismiss
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var showSubtitleSettings = false
    @State private var showFileImporter = false
    @State private var seekFlash: (text: String, leading: Bool)?
    @State private var flashTask: Task<Void, Never>?

    private static let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    private static let subtitleTypes: [UTType] = [
        UTType(filenameExtension: "srt"),
        UTType(filenameExtension: "vtt"),
        .plainText
    ].compactMap { $0 }

    init(stream: PlayableStream, onExit: @escaping (_ position: Double, _ duration: Double) -> Void = { _, _ in }) {
        self.stream = stream
        self.onExit = onExit
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerLayerView(engine: engine)
                .ignoresSafeArea()

            gestureLayer

            subtitleOverlay

            if let flash = seekFlash {
                seekFlashView(flash)
            }

            if controlsVisible {
                controlsOverlay
                    .transition(.opacity)
            } else if engine.isBuffering {
                ProgressView().controlSize(.large).tint(.white)
            }

            if let error = engine.errorMessage {
                errorOverlay(error)
            }

            if let banner = engine.bannerMessage {
                VStack {
                    Text(banner)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 70)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .foregroundStyle(.white)
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .onAppear {
            engine.start(stream)
            Orientation.request(.landscape)
            scheduleHide()
        }
        .onDisappear {
            let progress = engine.teardown()
            onExit(progress.position, progress.duration)
            Orientation.request(.portrait)
        }
        .onChange(of: engine.isPlaying) { _, playing in
            if playing { scheduleHide() } else { showControls(autoHide: false) }
        }
        .sheet(isPresented: $showSubtitleSettings) {
            SubtitleSettingsSheet(engine: engine)
                .presentationDetents([.medium])
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: Self.subtitleTypes) { result in
            if case .success(let url) = result {
                engine.importSubtitle(from: url)
            }
        }
    }

    // MARK: Gestures

    private var gestureLayer: some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { doubleTapSeek(-10, leading: true) }
                .onTapGesture { toggleControls() }
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { doubleTapSeek(10, leading: false) }
                .onTapGesture { toggleControls() }
        }
        .ignoresSafeArea()
    }

    private func doubleTapSeek(_ seconds: Double, leading: Bool) {
        guard !engine.isLive else { return }
        engine.skip(by: seconds)
        flashTask?.cancel()
        seekFlash = (seconds > 0 ? "+\(Int(seconds))s" : "\(Int(seconds))s", leading)
        flashTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            seekFlash = nil
        }
    }

    private func seekFlashView(_ flash: (text: String, leading: Bool)) -> some View {
        HStack {
            if !flash.leading { Spacer() }
            Label(flash.text, systemImage: flash.leading ? "gobackward" : "goforward")
                .font(.headline)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.horizontal, 60)
            if flash.leading { Spacer() }
        }
        .allowsHitTesting(false)
    }

    private func toggleControls() {
        if controlsVisible {
            controlsVisible = false
            hideTask?.cancel()
        } else {
            showControls(autoHide: true)
        }
    }

    private func showControls(autoHide: Bool) {
        controlsVisible = true
        if autoHide { scheduleHide() } else { hideTask?.cancel() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, engine.isPlaying, !isScrubbing else { return }
            controlsVisible = false
        }
    }

    // MARK: Subtitles

    private var subtitleOverlay: some View {
        VStack {
            Spacer()
            if let text = engine.currentCueText {
                Text(text)
                    .font(.system(size: 20 * engine.subtitleScale, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 2, x: 0, y: 1)
                    .shadow(color: .black.opacity(0.8), radius: 6)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                    .padding(.horizontal, 40)
            }
        }
        .padding(.bottom, controlsVisible ? 120 : 28)
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .allowsHitTesting(false)
    }

    // MARK: Controls

    private var controlsOverlay: some View {
        ZStack {
            LinearGradient(
                colors: [.black.opacity(0.75), .clear, .clear, .black.opacity(0.8)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                centerControls
                Spacer()
                bottomBar
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            CircleButton(systemImage: "chevron.down") { dismiss() }

            VStack(alignment: .leading, spacing: 2) {
                Text(stream.title)
                    .font(.headline)
                    .lineLimit(1)
                if let subtitle = stream.subtitle, subtitle != stream.title {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }

            Spacer()

            if engine.isPiPPossible {
                CircleButton(systemImage: engine.isPiPActive ? "pip.exit" : "pip.enter") { engine.togglePiP() }
            }
            CircleButton(systemImage: engine.videoGravity == .resizeAspect ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                engine.videoGravity = engine.videoGravity == .resizeAspect ? .resizeAspectFill : .resizeAspect
                scheduleHide()
            }
            CircleButton(systemImage: "rotate.right") {
                Orientation.toggle()
                scheduleHide()
            }
        }
    }

    private var centerControls: some View {
        HStack(spacing: 56) {
            if !engine.isLive {
                Button { engine.skip(by: -10); scheduleHide() } label: {
                    Image(systemName: "gobackward.10").font(.system(size: 30, weight: .medium))
                }
            }

            Button { engine.togglePlay(); scheduleHide() } label: {
                ZStack {
                    Circle().fill(.ultraThinMaterial).frame(width: 76, height: 76)
                    if engine.isBuffering && !engine.isPlaying {
                        ProgressView().controlSize(.large).tint(.white)
                    } else {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 32, weight: .bold))
                            .offset(x: engine.isPlaying ? 0 : 3)
                    }
                }
            }

            if !engine.isLive {
                Button { engine.skip(by: 10); scheduleHide() } label: {
                    Image(systemName: "goforward.10").font(.system(size: 30, weight: .medium))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if engine.isLive {
                HStack {
                    Label("LIVE", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.red, in: Capsule())
                    Spacer()
                }
            } else {
                HStack(spacing: 12) {
                    Text(Self.format(isScrubbing ? scrubTime : engine.currentTime))
                        .font(.caption.monospacedDigit())
                    Slider(
                        value: Binding(
                            get: { isScrubbing ? scrubTime : engine.currentTime },
                            set: { scrubTime = $0 }
                        ),
                        in: 0...max(engine.duration, 1),
                        onEditingChanged: { editing in
                            if editing {
                                scrubTime = engine.currentTime
                                isScrubbing = true
                                hideTask?.cancel()
                            } else {
                                engine.seek(to: scrubTime)
                                isScrubbing = false
                                scheduleHide()
                            }
                        }
                    )
                    .tint(Color(red: 0.55, green: 0.45, blue: 1.0))
                    Text("-" + Self.format(max(engine.duration - (isScrubbing ? scrubTime : engine.currentTime), 0)))
                        .font(.caption.monospacedDigit())
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    speedMenu
                    audioMenu
                    subtitleMenu
                    if engine.links.count > 1 { sourceMenu }
                    if !engine.isLive {
                        PillButton(title: "Skip 85s", systemImage: "forward.end.fill") {
                            engine.skip(by: 85)
                            scheduleHide()
                        }
                    }
                }
            }
        }
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { engine.rate }, set: { engine.setRate($0) })) {
                ForEach(Self.rates, id: \.self) { rate in
                    Text(Self.rateLabel(rate)).tag(rate)
                }
            }
        } label: {
            PillLabel(title: Self.rateLabel(engine.rate), systemImage: "gauge.with.dots.needle.67percent")
        }
    }

    private var audioMenu: some View {
        Menu {
            if engine.audioOptions.isEmpty {
                Text("Default audio only")
            } else {
                Picker("Audio", selection: Binding(
                    get: { engine.selectedAudio ?? -1 },
                    set: { engine.selectAudio($0) }
                )) {
                    ForEach(engine.audioOptions) { option in
                        Text(option.title).tag(option.id)
                    }
                }
            }
        } label: {
            PillLabel(title: currentAudioTitle, systemImage: "speaker.wave.2.fill")
        }
    }

    private var currentAudioTitle: String {
        guard let index = engine.selectedAudio, engine.audioOptions.indices.contains(index) else { return "Audio" }
        return engine.audioOptions[index].title
    }

    private var subtitleMenu: some View {
        Menu {
            Picker("Subtitles", selection: Binding(
                get: { engine.subtitleSelection },
                set: { engine.selectSubtitle($0) }
            )) {
                Text("Off").tag(PlayerEngine.SubtitleSelection.off)
                ForEach(engine.embeddedSubtitleOptions) { option in
                    Text(option.title).tag(PlayerEngine.SubtitleSelection.embedded(option.id))
                }
                ForEach(engine.externalSubtitles) { track in
                    Text(track.title).tag(PlayerEngine.SubtitleSelection.external(track.id))
                }
            }
            Divider()
            Button {
                showFileImporter = true
            } label: {
                Label("Load from Files…", systemImage: "folder")
            }
            Button {
                showSubtitleSettings = true
            } label: {
                Label("Timing & Size…", systemImage: "slider.horizontal.3")
            }
        } label: {
            PillLabel(
                title: engine.isLoadingSubtitle ? "Loading…" : currentSubtitleTitle,
                systemImage: engine.subtitleSelection == .off ? "captions.bubble" : "captions.bubble.fill"
            )
        }
    }

    private var currentSubtitleTitle: String {
        switch engine.subtitleSelection {
        case .off:
            return "Subtitles"
        case .embedded(let index):
            return engine.embeddedSubtitleOptions.first { $0.id == index }?.title ?? "Subtitles"
        case .external(let id):
            return engine.externalSubtitles.first { $0.id == id }?.title ?? "Subtitles"
        }
    }

    private var sourceMenu: some View {
        Menu {
            Picker("Source", selection: Binding(
                get: { engine.selectedLinkIndex },
                set: { engine.selectLink($0) }
            )) {
                ForEach(Array(engine.links.enumerated()), id: \.offset) { index, link in
                    Text("\(link.name) • \(link.qualityLabel)").tag(index)
                }
            }
        } label: {
            PillLabel(title: engine.links.indices.contains(engine.selectedLinkIndex) ? engine.links[engine.selectedLinkIndex].qualityLabel : "Source",
                      systemImage: "server.rack")
        }
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
            Text("Playback Failed")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
            HStack(spacing: 12) {
                Button("Retry") { engine.retry() }
                    .buttonStyle(.borderedProminent)
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
    }

    // MARK: Formatting

    nonisolated static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "%g" prints 0.75 → "0.75x", 1.25 → "1.25x", 1 → "1x".
    nonisolated static func rateLabel(_ rate: Float) -> String {
        String(format: "%gx", rate)
    }
}

// MARK: - Subtitle settings

private struct SubtitleSettingsSheet: View {
    @ObservedObject var engine: PlayerEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Button { engine.subtitleDelay -= 0.25 } label: { Image(systemName: "minus.circle.fill").font(.title2) }
                            .buttonStyle(.borderless)
                        Spacer()
                        VStack {
                            Text(String(format: "%+.2f s", engine.subtitleDelay))
                                .font(.title3.monospacedDigit().weight(.semibold))
                            Text(engine.subtitleDelay > 0 ? "Subtitles later" : engine.subtitleDelay < 0 ? "Subtitles earlier" : "In sync")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { engine.subtitleDelay += 0.25 } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                            .buttonStyle(.borderless)
                    }
                    Button("Reset Timing") { engine.subtitleDelay = 0 }
                } header: {
                    Text("Timing")
                } footer: {
                    Text("Timing and size apply to subtitles from the provider or from Files. Subtitles built into the stream follow the system caption style (Settings ▸ Accessibility ▸ Subtitles & Captioning).")
                }

                Section("Size") {
                    Slider(value: $engine.subtitleScale, in: 0.7...1.8, step: 0.1) {
                        Text("Size")
                    } minimumValueLabel: {
                        Image(systemName: "textformat.size.smaller")
                    } maximumValueLabel: {
                        Image(systemName: "textformat.size.larger")
                    }
                }
            }
            .navigationTitle("Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Small components

private struct CircleButton: View {
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
    }
}

private struct PillLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .foregroundStyle(.white)
    }
}

private struct PillButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PillLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Orientation

@MainActor
enum Orientation {
    private static var windowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    static func request(_ mask: UIInterfaceOrientationMask) {
        // iPad handles orientation itself (and may be in Split View).
        guard UIDevice.current.userInterfaceIdiom == .phone, let scene = windowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    static func toggle() {
        guard let scene = windowScene else { return }
        request(scene.interfaceOrientation.isLandscape ? .portrait : .landscape)
    }
}
