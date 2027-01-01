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
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("주소 지우기")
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
                    Section {
                        ForEach(res.excludedRows) { row in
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
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("제외된 곡 (\(res.excludedRows.count)곡)")
                    } footer: {
                        Text("주소로 가져온 재생목록은 서버 정책상 수동 곡 추가가 제한되어 제외 사유만 확인할 수 있습니다.")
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
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isImporting)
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
            .onDisappear {
                pollTask?.cancel()
            }
            .task {
                // Recover any active background import job on open
                if let active = await ShyniApi.shared.recoverPlaylistImportJob() {
                    beginPolling(initial: active)
                }
            }
        }
    }

    private func startImport() async {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isImporting = true
        isError = false
        isSuccess = false
        lastResult = nil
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
