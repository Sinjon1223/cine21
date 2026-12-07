import AVFoundation
import AVKit
import Combine
import MediaPlayer
import SwiftUI

/// Owns the AVPlayer and everything the custom player UI shows: time, buffering, sources,
/// audio tracks, embedded and external subtitles, playback speed and Picture in Picture.
@MainActor
final class PlayerEngine: ObservableObject {
    struct TrackOption: Identifiable, Hashable {
        let id: Int
        let title: String
    }

    struct ExternalTrack: Identifiable, Hashable {
        let id: String
        let title: String
        let url: URL?
        let headers: [String: String]
    }

    enum SubtitleSelection: Hashable {
        case off
        case embedded(Int)
        case external(String)
    }

    let player = AVPlayer()

    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = true
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var rate: Float = 1
    @Published private(set) var links: [ExtractorLink] = []
    @Published private(set) var selectedLinkIndex = 0
    @Published private(set) var audioOptions: [TrackOption] = []
    @Published private(set) var selectedAudio: Int?
    @Published private(set) var embeddedSubtitleOptions: [TrackOption] = []
    @Published private(set) var externalSubtitles: [ExternalTrack] = []
    @Published private(set) var subtitleSelection: SubtitleSelection = .off
    @Published private(set) var currentCueText: String?
    @Published private(set) var isLoadingSubtitle = false
    @Published var subtitleDelay: Double = 0 { didSet { updateCue() } }
    @Published var subtitleScale: Double = 1
    @Published var videoGravity: AVLayerVideoGravity = .resizeAspect
    @Published private(set) var errorMessage: String?
    @Published private(set) var isPiPPossible = false
    @Published private(set) var isPiPActive = false

    var isLive: Bool { duration <= 0 }

    private var title = ""
    private var audioGroup: AVMediaSelectionGroup?
    private var audioRaw: [AVMediaSelectionOption] = []
    private var legibleGroup: AVMediaSelectionGroup?
    private var legibleRaw: [AVMediaSelectionOption] = []
    private var externalCues: [String: [SubtitleCue]] = [:]
    private var activeCues: [SubtitleCue] = []
    private var didLoadTracks = false
    private var failedLinkIndices: Set<Int> = []
    private var pendingSeek: Double?
    private var timeObserver: Any?
    private var playerCancellables = Set<AnyCancellable>()
    private var itemCancellables = Set<AnyCancellable>()
    private var pipCancellables = Set<AnyCancellable>()
    private var pipController: AVPictureInPictureController?
    private var subtitleTask: Task<Void, Never>?
    private var isTornDown = false

