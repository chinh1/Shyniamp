import Foundation

/// Exact port of PlaybackSessionSocket.java — outbound-only WebSocket at /ws/playback.
final class PlaybackSessionSocket {
    static let shared = PlaybackSessionSocket()

    struct SessionStart {
        let partId: Int
        let decision: String
        let positionMs: Int64
        let metadataItemId: Int?
        let title: String?
        let libraryViewId: Int?
        let viewItemId: Int?
        let durationMs: Int64?
    }

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var current: SessionStart?
    private var reconnectAttempts = 0
    private var reconnectWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "shyniamp.ws.playback")

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 0
        session = URLSession(configuration: cfg)
    }

    func trackStarted(_ info: SessionStart) {
        queue.async {
            self.closeWork?.cancel()
            self.current = info
            self.reconnectAttempts = 0
            self.ensureConnectedAndSendStart()
        }
    }

    @discardableResult
    func sendProgress(partId: Int, positionMs: Int64, durationMs: Int64?) -> Bool {
        var payload: [String: Any] = [
            "type": "progress",
            "part_id": partId,
            "position_ms": max(0, positionMs),
            "state": "playing"
        ]
        if let d = durationMs, d > 0 { payload["duration_ms"] = d }
        return send(payload)
    }

    func sendState(partId: Int, state: String, positionMs: Int64) {
        send([
            "type": "state",
            "part_id": partId,
            "state": state,
            "position_ms": max(0, positionMs)
        ])
    }

    func trackEnded(partId: Int) {
        queue.async {
            _ = self.sendImmediate(["type": "stop", "part_id": partId])
            self.current = nil
            self.reconnectAttempts = 0
            self.reconnectWork?.cancel()
            self.closeWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.task?.cancel(with: .normalClosure, reason: "track ended".data(using: .utf8))
                self?.task = nil
            }
            self.closeWork = work
            self.queue.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    func shutdown() {
        queue.async {
            if let cur = self.current {
                _ = self.sendImmediate(["type": "stop", "part_id": cur.partId])
            }
            self.current = nil
            self.reconnectAttempts = 0
            self.reconnectWork?.cancel()
            self.closeWork?.cancel()
            self.task?.cancel(with: .normalClosure, reason: "service destroyed".data(using: .utf8))
            self.task = nil
        }
    }

    // MARK: Internals

    private func wsURL() -> URL? {
        let base = PrefsStore.shared.serverUrl
        guard !base.isEmpty else { return nil }
        if base.hasPrefix("https://") {
            return URL(string: "wss://" + base.dropFirst("https://".count) + "/ws/playback")
        } else if base.hasPrefix("http://") {
            return URL(string: "ws://" + base.dropFirst("http://".count) + "/ws/playback")
        }
        return nil
    }

    private func ensureConnectedAndSendStart() {
        guard let cur = current else { return }
        if task != nil && task?.state == .running {
            sendStartPayload(cur)
            return
        }
        guard let url = wsURL() else { return }
        Task {
            guard let tok = try? await ShyniApi.shared.ensureToken() else {
                self.scheduleReconnect()
                return
            }
            self.queue.async {
                guard let cur = self.current else { return }
                var req = URLRequest(url: url)
                req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
                req.setValue(PrefsStore.shared.deviceId, forHTTPHeaderField: "X-Device-Id")
                let ws = self.session?.webSocketTask(with: req)
                self.task = ws
                ws?.resume()
                self.reconnectAttempts = 0
                self.listen(ws)
                self.sendStartPayload(cur)
            }
        }
    }

    private func listen(_ ws: URLSessionWebSocketTask?) {
        ws?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                // Outbound-only protocol (matches PlaybackSessionSocket.java onMessage no-op)
                self.listen(ws)
            case .failure:
                self.queue.async {
                    if self.task === ws {
                        self.task = nil
                        self.scheduleReconnect()
                    }
                }
            }
        }
    }

    private func scheduleReconnect() {
        guard current != nil else { return }
        reconnectWork?.cancel()
        let shift = min(reconnectAttempts, 4)
        let delaySec = min(Double((1 << shift) * 2), 30.0)
        reconnectAttempts += 1
        let work = DispatchWorkItem { [weak self] in
            self?.ensureConnectedAndSendStart()
        }
        reconnectWork = work
        queue.asyncAfter(deadline: .now() + delaySec, execute: work)
    }

    private func sendStartPayload(_ cur: SessionStart) {
        var payload: [String: Any] = [
            "type": "start",
            "part_id": cur.partId,
            "state": "playing",
            "decision": cur.decision,
            "platform": "mobile",
            "player": "ios",
            "device_id": PrefsStore.shared.deviceId,
            "device_name": PrefsStore.shared.deviceName,
            "position_ms": max(0, cur.positionMs)
        ]
        if let m = cur.metadataItemId { payload["metadata_item_id"] = m }
        if let t = cur.title, !t.isEmpty { payload["title"] = t }
        if let lv = cur.libraryViewId { payload["library_view_id"] = lv }
        if let vi = cur.viewItemId { payload["view_item_id"] = vi }
        if let d = cur.durationMs, d > 0 { payload["duration_ms"] = d }
        _ = sendImmediate(payload)
    }

    @discardableResult
    private func send(_ payload: [String: Any]) -> Bool {
        guard let task, task.state == .running else { return false }
        return sendImmediate(payload)
    }

    @discardableResult
    private func sendImmediate(_ payload: [String: Any]) -> Bool {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return false }
        task.send(.string(text)) { _ in }
        return true
    }
}
