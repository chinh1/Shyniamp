import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Hybrid audio playback engine:
/// - Local / downloaded files: AVAudioEngine + AVAudioPlayerNode + AVAudioUnitEQ(9 bands) + VizEngine tap
/// - Online HTTP streams: AVPlayer with auth headers, AirPlay, bitrate transcoding & start_ms seeking
@Observable
final class PlaybackManager {
    static let shared = PlaybackManager()

    // MARK: Published State
    var queue: [QueueItem] = []
    var currentIndex: Int = 0
    var isPlaying: Bool = false
    var isBuffering: Bool = false
    var errorMessage: String? = nil
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var shuffleEnabled: Bool = false
    var repeatMode: RepeatMode = .off
    var activeCodecLabel: String = ""
    var activeRateLabel: String = ""
    var activeWaveform: [Float]? = nil
    var isUsingLocalEngine: Bool = false
    var showNowPlaying: Bool = false
    var pendingJump: JumpDestination? = nil

    enum JumpDestination: Equatable, Identifiable {
        case album(Album)
        case artist(Artist, LibRef)

        var id: String {
            switch self {
            case .album(let a): return "a:\(a.uniqueKey)"
            case .artist(let ar, _): return "ar:\(ar.uniqueKey)"
            }
        }
    }
    var radioLoading: Bool = false
    var radioError: String? = nil

    var currentItem: QueueItem? {
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }
    var hasNext: Bool {
        if repeatMode == .all && !queue.isEmpty { return true }
        if shuffleEnabled && shuffledOrder.count == queue.count,
           let pos = shuffledOrder.firstIndex(of: currentIndex) {
            return pos + 1 < shuffledOrder.count
        }
        return currentIndex + 1 < queue.count
    }
    var hasPrevious: Bool {
        if repeatMode == .all && !queue.isEmpty { return true }
        if shuffleEnabled && shuffledOrder.count == queue.count,
           let pos = shuffledOrder.firstIndex(of: currentIndex) {
            return pos > 0
        }
        return currentIndex > 0
    }
    var previousItemForCarousel: QueueItem? {
        guard !queue.isEmpty else { return nil }
        if shuffleEnabled && shuffledOrder.count == queue.count,
           let pos = shuffledOrder.firstIndex(of: currentIndex) {
            if pos > 0 { return queue[shuffledOrder[pos - 1]] }
            if repeatMode == .all, let last = shuffledOrder.last { return queue[last] }
            return nil
        }
        if currentIndex > 0 { return queue[currentIndex - 1] }
        if repeatMode == .all { return queue[queue.count - 1] }
        return nil
    }
    var nextItemForCarousel: QueueItem? {
        guard !queue.isEmpty else { return nil }
        if shuffleEnabled && shuffledOrder.count == queue.count,
           let pos = shuffledOrder.firstIndex(of: currentIndex) {
            if pos + 1 < shuffledOrder.count { return queue[shuffledOrder[pos + 1]] }
            if repeatMode == .all, let first = shuffledOrder.first { return queue[first] }
            return nil
        }
        if currentIndex + 1 < queue.count { return queue[currentIndex + 1] }
        if repeatMode == .all { return queue[0] }
        return nil
    }
    var prevItems: [(offset: Int, item: QueueItem)] {
        guard currentIndex > 0, !queue.isEmpty else { return [] }
        return (0..<currentIndex).map { ($0, queue[$0]) }
    }
    var nextItems: [(offset: Int, item: QueueItem)] {
        guard currentIndex + 1 < queue.count else { return [] }
        return ((currentIndex + 1)..<queue.count).filter { !queue[$0].isRadio }.map { ($0, queue[$0]) }
    }
    var radioItems: [(offset: Int, item: QueueItem)] {
        guard currentIndex + 1 < queue.count else { return [] }
        return ((currentIndex + 1)..<queue.count).filter { queue[$0].isRadio }.map { ($0, queue[$0]) }
    }