    init() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    self?.isPlaying = status == .playing
                    self?.isBuffering = status == .waitingToPlayAtSpecifiedRate
                }
            }
            .store(in: &playerCancellables)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
    }

    // MARK: Lifecycle

    func start(_ stream: PlayableStream) {
        title = stream.title
        links = stream.links
        externalSubtitles = stream.subtitles.map {
            ExternalTrack(id: $0.id, title: $0.language, url: $0.url, headers: $0.headers)
        }
        selectedLinkIndex = 0
        load(linkAt: 0, at: stream.startAt > 0 ? stream.startAt : nil)
        configureRemoteCommands()
    }

    /// Stops playback and releases observers. Returns the last position and duration (for resume).
    func teardown() -> (position: Double, duration: Double) {
        guard !isTornDown else { return (currentTime, duration) }
        isTornDown = true
        let result = (currentTime, duration)
        subtitleTask?.cancel()
        if pipController?.isPictureInPictureActive == true { pipController?.stopPictureInPicture() }
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        playerCancellables.removeAll()
        itemCancellables.removeAll()
        pipCancellables.removeAll()
        pipController = nil
        player.replaceCurrentItem(with: nil)
        clearRemoteCommands()
        return result
    }

    // MARK: Sources

    func selectLink(_ index: Int) {
        guard links.indices.contains(index), index != selectedLinkIndex else { return }
        failedLinkIndices.remove(index)
        load(linkAt: index, at: currentTime > 1 ? currentTime : nil)
    }

    func retry() {
        failedLinkIndices.removeAll()
        load(linkAt: selectedLinkIndex, at: currentTime > 1 ? currentTime : nil)
    }

    private func load(linkAt index: Int, at time: Double?) {
        guard links.indices.contains(index) else {
            errorMessage = "No playable source."
            return
        }
        selectedLinkIndex = index
        errorMessage = nil
        isBuffering = true
        didLoadTracks = false
        audioOptions = []
        embeddedSubtitleOptions = []
        audioGroup = nil
        legibleGroup = nil
        if case .embedded = subtitleSelection { subtitleSelection = .off }
        pendingSeek = time
        itemCancellables.removeAll()

        let link = links[index]
        let asset = AVURLAsset(url: link.url, options: ["AVURLAssetHTTPHeaderFieldsKey": link.requestHeaders])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                MainActor.assumeIsolated {
                    guard let self, let item, item === self.player.currentItem else { return }
                    self.itemStatusChanged(status, item: item)
                }
            }
            .store(in: &itemCancellables)

        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] note in
                MainActor.assumeIsolated {
                    // Ignore late notifications from an item that was already replaced.
                    guard let self, let item, item === self.player.currentItem else { return }
                    let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    self.handleFailure(error)
                }
            }
            .store(in: &itemCancellables)

        player.replaceCurrentItem(with: item)
        player.defaultRate = rate
        player.play()
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, item: AVPlayerItem) {
        switch status {
        case .readyToPlay:
            if let seconds = pendingSeek, seconds > 0 {
                pendingSeek = nil
                player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            }
            if !didLoadTracks {
                didLoadTracks = true
                loadMediaOptions(for: item)
            }
            updateNowPlaying()
        case .failed:
            handleFailure(item.error)
        default:
            break
        }
    }

    /// Falls back to the next source automatically; shows an error once every source has failed.
    private func handleFailure(_ error: Error?) {
        failedLinkIndices.insert(selectedLinkIndex)
        if let next = links.indices.first(where: { !failedLinkIndices.contains($0) }) {
            load(linkAt: next, at: currentTime > 1 ? currentTime : pendingSeek)
        } else {
            isBuffering = false
            errorMessage = error?.localizedDescription ?? "This stream could not be played."
        }
    }

    // MARK: Transport

    func togglePlay() {
        if isPlaying || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.5 { seek(to: 0) }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(seconds, 0), upper)
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateCue()
    }

    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.defaultRate = newRate
        if player.timeControlStatus != .paused { player.rate = newRate }
        updateNowPlaying()
    }

    private func tick(_ time: CMTime) {
        guard time.isNumeric else { return }
        currentTime = time.seconds
        if let item = player.currentItem, item.duration.isNumeric, item.duration.seconds.isFinite {
            duration = item.duration.seconds
        } else {
            duration = 0
        }
        updateCue()
    }

    // MARK: Audio & embedded subtitles

    private func loadMediaOptions(for item: AVPlayerItem) {
        let asset = item.asset
        if let group = asset.mediaSelectionGroup(forMediaCharacteristic: .audible) {
            audioGroup = group
            audioRaw = group.options
            audioOptions = Self.makeOptions(group.options)
            if let selected = item.currentMediaSelection.selectedMediaOption(in: group) {
                selectedAudio = group.options.firstIndex(of: selected)
            }
        }
        if let group = asset.mediaSelectionGroup(forMediaCharacteristic: .legible) {
            legibleGroup = group
            let options = AVMediaSelectionGroup.mediaSelectionOptions(
                from: group.options,
                withoutMediaCharacteristics: [.containsOnlyForcedSubtitles]
            )
            legibleRaw = options
            embeddedSubtitleOptions = Self.makeOptions(options)
            if case .external = subtitleSelection {
                item.select(nil, in: group)
            } else if let selected = item.currentMediaSelection.selectedMediaOption(in: group),
                      let index = options.firstIndex(of: selected) {
                subtitleSelection = .embedded(index)
            }
        }
    }

    private static func makeOptions(_ options: [AVMediaSelectionOption]) -> [TrackOption] {
        var seen: [String: Int] = [:]
        return options.enumerated().map { index, option in
            var name = option.displayName
            if name.isEmpty { name = option.extendedLanguageTag ?? "Track \(index + 1)" }
            if option.hasMediaCharacteristic(.describesVideoForAccessibility) { name += " (AD)" }
            if option.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility) { name += " (SDH)" }
            let count = (seen[name] ?? 0) + 1
            seen[name] = count
            return TrackOption(id: index, title: count > 1 ? "\(name) \(count)" : name)
        }
    }

    func selectAudio(_ index: Int) {
        guard let group = audioGroup, audioRaw.indices.contains(index) else { return }
        player.currentItem?.select(audioRaw[index], in: group)
        selectedAudio = index
    }

    func selectSubtitle(_ selection: SubtitleSelection) {
        subtitleTask?.cancel()
        switch selection {
        case .off:
            if let group = legibleGroup { player.currentItem?.select(nil, in: group) }
            activeCues = []
            subtitleSelection = .off
        case .embedded(let index):
            guard let group = legibleGroup, legibleRaw.indices.contains(index) else { return }
            player.currentItem?.select(legibleRaw[index], in: group)
            activeCues = []
            subtitleSelection = selection
        case .external(let id):
            if let group = legibleGroup { player.currentItem?.select(nil, in: group) }
            subtitleSelection = selection
            if let cues = externalCues[id] {
                activeCues = cues
            } else if let track = externalSubtitles.first(where: { $0.id == id }), let url = track.url {
                activeCues = []
                loadExternal(id: id, url: url, headers: track.headers)
            }
        }
        updateCue()
    }

    private func loadExternal(id: String, url: URL, headers: [String: String]) {
        isLoadingSubtitle = true
        subtitleTask = Task { [weak self] in
            var request = URLRequest(url: url, timeoutInterval: 30)
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            let result: Result<[SubtitleCue], Error>
            do {
                let (data, _) = try await URLSession.shared.data(for: request)
                let cues = SubtitleParser.parse(data)
                result = cues.isEmpty ? .failure(URLError(.cannotParseResponse)) : .success(cues)
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            self.isLoadingSubtitle = false
            switch result {
            case .success(let cues):
                self.externalCues[id] = cues
                if self.subtitleSelection == .external(id) {
                    self.activeCues = cues
                    self.updateCue()
                }
            case .failure:
                self.errorBanner("Could not load that subtitle file.")
                if self.subtitleSelection == .external(id) { self.subtitleSelection = .off }
            }
        }
    }

    /// Adds a subtitle file picked from the Files app and switches to it.
    func importSubtitle(from fileURL: URL) {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: fileURL) else {
            errorBanner("Could not read \(fileURL.lastPathComponent).")
            return
        }
        let cues = SubtitleParser.parse(data)
        guard !cues.isEmpty else {
            errorBanner("\(fileURL.lastPathComponent) has no subtitles in SRT or WebVTT format.")
            return
        }
        let id = "file:" + UUID().uuidString
        externalCues[id] = cues
        externalSubtitles.append(ExternalTrack(id: id, title: fileURL.deletingPathExtension().lastPathComponent, url: nil, headers: [:]))
        selectSubtitle(.external(id))
    }

    @Published private(set) var bannerMessage: String?
    private var bannerTask: Task<Void, Never>?

    func errorBanner(_ message: String) {
        bannerMessage = message
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.bannerMessage = nil
        }
    }

    private func updateCue() {
        guard case .external = subtitleSelection, !activeCues.isEmpty else {
            if currentCueText != nil { currentCueText = nil }
            return
        }
        // Positive delay shows subtitles later.
        let text = SubtitleParser.cue(at: currentTime - subtitleDelay, in: activeCues)?.text
        if text != currentCueText { currentCueText = text }
    }

    // MARK: Picture in Picture

    func attach(layer: AVPlayerLayer) {
        guard pipController == nil, AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pipController = controller
        controller.publisher(for: \.isPictureInPicturePossible)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] possible in MainActor.assumeIsolated { self?.isPiPPossible = possible } }
            .store(in: &pipCancellables)
        controller.publisher(for: \.isPictureInPictureActive)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in MainActor.assumeIsolated { self?.isPiPActive = active } }
            .store(in: &pipCancellables)
    }

    func togglePiP() {
        guard let controller = pipController else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    // MARK: Lock screen / Control Center

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlay() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(by: 10) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(by: -10) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            MainActor.assumeIsolated { self?.seek(to: position) }
            return .success
        }
    }

    private func clearRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                        center.skipForwardCommand, center.skipBackwardCommand, center.changePlaybackPositionCommand] {
            command.removeTarget(nil)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: Double(isPlaying ? rate : 0)
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPNowPlayingInfoPropertyIsLiveStream] = duration <= 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
