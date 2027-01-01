import SwiftUI

struct SettingsView: View {
    @State private var prefs = PrefsStore.shared
    @State private var editingIndex: Int? = nil
    @State private var showEditor = false
    @State private var draftName = ""
    @State private var draftUrl = ""
    @State private var draftUser = ""
    @State private var draftPass = ""
    @State private var testStatus: String? = nil
    @State private var testing = false
    @State private var showCrashLog = false
    @State private var crashText = ""
    @State private var waveformStatus = ""
    @State private var streamCacheUsedBytes: Int64 = 0
    @State private var streamCacheStatus = ""

    private let bitrates = [0, 320, 256, 192, 128]
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.7m"
    }

    var body: some View {
        Form {
            // 1. 서버
            Section {
                ForEach(Array(prefs.servers.enumerated()), id: \.offset) { idx, srv in
                    HStack {
                        Button {
                            Task {
                                prefs.switchServer(to: idx)
                                await ShyniApi.shared.resetSession()
                                ToastCenter.shared.show("서버를 전환했습니다")
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: idx == prefs.activeServerIndex ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(idx == prefs.activeServerIndex ? ShyniTheme.accent : ShyniTheme.text2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(srv.name).font(.system(size: 16.5, weight: .semibold)).foregroundStyle(ShyniTheme.text)
                                    Text("\(srv.url) · \(srv.username)").font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2).lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button {
                            editingIndex = idx
                            draftName = srv.name
                            draftUrl = srv.url
                            draftUser = srv.username
                            draftPass = srv.password
                            testStatus = nil
                            showEditor = true
                        } label: {
                            Image(systemName: "pencil")
                                .foregroundStyle(ShyniTheme.text2)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(srv.name) 서버 편집")
                        .buttonStyle(.plain)
                    }
                }
                Button {
                    editingIndex = nil
                    draftName = ""
                    draftUrl = ""
                    draftUser = ""
                    draftPass = ""
                    testStatus = nil
                    showEditor = true
                } label: {
                    Label("서버 추가", systemImage: "plus.circle.fill")
                        .foregroundStyle(ShyniTheme.accent)
                }
            } header: {
                Label("서버", systemImage: "server.rack")
            }

            // 2. WiFi 비트레이트
            Section {
                Picker("WiFi 재생 비트레이트", selection: $prefs.bitrateWifi) {
                    ForEach(bitrates, id: \.self) { br in
                        Text(br == 0 ? "원본" : "\(br) kbps").tag(br)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Label("WiFi 재생 비트레이트", systemImage: "wifi")
            }

            // 3. 모바일 데이터 비트레이트
            Section {
                Picker("모바일 데이터 재생 비트레이트", selection: $prefs.bitrateMobile) {
                    ForEach(bitrates, id: \.self) { br in
                        Text(br == 0 ? "원본" : "\(br) kbps").tag(br)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Label("모바일 데이터 재생 비트레이트", systemImage: "antenna.radiowaves.left.and.right")
            }

            // 4. 홈
            Section {
                NavigationLink("레이아웃") {
                    HomeLayoutView()
                }
                Toggle("최근 추가된 앨범에 라이브러리별 탐색 적용", isOn: $prefs.recentAlbumsPerLibrary)
                    .tint(ShyniTheme.accent)
                if prefs.recentAlbumsPerLibrary {
                    NavigationLink("라이브러리 선택") {
                        RecentAlbumLibrariesView()
                    }
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("이미지 캐시 비우기")
                        Text("홈 화면의 재생목록 및 믹스와 차트를 포함하여 앨범 이미지 캐시를 비웁니다.")
                            .font(.system(size: 13)).foregroundStyle(ShyniTheme.text2)
                    }
                    Spacer()
                    Button("비우기") {
                        ArtworkCache.shared.clearAll()
                        HomeSnapshotStore.clear()
                        ToastCenter.shared.show("이미지 캐시를 비웠습니다")
                    }
                    .foregroundStyle(ShyniTheme.accent)
                }
            } header: {
                Label("홈", systemImage: "house")
            }

            // 5. 라이브러리 새로고침
            Section {
                Picker("새로고침 방식", selection: $prefs.libraryRefreshSerial) {
                    Text("병렬 탐색").tag(false)
                    Text("순차 탐색").tag(true)
                }
                .pickerStyle(.segmented)
                Text("서버 성능에 맞춰 사용하세요.")
                    .font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
            } header: {
                Label("라이브러리 새로고침", systemImage: "square.stack")
            }

            // 6. 연관곡 라디오
            Section {
                Toggle("대기열이 한곡만 남을 경우 연관곡으로 자동 연장", isOn: $prefs.radioAutoExtend)
                    .tint(ShyniTheme.accent)
                if prefs.radioAutoExtend {
                    Picker("연관곡 생성 기준", selection: $prefs.radioBasisQueue) {
                        Text("마지막 재생곡").tag(false)
                        Text("대기열 재생곡 모두").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Text("연관곡은 마지막 곡이 재생될 때 생성합니다.")
                    .font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
            } header: {
                Label("연관곡 라디오", systemImage: "dot.radiowaves.left.and.right")
            }

            // 7. 검색 세부 옵션
            Section {
                Toggle("확장 검색", isOn: Binding(
                    get: { prefs.searchExpand() },
                    set: { prefs.setSearchExpand($0) }
                ))
                .tint(ShyniTheme.accent)
                Text("해당 가수의 인기곡/추천곡을 우선 배치")
                    .font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
            } header: {
                Label("검색에 세부 옵션 허용", systemImage: "magnifyingglass")
            }

            // 8. 테마 (스타일 프리셋 + 화면 모드)
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("화면 모드", selection: $prefs.themeMode) {
                        Text("다크").tag("dark")
                        Text("라이트").tag("light")
                        Text("시스템 설정").tag("system")
                    }
                    .pickerStyle(.segmented)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(AppThemePreset.allCases) { preset in
                            ThemePresetCard(
                                preset: preset,
                                isSelected: prefs.themePreset == preset.rawValue
                            ) {
                                Haptics.selection()
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    prefs.themePreset = preset.rawValue
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Label("테마", systemImage: "paintpalette.fill")
            }

            // 8.5. 가사 표시 설정
            Section {
                Picker("가사 표시 방식", selection: $prefs.lyricsStaticMode) {
                    Text("흐르는 싱크 가사").tag(false)
                    Text("일반 가사 고정").tag(true)
                }
                .pickerStyle(.segmented)

                Toggle("한국어 번역 기본 표시", isOn: $prefs.lyricsTranslateOn)
                    .tint(ShyniTheme.accent)

                Text(prefs.lyricsStaticMode
                     ? "싱크가 있는 곡도 전체 가사를 움직이지 않고 고정으로 보여줍니다."
                     : "싱크 가사가 없는 곡은 무료 LRCLIB DB에서 자동으로 찾아 기기 캐시에만 저장합니다. (서버 원본 변경 없음)")
                    .font(.system(size: 13.5))
                    .foregroundStyle(ShyniTheme.text2)
            } header: {
                Label("가사", systemImage: "quote.bubble")
            }

            // 8.6. 스트림 캐시 관리
            Section {
                Toggle("즉시 스트리밍 (빠른 시작)", isOn: $prefs.progressiveStreamingEnabled)
                    .tint(ShyniTheme.accent)

                HStack {
                    Text("현재 사용량")
                    Spacer()
                    Text("\(formatBytes(streamCacheUsedBytes)) / \(prefs.streamCacheLimitMb >= 1024 ? "\(prefs.streamCacheLimitMb / 1024) GB" : "\(prefs.streamCacheLimitMb) MB")")
                        .font(.system(size: 14.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ShyniTheme.accent)
                }

                Picker("캐시 최대 용량", selection: $prefs.streamCacheLimitMb) {
                    Text("250MB").tag(250)
                    Text("500MB").tag(500)
                    Text("1GB").tag(1024)
                    Text("2GB").tag(2048)
                }
                .pickerStyle(.segmented)
                .onChange(of: prefs.streamCacheLimitMb) { _, _ in
                    PlaybackManager.pruneStreamCache()
                    refreshStreamCacheUsage()
                }

                HStack {
                    Button("스트림 캐시 비우기") {
                        let freed = PlaybackManager.clearStreamCache()
                        streamCacheUsedBytes = 0
                        streamCacheStatus = freed > 0 ? "\(formatBytes(freed)) 정리됨" : "비어 있습니다"
                    }
                    .foregroundStyle(ShyniTheme.error)
                    Spacer()
                    if !streamCacheStatus.isEmpty {
                        Text(streamCacheStatus)
                            .font(.system(size: 13.5))
                            .foregroundStyle(ShyniTheme.text2)
                    }
                }
            } header: {
                Label("스트림 캐시", systemImage: "internaldrive")
            } footer: {
                Text("즉시 스트리밍을 켜면 캐시에 없는 곡도 앞부분부터 바로 재생합니다(EQ가 켜져 있거나 이미 캐시된 곡·미리 받아둔 다음 곡은 AVAudioEngine으로 재생). 문제가 있으면 끄고 기존 방식으로 바로 되돌릴 수 있습니다.")
                    .font(.system(size: 13))
            }

            // 9. 오류 기록
            Section {
                Button("최근 오류 보기") {
                    if let log = CrashLog.read() {
                        crashText = log
                        showCrashLog = true
                    } else {
                        ToastCenter.shared.show("기록된 오류가 없습니다")
                    }
                }
            } header: {
                Label("오류 기록", systemImage: "exclamationmark.triangle")
            }

            // 10. 실험적 기능 (Waveform + Live Preview)
            Section {
                Text("곡을 128구간으로 나눠 RMS 평균 음량으로 파형을 그립니다. 분석시 배터리를 조금 더 소모합니다.")
                    .font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
                Toggle("기기 분석 허용", isOn: $prefs.deviceWaveformEnabled)
                    .tint(ShyniTheme.accent)
                Toggle("실시간 파형 수집 허용", isOn: Binding(
                    get: { prefs.realtimeWaveformEnabled },
                    set: { on in
                        prefs.realtimeWaveformEnabled = on
                        if on { prefs.deviceWaveformEnabled = true }
                    }
                ))
                .tint(ShyniTheme.accent)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("파형 높이 배율")
                        Spacer()
                        Text(String(format: "%.1fx", prefs.waveformExponent))
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundStyle(ShyniTheme.accent)
                    }
                    Slider(value: $prefs.waveformExponent, in: 0.7...2.0, step: 0.1)
                        .tint(ShyniTheme.accent)
                    WaveformPreviewView(exponent: prefs.waveformExponent)
                        .frame(height: 64)
                }
                .padding(.vertical, 4)

                HStack {
                    Button("파형 캐시 지우기") {
                        DeviceWaveformStore.shared.clearAll()
                        waveformStatus = "파형 캐시를 지웠습니다"
                    }
                    .foregroundStyle(ShyniTheme.error)
                    Spacer()
                    if !waveformStatus.isEmpty {
                        Text(waveformStatus).font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
                    }
                }
            } header: {
                Label("실험적 기능", systemImage: "flask")
            }

            // Footer
            Section {
                Text("Shyniamp iOS \(appVersion)")
                    .font(.system(size: 14))
                    .foregroundStyle(ShyniTheme.text2)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
            }

            Section {
                ShyniBottomSpacer(extra: 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
        }
        .scrollContentBackground(.hidden)
        .background(ShyniTheme.bg)
        .navigationTitle("설정")
        .sheet(isPresented: $showEditor) {
            serverEditorSheet
        }
        .alert("최근 오류 기록", isPresented: $showCrashLog) {
            Button("지우기", role: .destructive) {
                CrashLog.clear()
                ToastCenter.shared.show("오류 기록을 지웠습니다")
            }
            Button("닫기", role: .cancel) {}
        } message: {
            Text(crashText)
        }
        .onAppear {
            refreshStreamCacheUsage()
        }
    }

    private func refreshStreamCacheUsage() {
        DispatchQueue.global(qos: .utility).async {
            let bytes = PlaybackManager.streamCacheBytes()
            DispatchQueue.main.async {
                streamCacheUsedBytes = bytes
            }
        }
    }

    private var serverEditorSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("예: 집 서버", text: $draftName)
                    TextField("https://shyni-server", text: $draftUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("아이디", text: $draftUser)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("비밀번호", text: $draftPass)
                    if draftUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://") {
                        Label("http:// 연결은 비밀번호가 암호화되지 않아 HTTPS 사용을 권장합니다.", systemImage: "exclamationmark.shield")
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("서버 정보")
                }

                Section {
                    Button {
                        Task { await runLoginTest() }
                    } label: {
                        HStack {
                            Text(testing ? "로그인 테스트 중…" : "로그인 테스트")
                            Spacer()
                            if testing { ProgressView().tint(ShyniTheme.accent) }
                        }
                    }
                    .disabled(testing)

                    if let status = testStatus {
                        Text(status)
                            .font(.system(size: 14.5))
                            .foregroundStyle(status.contains("실패") ? ShyniTheme.error : ShyniTheme.accent)
                    }
                }

                if let idx = editingIndex {
                    Section {
                        Button("이 서버 삭제", role: .destructive) {
                            prefs.removeServer(at: idx)
                            Task { await ShyniApi.shared.resetSession() }
                            ToastCenter.shared.show("삭제했습니다")
                            showEditor = false
                        }
                    }
                }
            }
            .navigationTitle(editingIndex == nil ? "서버 추가" : "서버 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { showEditor = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        let name = draftName.trimmingCharacters(in: .whitespaces).isEmpty ? "서버" : draftName.trimmingCharacters(in: .whitespaces)
                        let prof = ServerProfile(name: name, url: draftUrl, username: draftUser, password: draftPass)
                        if let idx = editingIndex {
                            prefs.updateServer(at: idx, with: prof)
                        } else {
                            prefs.addServer(prof)
                        }
                        Task { await ShyniApi.shared.resetSession() }
                        ToastCenter.shared.show("저장했습니다")
                        showEditor = false
                    }
                    .disabled(draftUrl.trimmingCharacters(in: .whitespaces).isEmpty || draftUser.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func runLoginTest() async {
        testing = true
        testStatus = nil
        let prof = ServerProfile(name: draftName, url: draftUrl, username: draftUser, password: draftPass)
        do {
            let totp = try await ShyniApi.shared.testLogin(profile: prof)
            testStatus = totp.map { "로그인 성공 (\($0))" } ?? "로그인 성공"
        } catch {
            testStatus = "로그인 실패: \(AppErrors.friendly(error))"
        }
        testing = false
    }
}

/// Live waveform exponent preview matching WaveformExampleView.java
private struct WaveformPreviewView: View {
    let exponent: Float
    private let sampleValues: [Float] = [
        0.15, 0.28, 0.42, 0.35, 0.58, 0.72, 0.61, 0.85, 0.92, 0.68, 0.45, 0.52,
        0.78, 0.88, 0.95, 0.74, 0.49, 0.38, 0.62, 0.79, 0.66, 0.41, 0.33, 0.55,
        0.81, 0.90, 0.72, 0.59, 0.44, 0.68, 0.83, 0.77, 0.53, 0.39, 0.61, 0.75,
        0.86, 0.64, 0.48, 0.58, 0.70, 0.52, 0.36, 0.44, 0.32, 0.26, 0.19, 0.14
    ]

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ShyniTheme.surface)
            GeometryReader { geo in
                let midY = geo.size.height * 0.42
                HStack(spacing: 2) {
                    ForEach(Array(sampleValues.enumerated()), id: \.offset) { _, s in
                        let halfH = max(0.75, CGFloat(pow(s, exponent)) * 18)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(ShyniTheme.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: halfH * 2)
                    }
                }
                .position(x: geo.size.width / 2, y: midY)
            }
            Text(String(format: "예시 파형 (%.1fx)", exponent))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        }
    }
}

/// Visual miniature app swatch card for picking iconic music-player theme styles.
private struct ThemePresetCard: View {
    let preset: AppThemePreset
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let pal = preset.palette
        let isDark = colorScheme == .dark
        let bg = Color(hex: isDark ? pal.bgDark : pal.bgLight)
        let card = Color(hex: isDark ? pal.cardDark : pal.cardLight)
        let accent = Color(hex: isDark ? pal.accentDark : pal.accentLight)
        let txt = Color(hex: isDark ? pal.textDark : pal.textLight)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                // Mini app preview swatch
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(bg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )

                    VStack(spacing: 5) {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(accent)
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(txt.opacity(0.85))
                                    .frame(height: 5)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(txt.opacity(0.32))
                                    .frame(width: 44, height: 4)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 8)

                        Spacer(minLength: 0)

                        // Mini floating player bar
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(accent)
                                .frame(width: 34, height: 3)
                            Spacer()
                            Circle()
                                .fill(accent)
                                .frame(width: 8, height: 8)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                }
                .frame(height: 62)

                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(preset.displayName)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(ShyniTheme.text)
                            .lineLimit(1)
                        Text(preset.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(ShyniTheme.text2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18.5))
                        .foregroundStyle(isSelected ? accent : ShyniTheme.text2.opacity(0.45))
                }
            }
            .padding(9)
            .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? accent : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }
}