    // MARK: Players
    private var avPlayer: AVPlayer?
    private var avPlayerObserver: Any?
    private var avEndObserver: NSObjectProtocol?
    private var avStatusObservation: NSKeyValueObservation?

    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: EqController.bandCount)
    private var localFile: AVAudioFile?
    private var localStartFrame: AVAudioFramePosition = 0
    private var localSeekOffsetMs: Int64 = 0
    private var localEngineConfigured = false
    private var localScheduleGeneration: Int = 0
    private var localSampleRate: Double = 44100

    // MARK: Tracking & Timers
    private var tickTimer: Timer?
    private var loadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchingCacheKey: String?
    private var transcodeSeekWork: DispatchWorkItem?
    private var resolvedStream: ResolvedStream?
    private var trackStartBitrate: Int = 0
    private var streamSeekOffsetMs: Int64 = 0
    private var lastProgressReportMs: Int64 = 0
    private var lastCheckpointMs: Int64 = 0
    private var terminalReportedKey: String?
    private var shuffledOrder: [Int] = []
    private var bufferStartedAt: TimeInterval?
    private var networkResumeAttempts = 0
    private var firstNetworkErrorAt: TimeInterval?
    private var radioExtendInFlight = false
    private var currentArtworkImage: UIImage?
    private var currentItemIdLoaded: String = ""

    private static let prevRestartThresholdMs: Int64 = 3000
    private static let progressThrottleMs: Int64 = 15000
    private static let bufferTimeoutSec: TimeInterval = 60
    private static let radioTriggerRemainingMs: Int64 = 20000
    private static let prefetchLookahead = 2

    private init() {
        configureAudioSession()
        configureLocalEngine()
        setupRemoteCommands()
        EqController.shared.onChange = { [weak self] in
            self?.applyEq()
        }
        PrefsStore.shared.onNetworkAvailable { [weak self] in
            self?.attemptNetworkResumeIfNeeded(force: true)
        }
        restoreState()
        startTicker()
    }

    // MARK: Audio Session & Engine Setup

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            CrashLog.record("AVAudioSession setup failed", detail: error.localizedDescription)
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            self?.handleInterruption(notif)
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            if let reasonVal = notif.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
               reason == .oldDeviceUnavailable {
                self?.pause()
            }
        }
    }

    private func configureLocalEngine() {
        guard !localEngineConfigured else { return }
        audioEngine.attach(playerNode)
        audioEngine.attach(eqNode)
        audioEngine.connect(playerNode, to: eqNode, format: nil)
        audioEngine.connect(eqNode, to: audioEngine.mainMixerNode, format: nil)
        // Install real-time FFT + waveform tap on mainMixerNode
        let mixerFormat = audioEngine.mainMixerNode.outputFormat(forBus: 0)
        if mixerFormat.sampleRate > 0 && mixerFormat.channelCount > 0 {
            audioEngine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
                guard let chData = buffer.floatChannelData else { return }
                let count = Int(buffer.frameLength)
                let chCount = Int(buffer.format.channelCount)
                guard count > 0 else { return }
                if chCount == 1 {
                    VizEngine.shared.pushSamples(mono: chData[0], count: count, sampleRate: Float(buffer.format.sampleRate))
                } else {
                    var mono = [Float](repeating: 0, count: count)
                    let inv = 1.0 / Float(chCount)
                    for i in 0..<count {
                        var sum: Float = 0
                        for ch in 0..<chCount { sum += chData[ch][i] }
                        mono[i] = sum * inv
                    }
                    mono.withUnsafeBufferPointer { ptr in
                        VizEngine.shared.pushSamples(mono: ptr.baseAddress!, count: count, sampleRate: Float(buffer.format.sampleRate))
                    }
                }
            }
        }
        applyEq()
        localEngineConfigured = true
    }

    private func applyEq() {
        EqController.shared.apply(to: eqNode, sampleRate: localSampleRate)
    }

    // MARK: Queue Operations

    func play(tracks: [Track], startIndex: Int = 0, context: String = "s", albumId: Int? = nil, playlistId: Int? = nil, presetKey: String? = nil) {
        guard !tracks.isEmpty else { return }
        let items = tracks.map { track -> QueueItem in
            let dl = DownloadManager.shared.downloadedRef(originKey: track.originKey, lib: track.lib, itemId: track.itemId)
            return QueueItem.from(
                track: track,
                context: context,
                albumId: albumId,
                playlistId: playlistId,
                presetKey: presetKey,
                downloadFile: dl?.audioURL.path,
                downloadLyrics: dl?.lyricsURL?.path,
                downloadCollection: dl?.collectionId,
                artworkFile: dl?.artworkURL?.path
            )
        }
        playQueueItems(items, startIndex: max(0, min(items.count - 1, startIndex)))
    }

    func playQueueItems(_ items: [QueueItem], startIndex: Int = 0, openNowPlaying: Bool = true) {
        guard !items.isEmpty else { return }
        reportStoppedForCurrent()
        queue = items
        currentIndex = max(0, min(items.count - 1, startIndex))
        rebuildShuffleOrder()
        if openNowPlaying {
            showNowPlaying = true
        }
        Haptics.light()
        loadCurrentAndPlay(autoPlay: true, seekMs: 0)
    }

    func appendToQueue(_ tracks: [Track], playNext: Bool = false) {
        guard !tracks.isEmpty else { return }
        let newItems = tracks.map { track -> QueueItem in
            let dl = DownloadManager.shared.downloadedRef(originKey: track.originKey, lib: track.lib, itemId: track.itemId)
            return QueueItem.from(
                track: track,
                downloadFile: dl?.audioURL.path,
                downloadLyrics: dl?.lyricsURL?.path,
                downloadCollection: dl?.collectionId,
                artworkFile: dl?.artworkURL?.path
            )
        }
        if queue.isEmpty {
            playQueueItems(newItems, startIndex: 0, openNowPlaying: false)
            return
        }
        if playNext {
            let insertAt = min(currentIndex + 1, queue.count)
            queue.insert(contentsOf: newItems, at: insertAt)
        } else {
            queue.append(contentsOf: newItems)
        }
        saveState()
        if !isBuffering { scheduleNextTrackPrefetch() }
        ToastCenter.shared.show(playNext ? "다음 곡으로 추가했습니다" : "\(newItems.count)곡을 대기열에 추가했습니다")
    }

    func jumpToQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        reportStoppedForCurrent()
        currentIndex = index
        loadCurrentAndPlay(autoPlay: true, seekMs: 0)
    }

    func removeQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if index == currentIndex {
            queue.remove(at: index)
            if queue.isEmpty {
                stop()
            } else {
                currentIndex = min(currentIndex, queue.count - 1)
                loadCurrentAndPlay(autoPlay: isPlaying, seekMs: 0)
            }
        } else {
            queue.remove(at: index)
            if index < currentIndex { currentIndex -= 1 }
            if !isBuffering { scheduleNextTrackPrefetch() }
        }
        saveState()
    }

    func moveNextQueueItem(from: Int, to: Int) {
        guard queue.indices.contains(from), queue.indices.contains(to), from > currentIndex, to > currentIndex else { return }
        let item = queue.remove(at: from)
        queue.insert(item, at: to)
        saveState()
        if !isBuffering { scheduleNextTrackPrefetch() }
    }

    // MARK: Transport Controls

    func togglePlayPause() {
        Haptics.light()
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        guard let item = currentItem else { return }
        if isUsingLocalEngine {
            if currentItemIdLoaded != item.uid || localFile == nil {
                loadCurrentAndPlay(autoPlay: true, seekMs: positionMs)
                return
            }
            if !audioEngine.isRunning {
                try? audioEngine.start()
            }
            playerNode.play()
            isPlaying = true
            isBuffering = false
            reportProgress(state: "playing", force: true)
            updateNowPlayingInfo()
            saveState()
        } else {
            if let player = avPlayer {
                player.play()
                isPlaying = true
                reportProgress(state: "playing", force: true)
                updateNowPlayingInfo()
                saveState()
            } else {
                loadCurrentAndPlay(autoPlay: true, seekMs: positionMs)
            }
        }
    }

    func pause() {
        if isUsingLocalEngine {
            playerNode.pause()
        } else {
            avPlayer?.pause()
        }
        isPlaying = false
        reportProgress(state: "paused", force: true)
        updateNowPlayingInfo()
        saveState()
    }

    func stop() {
        loadTask?.cancel()
        prefetchTask?.cancel()
        prefetchingCacheKey = nil
        reportStoppedForCurrent()
        stopAllPlayers()
        queue.removeAll()
        currentIndex = 0
        positionMs = 0
        durationMs = 0
        isPlaying = false
        isBuffering = false
        errorMessage = nil
        activeCodecLabel = ""
        activeRateLabel = ""
        activeWaveform = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func dismissMiniPlayer() {
        stop()
        PlaybackStateStore.clear()
        showNowPlaying = false
    }

    func next(manual: Bool = true) {
        guard !queue.isEmpty else { return }
        if !manual && repeatMode == .one {
            loadCurrentAndPlay(autoPlay: true, seekMs: 0)
            return
        }
        if manual && repeatMode == .one && streamSeekOffsetMs > 0 {
            loadCurrentAndPlay(autoPlay: true, seekMs: 0)
            return
        }
        reportStoppedForCurrent()
        if shuffleEnabled && shuffledOrder.count == queue.count {
            if let pos = shuffledOrder.firstIndex(of: currentIndex), pos + 1 < shuffledOrder.count {
                currentIndex = shuffledOrder[pos + 1]
                loadCurrentAndPlay(autoPlay: true, seekMs: 0)
                return
            }
        }
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            loadCurrentAndPlay(autoPlay: true, seekMs: 0)
        } else if repeatMode == .all {
            currentIndex = 0
            loadCurrentAndPlay(autoPlay: true, seekMs: 0)
        } else {
            isPlaying = false
            positionMs = durationMs
            updateNowPlayingInfo()
        }
    }

    func previous(force: Bool = false) {
        guard !queue.isEmpty else { return }
        if (!force && positionMs > Self.prevRestartThresholdMs) || !hasPrevious {
            seek(toMs: 0, immediate: true)
            return
        }
        reportStoppedForCurrent()
        if shuffleEnabled && shuffledOrder.count == queue.count {
            if let pos = shuffledOrder.firstIndex(of: currentIndex), pos > 0 {
                currentIndex = shuffledOrder[pos - 1]
                loadCurrentAndPlay(autoPlay: true, seekMs: 0)
                return
            }
        }
        if currentIndex > 0 {
            currentIndex -= 1
            loadCurrentAndPlay(autoPlay: true, seekMs: 0)
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
            loadCurrentAndPlay(autoPlay: true, seekMs: 0)
        }
    }

    func seek(toMs targetMs: Int64, immediate: Bool = false) {
        guard let item = currentItem else { return }
        let clamped = max(0, durationMs > 0 ? min(durationMs, targetMs) : targetMs)
        positionMs = clamped

        if isUsingLocalEngine, let file = localFile {
            scheduleLocalPlayback(file: file, fromMs: clamped, autoPlay: isPlaying)
            updateNowPlayingInfo()
            return
        }

        // Transcode seek uses server start_ms with 300ms debounce (matches PlaybackService.java)
        if !item.isDownloaded && trackStartBitrate > 0 {
            transcodeSeekWork?.cancel()
            let execute = { [weak self] in
                guard let self else { return }
                self.loadCurrentAndPlay(autoPlay: self.isPlaying, seekMs: clamped)
            }
            if immediate {
                execute()
            } else {
                let work = DispatchWorkItem(block: execute)
                transcodeSeekWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
            return
        }

        if let player = avPlayer {
            let cm = CMTime(seconds: Double(clamped) / 1000.0, preferredTimescale: 1000)
            player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                self?.reportProgress(state: self?.isPlaying == true ? "playing" : "paused", force: true)
                self?.updateNowPlayingInfo()
            }
        }
    }

    func toggleShuffle() {
        Haptics.selection()
        shuffleEnabled.toggle()
        rebuildShuffleOrder()
        saveState()
        if !isBuffering { scheduleNextTrackPrefetch() }
    }

    func cycleRepeat() {
        Haptics.selection()
        repeatMode = repeatMode.next
        saveState()
        if !isBuffering { scheduleNextTrackPrefetch() }
    }

    func retryCurrent() {
        errorMessage = nil
        loadCurrentAndPlay(autoPlay: true, seekMs: positionMs)
    }

    // MARK: Track Loading

    private func loadCurrentAndPlay(autoPlay: Bool, seekMs: Int64) {
        loadTask?.cancel()
        prefetchTask?.cancel()
        prefetchingCacheKey = nil
        stopAllPlayers()
        guard let item = currentItem else { return }

        currentItemIdLoaded = item.uid
        errorMessage = nil
        isBuffering = true
        bufferStartedAt = Date().timeIntervalSince1970
        terminalReportedKey = nil
        streamSeekOffsetMs = seekMs
        positionMs = seekMs
        durationMs = item.durationMs
        updateFormatLabels(for: item, formatParts: nil)
        activeWaveform = DeviceWaveformStore.shared.displayLevels(
            originKey: item.originKey, lib: item.lib, itemId: item.itemId,
            exponent: PrefsStore.shared.waveformExponent
        )

        // Record in history (non-downloaded only)
        if !item.isDownloaded && seekMs == 0 {
            radioError = nil
            HistoryStore.shared.record(queueItem: item)
        }

        // Load artwork for Lock Screen & palette
        Task {
            let img = await ArtworkCache.shared.image(urlString: item.artworkUrl, localPath: item.artworkFile)
            await MainActor.run {
                if self.currentItem?.uid == item.uid {
                    self.currentArtworkImage = img
                    self.updateNowPlayingInfo()
                }
            }
        }

        // Trigger radio prefetch if enabled
        if PrefsStore.shared.radioAutoExtend && repeatMode == .off && !item.isDownloaded {
            Task {
                await RadioPool.shared.prefetch(
                    seed: item,
                    queueArtistCodes: self.queueArtistCodes(),
                    basisQueue: PrefsStore.shared.radioBasisQueue
                )
            }
        }

        // Check offline-first file playback
        if let localPath = item.downloadFile, FileManager.default.fileExists(atPath: localPath) {
            let url = URL(fileURLWithPath: localPath)
            startLocalEngine(url: url, item: item, seekMs: seekMs, autoPlay: autoPlay)
            return
        }

        // Check if downloaded elsewhere
        if let dl = DownloadManager.shared.downloadedRef(originKey: item.originKey, lib: item.lib, itemId: item.itemId) {
            startLocalEngine(url: dl.audioURL, item: item, seekMs: seekMs, autoPlay: autoPlay)
            return
        }

        // Online streaming: use cache-backed URLSession -> AVAudioEngine (zero AVURLAsset Range/extension failures,
        // plus live 9-band EQ & 40-band FFT even on online tracks!). Falls back to local AVPlayer if codec needs it.
        isUsingLocalEngine = false
        trackStartBitrate = PrefsStore.shared.bitrateKbps
        loadTask = Task {
            do {
                let ref = LibRef.from(lib: item.lib, originKey: item.originKey)
                let cacheKey = Self.streamCacheKey(item: item, bitrate: self.trackStartBitrate)
                let cachedURL = Self.findCachedStream(key: cacheKey)

                if let cachedURL {
                    if Task.isCancelled { return }
                    await MainActor.run {
                        self.playDownloadedOrCached(url: cachedURL, item: item, seekMs: seekMs, autoPlay: autoPlay)
                    }
                    // Also resolve metadata/session asynchronously for scrobble reporting
                    if let resolved = try? await ShyniApi.shared.resolveStream(ref: ref, itemId: item.itemId, startMs: 0, bitrateOverride: self.trackStartBitrate) {
                        await MainActor.run {
                            if self.currentItem?.uid == item.uid {
                                self.resolvedStream = resolved
                                self.reportTrackStarted()
                            }
                        }
                    }
                    return
                }

                // Fetch format info in parallel for extension/MIME hint + quality badge
                async let formatTask = ShyniApi.shared.fetchMediaFormat(ref: ref, itemId: item.itemId)

                let requestedStartMs: Int64 = self.trackStartBitrate > 0 ? seekMs : 0
                let resolved = try await ShyniApi.shared.resolveStream(
                    ref: ref,
                    itemId: item.itemId,
                    startMs: requestedStartMs,
                    bitrateOverride: self.trackStartBitrate
                )
                let headers = try await ShyniApi.shared.streamHeaders(for: ref)
                if Task.isCancelled { return }

                let parts = await formatTask
                if let parts, !Task.isCancelled {
                    await MainActor.run {
                        if self.currentItem?.uid == item.uid {
                            if parts.durationMs > 0 && self.durationMs == 0 {
                                self.durationMs = parts.durationMs
                            }
                            self.updateFormatLabels(for: item, formatParts: parts)
                        }
                    }
                }

                await MainActor.run {
                    self.resolvedStream = resolved
                    self.streamSeekOffsetMs = requestedStartMs
                }

                guard let streamURL = URL(string: resolved.url) else {
                    throw ApiException("스트림 주소가 올바르지 않습니다.")
                }

                // Fast-start progressive streaming (zero full-file wait, zero duplicate download of active track).
                // Skips fast-start when EQ is enabled so live 9-band EQ always works seamlessly;
                // automatically falls back to cache-backed AVAudioEngine if AVURLAsset fails on any codec/URL.
                let useFastStream = PrefsStore.shared.progressiveStreamingEnabled && !EqController.shared.enabled
                if useFastStream && !Task.isCancelled {
                    let mimeHint = Self.mimeTypeHint(forCodec: parts?.codec ?? item.codec, isTranscode: self.trackStartBitrate > 0)
                    let fallbackSeekMs: Int64 = self.trackStartBitrate > 0 ? 0 : self.positionMs
                    await MainActor.run {
                        guard !Task.isCancelled && self.currentItem?.uid == item.uid else { return }
                        self.isUsingLocalEngine = false
                        self.startAVPlayer(
                            urlString: streamURL.absoluteString,
                            headers: headers,
                            seekMs: self.trackStartBitrate > 0 ? 0 : seekMs,
                            autoPlay: autoPlay,
                            item: item,
                            mimeTypeHint: mimeHint,
                            prefetchOnReady: true,
                            fallbackOnFailure: { [weak self] in
                                guard let self, self.currentItem?.uid == item.uid else { return }
                                self.stopAllPlayers()
                                self.isBuffering = true
                                self.bufferStartedAt = Date().timeIntervalSince1970
                                self.errorMessage = nil
                                self.loadTask = Task {
                                    await self.downloadAndPlayCached(
                                        item: item,
                                        resolved: resolved,
                                        headers: headers,
                                        parts: parts,
                                        cacheKey: cacheKey,
                                        seekMs: fallbackSeekMs,
                                        autoPlay: autoPlay
                                    )
                                }
                            }
                        )
                    }
                    return
                }

                await self.downloadAndPlayCached(
                    item: item,
                    resolved: resolved,
                    headers: headers,
                    parts: parts,
                    cacheKey: cacheKey,
                    seekMs: seekMs,
                    autoPlay: autoPlay
                )
            } catch {
                if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return }
                let ns = error as NSError
                CrashLog.record("Playback error", detail: "\(ns.domain) (\(ns.code)): \(ns.localizedDescription)")
                await MainActor.run {
                    self.isBuffering = false
                    self.isPlaying = false
                    self.bufferStartedAt = nil
                    self.errorMessage = AppErrors.friendly(error) + "\n(눌러서 다시 시도)"
                    if AppErrors.isNetworkError(error) && autoPlay {
                        self.scheduleNetworkResume()
                    }
                }
            }
        }
    }

    private func downloadAndPlayCached(
        item: QueueItem,
        resolved: ResolvedStream,
        headers: [String: String],
        parts: FormatParts?,
        cacheKey: String,
        seekMs: Int64,
        autoPlay: Bool
    ) async {
        do {
            guard let streamURL = URL(string: resolved.url) else {
                throw ApiException("스트림 주소가 올바르지 않습니다.")
            }
            var req = URLRequest(url: streamURL)
            req.timeoutInterval = 45
            headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }

            let (tmpURL, resp) = try await ShyniApi.shared.streamDownloadSession().download(for: req)
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: tmpURL)
                return
            }
            guard let http = resp as? HTTPURLResponse else {
                try? FileManager.default.removeItem(at: tmpURL)
                throw ApiException("스트림 응답이 올바르지 않습니다.")
            }
            guard (200..<300).contains(http.statusCode) else {
                let bodyPreview = (try? Data(contentsOf: tmpURL)).flatMap { String(data: $0.prefix(240), encoding: .utf8) } ?? ""
                try? FileManager.default.removeItem(at: tmpURL)
                CrashLog.record("Stream HTTP \(http.statusCode)", detail: "\(streamURL.path)\n\(bodyPreview)")
                throw ApiException("스트림 요청 실패 (HTTP \(http.statusCode))", statusCode: http.statusCode)
            }

            let ext = Self.streamExtension(
                response: http,
                fallbackCodec: self.trackStartBitrate > 0 ? "MP3" : (parts?.codec ?? item.codec)
            )
            let destURL = Self.streamCacheDir().appendingPathComponent("\(cacheKey).\(ext)")
            try? FileManager.default.removeItem(at: destURL)
            try FileManager.default.moveItem(at: tmpURL, to: destURL)

            let fileSize = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            if fileSize < 256 {
                try? FileManager.default.removeItem(at: destURL)
                CrashLog.record("Stream empty file", detail: "\(streamURL.path) size=\(fileSize) type=\(http.value(forHTTPHeaderField: "Content-Type") ?? "-")")
                throw ApiException("오디오 데이터가 비어 있습니다.")
            }

            Self.pruneStreamCache()
            if Task.isCancelled { return }

            await MainActor.run {
                if !Task.isCancelled && self.currentItem?.uid == item.uid {
                    self.playDownloadedOrCached(url: destURL, item: item, seekMs: seekMs, autoPlay: autoPlay)
                    self.reportTrackStarted()
                }
            }
        } catch {
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return }
            let ns = error as NSError
            CrashLog.record("Playback error", detail: "\(ns.domain) (\(ns.code)): \(ns.localizedDescription)")
            await MainActor.run {
                self.isBuffering = false
                self.isPlaying = false
                self.bufferStartedAt = nil
                self.errorMessage = AppErrors.friendly(error) + "\n(눌러서 다시 시도)"
                if AppErrors.isNetworkError(error) && autoPlay {
                    self.scheduleNetworkResume()
                }
            }
        }
    }

    private func playDownloadedOrCached(url: URL, item: QueueItem, seekMs: Int64, autoPlay: Bool) {
        // Primary: AVAudioEngine (supports FLAC/ALAC/MP3/AAC/WAV + live 9-band EQ + live 40-band FFT!)
        do {
            let file = try AVAudioFile(forReading: url)
            localFile = file
            localSampleRate = file.processingFormat.sampleRate
            isUsingLocalEngine = true
            let fileDurMs = Int64((Double(file.length) / max(1, file.processingFormat.sampleRate)) * 1000.0)
            if fileDurMs > 0 { durationMs = fileDurMs }

            let spec = AudioFileFormatProbe.probe(url: url)
            let fp = FormatParts(
                codec: spec.codec ?? item.codec,
                rateHz: spec.rateHz ?? item.sampleRateHz,
                bits: spec.bits ?? item.bitDepth,
                bitrateKbps: self.trackStartBitrate > 0 ? self.trackStartBitrate : (spec.bitrateKbps ?? item.bitrateKbps),
                durationMs: durationMs
            )
            updateFormatLabels(for: item, formatParts: fp)

            try? AVAudioSession.sharedInstance().setActive(true)
            applyEq()
            if !audioEngine.isRunning {
                try audioEngine.start()
            }
            scheduleLocalPlayback(file: file, fromMs: seekMs, autoPlay: autoPlay)
            isBuffering = false
            bufferStartedAt = nil
            isPlaying = autoPlay
            networkResumeAttempts = 0
            firstNetworkErrorAt = nil
            updateNowPlayingInfo()
            saveState()

            if PrefsStore.shared.deviceWaveformEnabled && activeWaveform == nil {
                DeviceWaveformStore.shared.analyzeLocalFile(url: url, originKey: item.originKey, lib: item.lib, itemId: item.itemId) { [weak self] _ in
                    guard let self, self.currentItem?.uid == item.uid else { return }
                    self.activeWaveform = DeviceWaveformStore.shared.displayLevels(
                        originKey: item.originKey, lib: item.lib, itemId: item.itemId,
                        exponent: PrefsStore.shared.waveformExponent
                    )
                }
            }
            scheduleNextTrackPrefetch()
        } catch {
            // Fallback: local file AVPlayer (for exotic codecs AVAudioFile can't open)
            isUsingLocalEngine = false
            startAVPlayer(urlString: url.absoluteString, headers: [:], seekMs: seekMs, autoPlay: autoPlay, item: item)
            scheduleNextTrackPrefetch()
        }
    }

    // MARK: Next-Track Background Prefetch (Sequential, Zero Server Spam)

    private func upcomingItemsForPrefetch() -> [QueueItem] {
        guard !queue.isEmpty else { return [] }
        var indices: [Int] = []
        if shuffleEnabled && shuffledOrder.count == queue.count,
           let pos = shuffledOrder.firstIndex(of: currentIndex) {
            for step in 1...Self.prefetchLookahead {
                let nextPos = pos + step
                if nextPos < shuffledOrder.count {
                    indices.append(shuffledOrder[nextPos])
                } else if repeatMode == .all && queue.count > 1 {
                    let wrapped = nextPos % shuffledOrder.count
                    if wrapped != pos { indices.append(shuffledOrder[wrapped]) }
                }
            }
        } else {
            for step in 1...Self.prefetchLookahead {
                let nextIdx = currentIndex + step
                if nextIdx < queue.count {
                    indices.append(nextIdx)
                } else if repeatMode == .all && queue.count > 1 {
                    let wrapped = nextIdx % queue.count
                    if wrapped != currentIndex { indices.append(wrapped) }
                }
            }
        }
        return indices.compactMap { queue.indices.contains($0) ? queue[$0] : nil }
    }

    private func scheduleNextTrackPrefetch() {
        prefetchTask?.cancel()
        prefetchingCacheKey = nil
        guard PrefsStore.shared.configured, PrefsStore.shared.isConnected else { return }

        let bitrate = PrefsStore.shared.bitrateKbps
        let candidates = upcomingItemsForPrefetch().filter { item in
            if let local = item.downloadFile, FileManager.default.fileExists(atPath: local) { return false }
            if DownloadManager.shared.downloadedRef(originKey: item.originKey, lib: item.lib, itemId: item.itemId) != nil { return false }
            let key = Self.streamCacheKey(item: item, bitrate: bitrate)
            return Self.findCachedStream(key: key) == nil
        }
        guard !candidates.isEmpty else { return }

        prefetchTask = Task {
            // Brief settle delay so the active track always gets full bandwidth first
            try? await Task.sleep(nanoseconds: 500_000_000)
            for item in candidates {
                if Task.isCancelled { break }
                let key = Self.streamCacheKey(item: item, bitrate: bitrate)
                if Self.findCachedStream(key: key) != nil { continue }

                await MainActor.run { self.prefetchingCacheKey = key }
                defer {
                    Task { @MainActor in
                        if self.prefetchingCacheKey == key { self.prefetchingCacheKey = nil }
                    }
                }
                do {
                    let ref = LibRef.from(lib: item.lib, originKey: item.originKey)
                    let resolved = try await ShyniApi.shared.resolveStream(ref: ref, itemId: item.itemId, startMs: 0, bitrateOverride: bitrate)
                    if Task.isCancelled { break }
                    let headers = try await ShyniApi.shared.streamHeaders(for: ref)
                    guard let streamURL = URL(string: resolved.url) else { continue }

                    var req = URLRequest(url: streamURL)
                    req.timeoutInterval = 45
                    headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }

                    let (tmpURL, resp) = try await ShyniApi.shared.streamDownloadSession().download(for: req)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: tmpURL)
                        break
                    }
                    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        try? FileManager.default.removeItem(at: tmpURL)
                        continue
                    }
                    let ext = Self.streamExtension(
                        response: http,
                        fallbackCodec: bitrate > 0 ? "MP3" : item.codec
                    )
                    let destURL = Self.streamCacheDir().appendingPathComponent("\(key).\(ext)")
                    let tmpSize = (try? FileManager.default.attributesOfItem(atPath: tmpURL.path)[.size] as? Int64) ?? 0
                    guard tmpSize >= 1024 else {
                        try? FileManager.default.removeItem(at: tmpURL)
                        continue
                    }
                    try? FileManager.default.removeItem(at: destURL)
                    try FileManager.default.moveItem(at: tmpURL, to: destURL)
                    Self.pruneStreamCache()
                } catch {
                    if Task.isCancelled { break }
                    // Silently ignore prefetch failures; real load will surface errors if needed
                }
            }
        }
    }

    // MARK: Stream Cache Helpers (250 MB LRU)

    private static func streamCacheDir() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.appendingPathComponent("stream_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func streamCacheKey(item: QueueItem, bitrate: Int) -> String {
        "\(PrefsStore.shared.serverKey)_\(item.originKey)_\(item.lib)_\(item.itemId)_br\(bitrate)"
    }

    private static func findCachedStream(key: String) -> URL? {
        let dir = streamCacheDir()
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return nil }
        guard let match = files.first(where: { url in
            url.lastPathComponent.hasPrefix(key + ".") &&
            ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 1024
        }) else { return nil }
        // Touch modification date for LRU retention
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: match.path)
        return match
    }

    private static func streamExtension(response: HTTPURLResponse, fallbackCodec: String?) -> String {
        if let cd = response.value(forHTTPHeaderField: "Content-Disposition"),
           let r = cd.range(of: #"filename="?([^";]+)"?"#, options: .regularExpression) {
            let ext = URL(fileURLWithPath: String(cd[r])).pathExtension.lowercased()
            if !ext.isEmpty && ext.count <= 5 { return ext }
        }
        let ct = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ct.contains("mpeg") || ct.contains("mp3") { return "mp3" }
        if ct.contains("flac") { return "flac" }
        if ct.contains("mp4") || ct.contains("m4a") || ct.contains("aac") { return "m4a" }
        if ct.contains("wav") { return "wav" }
        if ct.contains("ogg") || ct.contains("opus") { return "ogg" }
        let guessed = AudioFileFormatProbe.extFor(codec: fallbackCodec)
        return guessed == "audio" ? "mp3" : guessed
    }

    private static func mimeTypeHint(forCodec codec: String?, isTranscode: Bool) -> String? {
        if isTranscode { return nil }
        guard let raw = codec?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        switch raw {
        case "flac": return "audio/flac"
        case "mp3", "mpeg": return "audio/mpeg"
        case "alac", "m4a", "mp4": return "audio/mp4"
        case "aac": return "audio/aac"
        case "wav", "wave", "pcm": return "audio/wav"
        case "aiff", "aif": return "audio/aiff"
        case "ogg", "vorbis": return "audio/ogg"
        case "opus": return "audio/opus"
        default: return nil
        }
    }

    static func pruneStreamCache() {
        let limitMb = max(250, PrefsStore.shared.streamCacheLimitMb)
        let maxBytes: Int64 = Int64(limitMb) * 1024 * 1024
        DispatchQueue.global(qos: .background).async {
            let fm = FileManager.default
            let dir = streamCacheDir()
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
            var total: Int64 = 0
            var entries: [(URL, Int64, Date)] = []
            for f in files {
                if let vals = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                    let s = Int64(vals.fileSize ?? 0)
                    total += s
                    entries.append((f, s, vals.contentModificationDate ?? .distantPast))
                }
            }
            guard total > maxBytes else { return }
            for (url, size, _) in entries.sorted(by: { $0.2 < $1.2 }) {
                try? fm.removeItem(at: url)
                total -= size
                if total <= (maxBytes * 7) / 10 { break }
            }
        }
    }

    static func streamCacheBytes() -> Int64 {
        let fm = FileManager.default
        let dir = streamCacheDir()
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for f in files {
            if let s = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(s)
            }
        }
        return total
    }

    @discardableResult
    static func clearStreamCache() -> Int64 {
        let fm = FileManager.default
        let dir = streamCacheDir()
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var freed: Int64 = 0
        for f in files {
            let s = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if (try? fm.removeItem(at: f)) != nil {
                freed += s
            }
        }
        return freed
    }

    private func startLocalEngine(url: URL, item: QueueItem, seekMs: Int64, autoPlay: Bool) {
        isUsingLocalEngine = true
        trackStartBitrate = 0
        resolvedStream = nil
        do {
            let file = try AVAudioFile(forReading: url)
            localFile = file
            localSampleRate = file.processingFormat.sampleRate
            let fileDurMs = Int64((Double(file.length) / max(1, file.processingFormat.sampleRate)) * 1000.0)
            if fileDurMs > 0 { durationMs = fileDurMs }

            let spec = AudioFileFormatProbe.probe(url: url)
            let fp = FormatParts(codec: spec.codec ?? item.codec, rateHz: spec.rateHz ?? item.sampleRateHz, bits: spec.bits ?? item.bitDepth, bitrateKbps: spec.bitrateKbps ?? item.bitrateKbps, durationMs: durationMs)
            updateFormatLabels(for: item, formatParts: fp)

            applyEq()
            if !audioEngine.isRunning {
                try audioEngine.start()
            }
            scheduleLocalPlayback(file: file, fromMs: seekMs, autoPlay: autoPlay)
            isBuffering = false
            bufferStartedAt = nil
            isPlaying = autoPlay
            networkResumeAttempts = 0
            firstNetworkErrorAt = nil
            updateNowPlayingInfo()
            saveState()

            // Offline waveform analysis if enabled
            if PrefsStore.shared.deviceWaveformEnabled && activeWaveform == nil {
                DeviceWaveformStore.shared.analyzeLocalFile(url: url, originKey: item.originKey, lib: item.lib, itemId: item.itemId) { [weak self] _ in
                    guard let self, self.currentItem?.uid == item.uid else { return }
                    self.activeWaveform = DeviceWaveformStore.shared.displayLevels(
                        originKey: item.originKey, lib: item.lib, itemId: item.itemId,
                        exponent: PrefsStore.shared.waveformExponent
                    )
                }
            }
        } catch {
            isBuffering = false
            isPlaying = false
            errorMessage = "로컬 파일을 재생할 수 없습니다.\n(눌러서 다시 시도)"
        }
    }

    private func scheduleLocalPlayback(file: AVAudioFile, fromMs: Int64, autoPlay: Bool) {
        localScheduleGeneration += 1
        let gen = localScheduleGeneration
        playerNode.stop()

        let sr = file.processingFormat.sampleRate
        let startFrame = min(max(0, AVAudioFramePosition(Double(fromMs) / 1000.0 * sr)), max(0, file.length - 1))
        let remaining = AVAudioFrameCount(max(0, file.length - startFrame))
        guard remaining > 0 else {
            next(manual: false)
            return
        }
        localStartFrame = startFrame
        localSeekOffsetMs = fromMs
        playerNode.scheduleSegment(file, startingFrame: startFrame, frameCount: remaining, at: nil) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.localScheduleGeneration == gen, self.isUsingLocalEngine else { return }
                self.next(manual: false)
            }
        }
        if autoPlay {
            playerNode.play()
        }
    }

    private func startAVPlayer(
        urlString: String,
        headers: [String: String],
        seekMs: Int64,
        autoPlay: Bool,
        item: QueueItem,
        mimeTypeHint: String? = nil,
        prefetchOnReady: Bool = false,
        fallbackOnFailure: (() -> Void)? = nil
    ) {
        guard let url = URL(string: urlString) else {
            errorMessage = "스트림 주소가 올바르지 않습니다."
            isBuffering = false
            return
        }
        var assetOptions: [String: Any] = [:]
        if !headers.isEmpty {
            assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        if let mimeTypeHint, !mimeTypeHint.isEmpty {
            assetOptions["AVURLAssetOverrideMIMETypeKey"] = mimeTypeHint
        }
        let asset = AVURLAsset(url: url, options: assetOptions.isEmpty ? nil : assetOptions)
        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        avPlayer = player

        var didTriggerFallback = false
        avStatusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] pi, _ in
            DispatchQueue.main.async {
                guard let self, self.avPlayer === player, self.currentItem?.uid == item.uid else { return }
                switch pi.status {
                case .readyToPlay:
                    self.isBuffering = false
                    self.bufferStartedAt = nil
                    self.networkResumeAttempts = 0
                    self.firstNetworkErrorAt = nil
                    if pi.duration.isNumeric && pi.duration.seconds > 0 && self.trackStartBitrate == 0 {
                        self.durationMs = Int64(pi.duration.seconds * 1000)
                    }
                    self.updateNowPlayingInfo()
                    self.reportTrackStarted()
                    if prefetchOnReady {
                        self.scheduleNextTrackPrefetch()
                    }
                case .failed:
                    let err = pi.error ?? ApiException("재생 중 오류가 발생했습니다.")
                    if let fallbackOnFailure, !didTriggerFallback {
                        didTriggerFallback = true
                        CrashLog.record("FastStream fallback", detail: "\(url.path) mime=\(mimeTypeHint ?? "-") err=\(err.localizedDescription)")
                        fallbackOnFailure()
                        return
                    }
                    self.isBuffering = false
                    self.isPlaying = false
                    self.bufferStartedAt = nil
                    self.errorMessage = AppErrors.friendly(err) + "\n(눌러서 다시 시도)"
                    if AppErrors.isNetworkError(err) {
                        self.scheduleNetworkResume()
                    }
                default:
                    break
                }
            }
        }

        avEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.avPlayer === player, self.currentItem?.uid == item.uid else { return }
            self.reportProgress(state: "completed", force: true)
            self.next(manual: false)
        }

        try? AVAudioSession.sharedInstance().setActive(true)
        if seekMs > 0 && trackStartBitrate == 0 {
            let cm = CMTime(seconds: Double(seekMs) / 1000.0, preferredTimescale: 1000)
            player.seek(to: cm)
        }
        if autoPlay {
            player.play()
            isPlaying = true
        }
        updateNowPlayingInfo()
        saveState()
    }

    private func stopAllPlayers() {
        localScheduleGeneration += 1
        playerNode.stop()
        if let obs = avEndObserver {
            NotificationCenter.default.removeObserver(obs)
            avEndObserver = nil
        }
        avStatusObservation?.invalidate()
        avStatusObservation = nil
        avPlayer?.pause()
        avPlayer = nil
    }

    // MARK: Ticker (1s)

    private func startTicker() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.onTick()
        }
    }

    private func onTick() {
        // Buffer timeout check (60s)
        if isBuffering, let started = bufferStartedAt, Date().timeIntervalSince1970 - started > Self.bufferTimeoutSec {
            loadTask?.cancel()
            loadTask = nil
            if !isUsingLocalEngine {
                stopAllPlayers()
            }
            isBuffering = false
            isPlaying = false
            bufferStartedAt = nil
            errorMessage = "재생 준비가 너무 오래 걸립니다. 서버가 느리거나 연결이 불안정합니다.\n(눌러서 다시 시도)"
            return
        }

        if isUsingLocalEngine {
            if isPlaying, let nodeTime = playerNode.lastRenderTime, let playerTime = playerNode.playerTime(forNodeTime: nodeTime) {
                let elapsedMs = Int64(Double(playerTime.sampleTime) / max(1, playerTime.sampleRate) * 1000.0)
                positionMs = max(0, min(durationMs > 0 ? durationMs : .max, localSeekOffsetMs + elapsedMs))
            }
        } else if let player = avPlayer {
            let rawSec = player.currentTime().seconds
            if rawSec.isFinite && rawSec >= 0 {
                let rawMs = Int64(rawSec * 1000.0)
                let corrected = rawMs + (trackStartBitrate > 0 ? streamSeekOffsetMs : 0)
                positionMs = durationMs > 0 ? min(durationMs, max(0, corrected)) : max(0, corrected)
            }
            if player.timeControlStatus == .waitingToPlayAtSpecifiedRate && isPlaying {
                if !isBuffering {
                    isBuffering = true
                    bufferStartedAt = Date().timeIntervalSince1970
                }
            } else if player.timeControlStatus == .playing {
                isBuffering = false
                bufferStartedAt = nil
            }
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if isPlaying {
            if nowMs - lastProgressReportMs >= Self.progressThrottleMs {
                reportProgress(state: "playing", force: false)
            }
            if nowMs - lastCheckpointMs >= Self.progressThrottleMs {
                saveState()
                lastCheckpointMs = nowMs
            }
            checkRadioNearEnd()
            updateNowPlayingInfo()
        }
    }

    // MARK: Format Label Helper

    private func updateFormatLabels(for item: QueueItem, formatParts: FormatParts?) {
        let codec = formatParts?.codec ?? item.codec
        let rate = formatParts?.rateHz ?? item.sampleRateHz
        let bits = formatParts?.bits ?? item.bitDepth
        let br = formatParts?.bitrateKbps ?? item.bitrateKbps

        if !item.isDownloaded && trackStartBitrate > 0 {
            let label = ShyniApi.composeTranscodeLabel(bitrateKbps: trackStartBitrate, rateHz: rate, outCodec: "MP3")
            let parts = label.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
            activeCodecLabel = parts.first ?? label
            activeRateLabel = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : ""
        } else {
            let label = ShyniApi.composeFormat(codec: codec, rateHz: rate, bits: bits, bitrateKbps: br)
            let parts = label.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
            activeCodecLabel = parts.first ?? ""
            activeRateLabel = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : ""
        }
    }

    // MARK: Progress & WebSocket Reporting

    private func reportTrackStarted() {
        guard let item = currentItem, !item.isDownloaded, !item.originKey.hasPrefix("r"),
              let res = resolvedStream, res.partId > 0 else { return }
        let decision = res.transcode ? "audio_transcode" : "direct_play"
        PlaybackSessionSocket.shared.trackStarted(
            .init(
                partId: res.partId,
                decision: decision,
                positionMs: positionMs,
                metadataItemId: res.metadataItemId,
                title: item.title,
                libraryViewId: res.libraryViewId,
                viewItemId: res.viewItemId,
                durationMs: durationMs > 0 ? durationMs : nil
            )
        )
    }

    private func reportProgress(state: String, force: Bool) {
        guard let item = currentItem, !item.isDownloaded, !item.originKey.hasPrefix("r"),
              let res = resolvedStream, res.partId > 0 else { return }
        var finalState = state
        if finalState == "playing" && durationMs > 0 {
            let threshold = min(10_000, (durationMs * 5) / 100)
            if durationMs - positionMs <= threshold {
                finalState = "completed"
            }
        }
        if (finalState == "completed" || finalState == "stopped") && terminalReportedKey == item.uid {
            return
        }
        if finalState == "completed" || finalState == "stopped" {
            terminalReportedKey = item.uid
        }
        lastProgressReportMs = Int64(Date().timeIntervalSince1970 * 1000)

        let wsSent: Bool
        if finalState == "playing" {
            wsSent = PlaybackSessionSocket.shared.sendProgress(partId: res.partId, positionMs: positionMs, durationMs: durationMs > 0 ? durationMs : nil)
        } else {
            PlaybackSessionSocket.shared.sendState(partId: res.partId, state: finalState, positionMs: positionMs)
            wsSent = false
        }

        let decision = res.transcode ? "audio_transcode" : "direct_play"
        let pos = positionMs
        let dur = durationMs > 0 ? durationMs : nil
        Task {
            if force || finalState != "playing" || !wsSent {
                await ShyniApi.shared.reportPlaybackProgress(
                    partId: res.partId, positionMs: pos, state: finalState,
                    metadataItemId: res.metadataItemId, libraryViewId: res.libraryViewId,
                    viewItemId: res.viewItemId, durationMs: dur, decision: decision
                )
            }
            if let metaId = res.metadataItemId, metaId > 0 {
                await ShyniApi.shared.reportMusicPlaybackState(trackId: metaId, positionMs: pos, durationMs: dur)
            }
        }
    }

    private func reportStoppedForCurrent() {
        guard let res = resolvedStream, res.partId > 0 else { return }
        reportProgress(state: "stopped", force: true)
        PlaybackSessionSocket.shared.trackEnded(partId: res.partId)
    }

    // MARK: Endless Radio Auto-Extend

    private func queueArtistCodes() -> [String] {
        guard PrefsStore.shared.radioBasisQueue else { return [] }
        var seen = Set<String>()
        var codes: [String] = []
        for item in queue.prefix(500) {
            let a = item.artist.trimmingCharacters(in: .whitespaces)
            guard !a.isEmpty else { continue }
            let code = "\(item.originKey):\(item.lib):\(a)"
            if !seen.contains(code) {
                seen.insert(code)
                codes.append(code)
                if codes.count >= 50 { break }
            }
        }
        return codes
    }

    private func checkRadioNearEnd() {
        guard PrefsStore.shared.radioAutoExtend,
              PrefsStore.shared.configured,
              repeatMode == .off,
              !radioExtendInFlight,
              radioError == nil,
              currentIndex == queue.count - 1,
              let last = queue.last,
              !last.isDownloaded else { return }

        let nearEnd = durationMs > 0 && durationMs - positionMs <= Self.radioTriggerRemainingMs
        let codes = queueArtistCodes()
        let basis = PrefsStore.shared.radioBasisQueue
        let key = RadioPool.seedKey(for: last, queueArtistCodes: codes, basisQueue: basis)

        Task {
            let poolReady = await RadioPool.shared.hasReady(for: key)
            guard poolReady || nearEnd else { return }
            await MainActor.run {
                self.performRadioFetch(seed: last, queueArtistCodes: codes, basisQueue: basis, manual: false)
            }
        }
    }

    func triggerRadioFetch(manual: Bool = true) {
        guard PrefsStore.shared.configured else {
            radioError = "서버 연결이 필요합니다"
            return
        }
        guard let seed = (manual ? (queue.last ?? currentItem) : queue.last) else {
            radioError = "재생 중인 곡이 없습니다"
            return
        }
        guard !seed.isDownloaded else {
            radioError = "오프라인 다운로드 곡은 라디오 추천을 지원하지 않습니다"
            return
        }
        performRadioFetch(seed: seed, queueArtistCodes: queueArtistCodes(), basisQueue: PrefsStore.shared.radioBasisQueue, manual: manual)
    }

    private func performRadioFetch(seed: QueueItem, queueArtistCodes: [String], basisQueue: Bool, manual: Bool) {
        guard !radioExtendInFlight else { return }
        radioExtendInFlight = true
        radioLoading = true
        radioError = nil

        Task {
            defer {
                Task { @MainActor in
                    self.radioExtendInFlight = false
                    self.radioLoading = false
                }
            }
            let res = await RadioPool.shared.fetchNowDetailed(
                seed: seed,
                queueArtistCodes: queueArtistCodes,
                basisQueue: basisQueue,
                ignoreLatch: manual
            )
            let existing = Set(self.queue.map(\.trackIdentity))
            let fresh = res.tracks.filter { !existing.contains($0.trackIdentity) }.prefix(25)
            guard !fresh.isEmpty else {
                await MainActor.run {
                    self.radioError = res.error ?? "새로운 추천 곡이 없습니다"
                }
                return
            }
            let items = fresh.map { QueueItem.from(track: $0, isRadio: true) }
            await MainActor.run {
                self.radioError = nil
                self.queue.append(contentsOf: items)
                self.saveState()
                self.scheduleNextTrackPrefetch()
                ToastCenter.shared.show(radioToastText(titles: items.map(\.title)))
            }
        }
    }

    // MARK: Network Auto-Resume (3 attempts, 15s / 30s, 5m window)

    private func scheduleNetworkResume() {
        guard networkResumeAttempts < 3 else { return }
        let now = Date().timeIntervalSince1970
        if firstNetworkErrorAt == nil { firstNetworkErrorAt = now }
        guard let first = firstNetworkErrorAt, now - first < 300 else { return }
        let delay: TimeInterval = networkResumeAttempts == 0 ? 15 : 30
        networkResumeAttempts += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.attemptNetworkResumeIfNeeded(force: false)
        }
    }

    private func attemptNetworkResumeIfNeeded(force: Bool) {
        guard errorMessage != nil, PrefsStore.shared.isConnected else { return }
        if force || networkResumeAttempts <= 3 {
            retryCurrent()
        }
    }

    // MARK: Lock Screen / Control Center

    private func setupRemoteCommands() {
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        rc.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        rc.nextTrackCommand.addTarget { [weak self] _ in self?.next(manual: true); return .success }
        rc.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        rc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(toMs: Int64(e.positionTime * 1000), immediate: true)
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let item = currentItem else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if durationMs > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(durationMs) / 1000.0
        }
        if let img = currentArtworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func handleInterruption(_ notif: Notification) {
        guard let typeVal = notif.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
        switch type {
        case .began:
            pause()
        case .ended:
            if let optVal = notif.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: optVal).contains(.shouldResume) {
                resume()
            }
        @unknown default:
            break
        }
    }

    // MARK: Shuffle & Persistence

    private func rebuildShuffleOrder() {
        guard shuffleEnabled, !queue.isEmpty else { shuffledOrder = []; return }
        var others = queue.indices.filter { $0 != currentIndex }
        others.shuffle()
        shuffledOrder = [currentIndex] + others
    }

    private func saveState() {
        PlaybackStateStore.save(
            items: queue,
            index: currentIndex,
            positionMs: positionMs,
            shuffle: shuffleEnabled,
            repeatMode: repeatMode
        )
    }

    private func restoreState() {
        guard let state = PlaybackStateStore.load() else { return }
        queue = state.items
        currentIndex = max(0, min(state.items.count - 1, state.index))
        positionMs = state.positionMs
        shuffleEnabled = state.shuffle
        repeatMode = RepeatMode(rawValue: state.repeatMode) ?? .off
        if let cur = currentItem {
            durationMs = cur.durationMs
            updateFormatLabels(for: cur, formatParts: nil)
        }
        rebuildShuffleOrder()
    }
}
