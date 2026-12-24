import Foundation

/// Serialized playlist mutation queue with floating pill notices (matches PlaylistWorkState.java).
@Observable
final class PlaylistWorkState {
    static let shared = PlaylistWorkState()

    var runningLabel: String? = nil
    var queuedCount: Int = 0
    var revision: Int = 0
    var lastNotice: String? = nil
    var lastNoticeSuccess: Bool = true

    private var workQueue: [(label: String, action: () async throws -> String)] = []
    private var isProcessing = false
    private var hideWork: DispatchWorkItem?

    private init() {}

    func enqueue(label: String, action: @escaping () async throws -> String) {
        workQueue.append((label, action))
        queuedCount = workQueue.count
        if !isProcessing {
            processNext()
        }
    }

    private func processNext() {
        guard !workQueue.isEmpty else {
            isProcessing = false
            runningLabel = nil
            queuedCount = 0
            return
        }
        isProcessing = true
        let next = workQueue.removeFirst()
        runningLabel = next.label
        queuedCount = workQueue.count

        Task {
            do {
                let message = try await next.action()
                await MainActor.run {
                    self.revision += 1
                    PrefsStore.shared.bumpDataRevision()
                    self.showNotice(message, success: true)
                    self.processNext()
                }
            } catch {
                let msg = AppErrors.friendly(error)
                await MainActor.run {
                    self.showNotice(msg, success: false)
                    self.processNext()
                }
            }
        }
    }

    private func showNotice(_ text: String, success: Bool) {
        hideWork?.cancel()
        lastNotice = text
        lastNoticeSuccess = success
        let delay: TimeInterval = success ? 2.2 : 3.2
        let work = DispatchWorkItem { [weak self] in
            self?.lastNotice = nil
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
