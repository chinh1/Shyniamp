import SwiftUI
import UIKit

/// Matches desktop Shyni "URL 추가" dialog:
/// Imports Genie or Spotify share URL via /music-playlists/import-jobs with live background polling.
struct PlaylistUrlImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var matchMode = "matched"
    @State private var onlineSearch = false
    @State private var isImporting = false
    @State private var statusMessage: String? = nil
    @State private var isError = false
    @State private var isSuccess = false
    @State private var pollTask: Task<Void, Never>?
    @State private var lastResult: ShyniApi.ImportJobResult? = nil
    @State private var searchRow: ShyniApi.ImportReportRow? = nil
    @State private var addedRowIds: Set<String> = []
    @State private var batchRunning = false
    @State private var batchDone = 0
    @State private var batchTotal = 0
    @State private var batchAdded = 0
    @State private var batchDuplicate = 0
    @State private var batchMissed = 0
    @State private var batchSummary: String? = nil
    @State private var batchTask: Task<Void, Never>?

    private var isSpotifyURL: Bool {
        guard let comps = URLComponents(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = comps.host?.lowercased() else { return false }
        return host == "open.spotify.com" || host.hasSuffix(".spotify.com")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        TextField("https://open.spotify.com/... 또는 지니 URL", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(isImporting)

                        if !urlText.isEmpty && !isImporting {
                            Button {
                                urlText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(ShyniTheme.text2)
                            }
                            .buttonStyle(.plain)
                        } else if !isImporting {
                            Button("붙여넣기") {
                                if let s = UIPasteboard.general.string {
                                    urlText = s.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ShyniTheme.accent)
                            .buttonStyle(.plain)
                        }
                    }

                    Text("서버에서 재생 가능한 곡을 내 재생목록에 추가합니다.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(ShyniTheme.text2)
                } header: {
                    Text("지니 또는 Spotify 공유 URL")
                }

                Section {
                    Picker("매칭 방식", selection: $matchMode) {
                        Text("전체 곡").tag("all")
                        Text("매칭된 곡만").tag("matched")
                    }
                    .pickerStyle(.segmented)
                    .disabled(isImporting)

                    if isSpotifyURL {
                        Toggle("온라인 검색 보조 사용", isOn: $onlineSearch)
                            .tint(ShyniTheme.accent)
                            .disabled(isImporting)
                    }
                } header: {
                    Text("가져오기 옵션")
                }

                if let msg = statusMessage {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            if isImporting {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(ShyniTheme.accent)
                                    .padding(.top, 2)
                            } else {
                                Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(isSuccess ? ShyniTheme.accent : ShyniTheme.error)
                            }
                            Text(msg)
                                .font(.system(size: 15))
                                .foregroundStyle(isError ? ShyniTheme.error : ShyniTheme.text)
                        }
                        .padding(.vertical, 2)
                    }
                }

                if let res = lastResult, !res.excludedRows.isEmpty {
                    let remainingRows = res.excludedRows.filter { !addedRowIds.contains($0.id) }
                    Section {
                        if let pid = res.playlistId, !remainingRows.isEmpty || batchRunning || batchSummary != nil {
                            VStack(alignment: .leading, spacing: 8) {
                                if batchRunning {
                                    ProgressView(value: Double(batchDone), total: Double(max(1, batchTotal)))
                                        .tint(ShyniTheme.accent)
                                    HStack {
                                        Text("자동 매칭 중… (\(batchDone)/\(batchTotal)) · 추가 \(batchAdded)곡")
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(ShyniTheme.text)
                                        Spacer()
                                        Button("중단") {
                                            batchTask?.cancel()
                                        }
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(ShyniTheme.error)
                                        .buttonStyle(.borderless)
                                    }
                                } else {
                                    if !remainingRows.isEmpty {
                                        Button {
                                            startBatchAutoAdd(playlistId: pid, rows: remainingRows)
                                        } label: {
                                            HStack {
                                                Spacer()
                                                Image(systemName: "wand.and.stars")
                                                    .font(.system(size: 14.5, weight: .bold))
                                                Text("누락 곡 자동 매칭 · 일괄 추가 (\(remainingRows.count)곡)")
                                                    .font(.system(size: 14.5, weight: .bold))
                                                Spacer()
                                            }
                                            .padding(.vertical, 9)
                                            .foregroundStyle(ShyniTheme.onAccent)
                                            .background(ShyniTheme.accent, in: RoundedRectangle(cornerRadius: 11))
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    if let sum = batchSummary {
                                        Text(sum)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(ShyniTheme.text2)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        ForEach(res.excludedRows) { row in
                            let isAdded = addedRowIds.contains(row.id)
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text("\(row.position)번")
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundStyle(ShyniTheme.text2)
                                        Text(row.statusLabel)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(row.status == "unavailable" ? ShyniTheme.error : ShyniTheme.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                (row.status == "unavailable" ? ShyniTheme.error : ShyniTheme.accent).opacity(0.14),
                                                in: Capsule()
                                            )
                                    }
                                    Text(row.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.text)
                                        .lineLimit(2)
                                    if !row.artistName.isEmpty {
                                        Text(row.artistName)
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(ShyniTheme.text2)
                                            .lineLimit(1)
                                    }
                                    if let reason = row.reasonMessage, !reason.isEmpty {
                                        Text(reason)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(ShyniTheme.text2.opacity(0.88))
                                            .lineLimit(2)
                                    }
                                }
                                Spacer(minLength: 6)
                                if isAdded {
                                    Label("추가됨", systemImage: "checkmark.circle.fill")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.accent)
                                        .padding(.top, 4)
                                } else {
                                    Button {
                                        searchRow = row
                                    } label: {
                                        Text("검색해서 추가")
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundStyle(ShyniTheme.text)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(ShyniTheme.card, in: Capsule())
                                    }
                                    .buttonStyle(.borderless)
                                    .padding(.top, 2)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("제외된 곡 (\(res.excludedRows.count)곡)")
                    } footer: {
                        Text("자동 매칭은 제목과 가수가 모두 일치하는 스튜디오 버전을 우선 선택해 라이브·MR·다른 곡을 걸러냅니다.")
                            .font(.system(size: 13))
                    }
                }

                Section {
                    Button {
                        Task { await startImport() }
                    } label: {
                        HStack {
                            Spacer()
                            if isImporting {
                                ProgressView()
                                    .tint(ShyniTheme.onAccent)
                                    .padding(.trailing, 6)
                            }
                            Text(isImporting ? "가져오는 중…" : "추가")
                                .font(.system(size: 17, weight: .bold))
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isImporting ? ShyniTheme.card : ShyniTheme.accent)
                    .foregroundStyle(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isImporting ? ShyniTheme.text2 : ShyniTheme.onAccent)
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isImporting || batchRunning)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ShyniTheme.bg)
            .navigationTitle("URL 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .sheet(item: $searchRow) { row in
                QuickTrackSearchAddSheet(
                    initialQuery: [row.title, row.artistName].filter { !$0.isEmpty }.joined(separator: " "),
                    targetPlaylistId: lastResult?.playlistId,
                    targetPlaylistName: lastResult?.playlistName,
                    onAdded: {
                        addedRowIds.insert(row.id)
                        PrefsStore.shared.bumpDataRevision()
                    }
                )
            }
            .onDisappear {
                pollTask?.cancel()
                batchTask?.cancel()
            }
            .task {
                // Recover any active background import job on open
                if let active = await ShyniApi.shared.recoverPlaylistImportJob() {
                    beginPolling(initial: active)
                }
            }
        }
    }

    private func startBatchAutoAdd(playlistId: Int, rows: [ShyniApi.ImportReportRow]) {
        batchTask?.cancel()
        batchRunning = true
        batchDone = 0
        batchTotal = rows.count
        batchAdded = 0
        batchDuplicate = 0
        batchMissed = 0
        batchSummary = nil

        batchTask = Task {
            let expand = PrefsStore.shared.searchExpand()
            for row in rows {
                if Task.isCancelled { break }
                let primaryQuery = [row.title, row.artistName].filter { !$0.isEmpty }.joined(separator: " ")
                var bestHit: SearchHit? = nil

                if let hits = try? await ShyniApi.shared.searchGlobal(
                    query: primaryQuery,
                    kindsMask: PrefsStore.searchTrack,
                    expand: expand,
                    sort: PrefsStore.searchSortRelevance
                ) {
                    bestHit = Self.bestAutoMatch(for: row, hits: hits.filter { $0.kind == PrefsStore.searchTrack })
                }

                // Fallback: search by clean stripped title if combined query missed
                if bestHit == nil && !row.artistName.isEmpty && !Task.isCancelled {
                    let cleanTitle = Self.normalizeCore(row.title)
                    if !cleanTitle.isEmpty,
                       let hits = try? await ShyniApi.shared.searchGlobal(
                           query: cleanTitle,
                           kindsMask: PrefsStore.searchTrack,
                           expand: expand,
                           sort: PrefsStore.searchSortRelevance
                       ) {
                        bestHit = Self.bestAutoMatch(for: row, hits: hits.filter { $0.kind == PrefsStore.searchTrack })
                    }
                }

                if Task.isCancelled { break }

                var didAdd = false
                var wasDup = false
                if let hit = bestHit {
                    let track = Track(
                        lib: hit.lib,
                        itemId: hit.itemId,
                        title: hit.title,
                        artist: hit.subtitle,
                        album: hit.albumTitle,
                        durationMs: 0,
                        artworkUrl: hit.thumbUrl,
                        originKey: hit.originKey
                    )
                    if let res = try? await ShyniApi.shared.addTrackToPlaylist(playlistId: playlistId, track: track) {
                        if res == .alreadyPresent {
                            wasDup = true
                        } else {
                            didAdd = true
                        }
                    } else {
                        CrashLog.record("BatchAutoAdd failed", detail: "pid=\(playlistId) row=\(row.title) hit=\(hit.originKey):\(hit.lib):\(hit.itemId)")
                    }
                }

                await MainActor.run {
                    self.batchDone += 1
                    if didAdd {
                        self.batchAdded += 1
                        self.addedRowIds.insert(row.id)
                    } else if wasDup {
                        self.batchDuplicate += 1
                        self.addedRowIds.insert(row.id)
                    } else {
                        self.batchMissed += 1
                    }
                }

                try? await Task.sleep(nanoseconds: 70_000_000)
            }

            let cancelled = Task.isCancelled
            await MainActor.run {
                self.batchRunning = false
                if self.batchAdded > 0 {
                    PrefsStore.shared.bumpDataRevision()
                }
                var parts: [String] = []
                parts.append(cancelled ? "중단됨" : "자동 추가 완료")
                parts.append("추가 \(self.batchAdded)곡")
                if self.batchDuplicate > 0 { parts.append("이미 있음 \(self.batchDuplicate)곡") }
                if self.batchMissed > 0 { parts.append("미매칭 \(self.batchMissed)곡") }
                self.batchSummary = parts.joined(separator: " · ")
                if !cancelled && self.batchAdded > 0 {
                    Haptics.success()
                }
            }
        }
    }

    private static func bestAutoMatch(for row: ShyniApi.ImportReportRow, hits: [SearchHit]) -> SearchHit? {
        var best: SearchHit?
        var bestScore = 0
        for hit in hits {
            let s = matchScore(row: row, hit: hit)
            if s > bestScore {
                bestScore = s
                best = hit
            }
        }
        return bestScore >= 110 ? best : nil
    }

    private static func matchScore(row: ShyniApi.ImportReportRow, hit: SearchHit) -> Int {
        let rowTitle = normalizeCore(row.title)
        let hitTitle = normalizeCore(hit.title)
        guard !rowTitle.isEmpty, !hitTitle.isEmpty else { return 0 }

        var score = 0
        if hitTitle == rowTitle {
            score += 100
        } else if hitTitle.hasPrefix(rowTitle) || rowTitle.hasPrefix(hitTitle) {
            let ratio = Double(min(hitTitle.count, rowTitle.count)) / Double(max(hitTitle.count, rowTitle.count))
            if ratio >= 0.58 { score += 72 } else { return 0 }
        } else {
            return 0
        }

        let rowArtistRaw = row.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rowArtistRaw.isEmpty {
            let rowArtist = normalizeCore(rowArtistRaw)
            let hitArtist = normalizeCore(hit.subtitle)
            if !rowArtist.isEmpty && !hitArtist.isEmpty {
                if hitArtist == rowArtist || hitArtist.contains(rowArtist) || rowArtist.contains(hitArtist) {
                    score += 60
                } else {
                    let tokens = rowArtistRaw
                        .lowercased()
                        .components(separatedBy: CharacterSet(charactersIn: "&,/•;"))
                        .map { normalizeCore($0) }
                        .filter { $0.count >= 2 }
                    if tokens.contains(where: { hitArtist.contains($0) }) {
                        score += 40
                    } else {
                        return 0
                    }
                }
            } else {
                return 0
            }
        } else {
            // Without an artist name, require exact title match only
            guard hitTitle == rowTitle else { return 0 }
            score += 20
        }

        // Penalize unintended Live / Instrumental / Karaoke / Remix variants
        let rowLow = row.title.lowercased()
        let hitLow = (hit.title + " " + hit.albumTitle).lowercased()
        for kw in ["live", "instrumental", "karaoke", "remix", "acoustic", "demo", "mr"] {
            let pattern = "\\b\(kw)\\b"
            if hitLow.range(of: pattern, options: .regularExpression) != nil &&
               rowLow.range(of: pattern, options: .regularExpression) == nil {
                score -= 18
            }
        }
        if hit.title.lowercased().trimmingCharacters(in: .whitespaces) == row.title.lowercased().trimmingCharacters(in: .whitespaces) {
            score += 15
        }
        return score
    }

    private static func normalizeCore(_ raw: String) -> String {
        var s = raw.lowercased()
        // Strip parenthetical/bracketed tags like (Remastered), [Live], (Feat. ...)
        s = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: " ", options: .regularExpression)
        // Strip trailing " - Remastered / Single / Version ..."
        s = s.replacingOccurrences(of: #"\s+-\s+(remaster|single|live|mono|stereo|edit|version|radio|bonus|deluxe|acoustic).*$"#, with: "", options: .regularExpression)
        // Keep letters (including Hangul/CJK) and digits only
        let filtered = s.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(filtered)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private func startImport() async {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        batchTask?.cancel()
        batchRunning = false
        batchSummary = nil
        isImporting = true
        isError = false
        isSuccess = false
        lastResult = nil
        addedRowIds.removeAll()
        statusMessage = "전체 곡과 저장 대상을 확인 중입니다…"

        do {
            let job = try await ShyniApi.shared.startPlaylistImportJob(
                url: trimmed,
                matchMode: matchMode,
                onlineSearch: isSpotifyURL && onlineSearch
            )
            beginPolling(initial: job)
        } catch {
            isImporting = false
            isError = true
            statusMessage = AppErrors.friendly(error)
        }
    }

    private func beginPolling(initial: ShyniApi.ImportJobResult) {
        pollTask?.cancel()
        isImporting = true
        isError = false
        isSuccess = false
        if initial.status == "pending" {
            statusMessage = "서버에서 재생목록을 확인·매칭 중입니다…\n창을 닫아도 백그라운드에서 계속 진행됩니다."
        }
        pollTask = Task {
            var job = initial
            let deadline = Date().addingTimeInterval(600)
            while job.status == "pending" {
                if Task.isCancelled { return }
                if Date() >= deadline {
                    await MainActor.run {
                        self.isImporting = false
                        self.isError = true
                        self.statusMessage = "상태 확인이 지연되고 있습니다. 잠시 후 다시 열어 결과를 확인해 주세요."
                    }
                    return
                }
                let ns = UInt64(max(1000, min(5000, job.pollAfterMs))) * 1_000_000
                try? await Task.sleep(nanoseconds: ns)
                if Task.isCancelled { return }
                if let updated = try? await ShyniApi.shared.pollPlaylistImportJob(requestId: job.requestId) {
                    job = updated
                }
            }
            await MainActor.run {
                self.isImporting = false
                if job.status == "ready" {
                    self.isSuccess = true
                    self.lastResult = job
                    let omitted = job.unmatchedCount + job.unavailableCount
                    var msg = "\(job.playlistName ?? "재생목록") · \(job.trackCount)곡을 추가했습니다!"
                    if omitted > 0 { msg += " (\(omitted)곡 제외)" }
                    if job.duplicateCount > 0 { msg += " (중복 \(job.duplicateCount)곡 정리)" }
                    self.statusMessage = msg
                    PrefsStore.shared.bumpDataRevision()
                    Haptics.success()
                } else {
                    self.isError = true
                    self.lastResult = job
                    self.statusMessage = job.errorMessage ?? "가져오기를 완료하지 못했습니다."
                }
            }
        }
    }
}

/// Quick in-place search sheet launched from excluded import report rows to manually add missing songs.
private struct QuickTrackSearchAddSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    let targetPlaylistId: Int?
    let targetPlaylistName: String?
    let onAdded: () -> Void

    @State private var results: [SearchHit] = []
    @State private var searching = false
    @State private var addedIds: Set<String> = []
    @State private var addingIds: Set<String> = []
    @State private var inlineNotice: String? = nil
    @State private var inlineNoticeIsError = false
    @State private var pickerTracks: [Track]? = nil
    @State private var errorMsg: String? = nil

    init(initialQuery: String, targetPlaylistId: Int?, targetPlaylistName: String?, onAdded: @escaping () -> Void) {
        _query = State(initialValue: initialQuery)
        self.targetPlaylistId = targetPlaylistId
        self.targetPlaylistName = targetPlaylistName
        self.onAdded = onAdded
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ShyniTheme.text2)
                    TextField("곡 제목 또는 가수 검색", text: $query)
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(ShyniTheme.text2)
                        }
                        .buttonStyle(.plain)
                    }
                    Button("검색") {
                        Task { await runSearch() }
                    }
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(ShyniTheme.accent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

                if let notice = inlineNotice {
                    HStack(spacing: 8) {
                        Image(systemName: inlineNoticeIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(inlineNoticeIsError ? ShyniTheme.error : ShyniTheme.accent)
                            .font(.system(size: 14))
                        Text(notice)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(inlineNoticeIsError ? ShyniTheme.error : ShyniTheme.text)
                            .lineLimit(3)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background((inlineNoticeIsError ? ShyniTheme.error : ShyniTheme.accent).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.opacity)
                }

                if searching {
                    ProgressView("검색 중…")
                        .tint(ShyniTheme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = errorMsg {
                    Text(err)
                        .font(.system(size: 15))
                        .foregroundStyle(ShyniTheme.error)
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if results.isEmpty {
                    Text("검색 결과가 없습니다.")
                        .font(.system(size: 15))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    List(results) { hit in
                        let isAdded = addedIds.contains(hit.id)
                        let isAdding = addingIds.contains(hit.id)
                        HStack(spacing: 12) {
                            ShyniArtworkView(urlString: hit.thumbUrl, title: hit.title, cornerRadius: 8)
                                .frame(width: 46, height: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title)
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.text)
                                    .lineLimit(1)
                                let sub = [hit.subtitle, hit.albumTitle].filter { !$0.isEmpty }.joined(separator: " · ")
                                Text(sub)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(ShyniTheme.text2)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                Task { await addHit(hit) }
                            } label: {
                                if isAdded {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundStyle(ShyniTheme.accent)
                                        .frame(minWidth: 50, minHeight: 32)
                                } else if isAdding {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(ShyniTheme.onAccent)
                                        .frame(minWidth: 50, minHeight: 30)
                                        .background(ShyniTheme.accent, in: Capsule())
                                } else {
                                    Text("추가")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(ShyniTheme.onAccent)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(ShyniTheme.accent, in: Capsule())
                                }
                            }
                            .disabled(isAdded || isAdding)
                            .buttonStyle(.borderless)
                        }
                        .listRowBackground(ShyniTheme.bg)
                    }
                    .listStyle(.plain)
                }
            }
            .background(ShyniTheme.bg)
            .navigationTitle(targetPlaylistName.map { "'\($0)'에 추가" } ?? "검색해서 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(get: { pickerTracks != nil }, set: { if !$0 { pickerTracks = nil } })) {
                if let tracks = pickerTracks {
                    PlaylistPickerSheet(tracks: tracks)
                }
            }
            .task {
                await runSearch()
            }
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searching = true
        errorMsg = nil
        do {
            let hits = try await ShyniApi.shared.searchGlobal(
                query: q,
                kindsMask: PrefsStore.searchTrack,
                expand: PrefsStore.shared.searchExpand(),
                sort: PrefsStore.searchSortRelevance
            )
            results = hits.filter { $0.kind == PrefsStore.searchTrack }
        } catch {
            errorMsg = AppErrors.friendly(error)
        }
        searching = false
    }

    private func addHit(_ hit: SearchHit) async {
        let track = Track(
            lib: hit.lib,
            itemId: hit.itemId,
            title: hit.title,
            artist: hit.subtitle,
            album: hit.albumTitle,
            durationMs: 0,
            artworkUrl: hit.thumbUrl,
            originKey: hit.originKey
        )
        guard let pid = targetPlaylistId else {
            pickerTracks = [track]
            return
        }
        addingIds.insert(hit.id)
        defer { addingIds.remove(hit.id) }
        do {
            let res = try await ShyniApi.shared.addTrackToPlaylist(playlistId: pid, track: track)
            addedIds.insert(hit.id)
            onAdded()
            Haptics.success()
            withAnimation {
                inlineNoticeIsError = false
                inlineNotice = res == .alreadyPresent
                    ? "'\(hit.title)'은(는) 이미 재생목록에 있습니다."
                    : "'\(hit.title)' 곡을 추가했습니다!"
            }
        } catch {
            let msg = AppErrors.friendly(error)
            CrashLog.record("QuickAdd failed", detail: "pid=\(pid) origin=\(hit.originKey) lib=\(hit.lib) id=\(hit.itemId)\n\(msg)")
            withAnimation {
                inlineNoticeIsError = true
                inlineNotice = "추가 실패: \(msg)"
            }
        }
    }
}

/// Matches desktop Shyni "태그 추가" dialog using GET/PUT/DELETE /music-playlists/tags.
struct PlaylistTagSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var payload = ShyniApi.TagPickerPayload()
    @State private var selectedTags: Set<String> = []
    @State private var selectedTrends: Set<String> = []
    @State private var loading = true
    @State private var saving = false
    @State private var errorMsg: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if loading {
                        ProgressView("태그 목록 불러오는 중…")
                            .tint(ShyniTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                    } else if let err = errorMsg {
                        Text(err)
                            .font(.system(size: 15.5))
                            .foregroundStyle(ShyniTheme.error)
                            .padding(20)
                    } else if payload.tags.isEmpty && payload.trends.isEmpty {
                        Text("선택 가능한 태그가 없습니다.")
                            .font(.system(size: 15.5))
                            .foregroundStyle(ShyniTheme.text2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                    } else {
                        if !payload.tags.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("태그 선택")
                                        .font(.system(size: 17.5, weight: .bold))
                                        .foregroundStyle(ShyniTheme.text)
                                    Spacer()
                                    Text("\(selectedTags.count) / \(payload.maxTags)")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.accent)
                                }
                                chipGrid(items: payload.tags, selected: $selectedTags, maxCount: payload.maxTags)
                            }
                        }

                        if !payload.trends.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("트렌드 선택")
                                        .font(.system(size: 17.5, weight: .bold))
                                        .foregroundStyle(ShyniTheme.text)
                                    Spacer()
                                    Text("\(selectedTrends.count) / \(payload.maxTrends)")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.accent)
                                }
                                chipGrid(items: payload.trends, selected: $selectedTrends, maxCount: payload.maxTrends)
                            }
                        }

                        if !selectedTags.isEmpty || !selectedTrends.isEmpty {
                            Button(role: .destructive) {
                                Task { await clearTags() }
                            } label: {
                                Text("선택한 태그 모두 해제")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(ShyniTheme.bg)
            .navigationTitle("태그 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        Task { await save() }
                    }
                    .disabled(saving || loading)
                    .fontWeight(.bold)
                }
            }
            .task {
                do {
                    let p = try await ShyniApi.shared.fetchMusicTags()
                    payload = p
                    selectedTags = Set(p.selectedTagIds)
                    selectedTrends = Set(p.selectedTrendIds)
                } catch {
                    errorMsg = AppErrors.friendly(error)
                }
                loading = false
            }
        }
    }

    private func chipGrid(items: [ShyniApi.TagOption], selected: Binding<Set<String>>, maxCount: Int) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(items) { item in
                let isOn = selected.wrappedValue.contains(item.id)
                Button {
                    Haptics.selection()
                    if isOn {
                        selected.wrappedValue.remove(item.id)
                    } else if selected.wrappedValue.count < maxCount {
                        selected.wrappedValue.insert(item.id)
                    } else {
                        ToastCenter.shared.show("최대 \(maxCount)개까지 선택할 수 있습니다")
                    }
                } label: {
                    Text(item.label)
                        .font(.system(size: 15, weight: isOn ? .bold : .medium))
                        .foregroundStyle(isOn ? ShyniTheme.onAccent : ShyniTheme.text)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(isOn ? ShyniTheme.accent : ShyniTheme.card, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func save() async {
        saving = true
        do {
            try await ShyniApi.shared.setMusicTags(tagIds: Array(selectedTags), trendIds: Array(selectedTrends))
            PrefsStore.shared.bumpDataRevision()
            ToastCenter.shared.show("태그 재생목록을 저장했습니다")
            dismiss()
        } catch {
            ToastCenter.shared.show(AppErrors.friendly(error), isError: true)
        }
        saving = false
    }

    private func clearTags() async {
        saving = true
        do {
            try await ShyniApi.shared.deleteMusicTags()
            selectedTags.removeAll()
            selectedTrends.removeAll()
            PrefsStore.shared.bumpDataRevision()
            ToastCenter.shared.show("태그를 해제했습니다")
            dismiss()
        } catch {
            ToastCenter.shared.show(AppErrors.friendly(error), isError: true)
        }
        saving = false
    }
}

/// Matches desktop Shyni "위치 편집" dialog using PUT /music-playlists/order.
struct PlaylistOrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Playlist]
    @State private var saving = false

    init(playlists: [Playlist]) {
        _items = State(initialValue: playlists)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("오른쪽 ≡ 손잡이를 끌어 재생목록 순서를 바꿀 수 있습니다.")
                        .font(.system(size: 14.5))
                        .foregroundStyle(ShyniTheme.text2)
                        .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(items) { pl in
                        HStack(spacing: 12) {
                            ShyniArtworkView(urlString: pl.coverUrl, title: pl.name, cornerRadius: 8)
                                .frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pl.name)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.text)
                                    .lineLimit(1)
                                Text(pl.isSystem ? "시스템" : "\(pl.trackCount ?? 0)곡")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(ShyniTheme.text2)
                            }
                        }
                    }
                    .onMove { from, to in
                        items.move(fromOffsets: from, toOffset: to)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(ShyniTheme.bg)
            .navigationTitle("위치 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        Task { await save() }
                    }
                    .disabled(saving)
                    .fontWeight(.bold)
                }
            }
        }
    }

    private func save() async {
        saving = true
        do {
            try await ShyniApi.shared.reorderPlaylists(items)
            PrefsStore.shared.bumpDataRevision()
            ToastCenter.shared.show("재생목록 순서를 저장했습니다")
            dismiss()
        } catch {
            ToastCenter.shared.show(AppErrors.friendly(error), isError: true)
        }
        saving = false
    }
}
