import Foundation

/// Exact Swift port of com.jassmusic.shyniamp.data.ShyniApi.
actor ShyniApi {
    static let shared = ShyniApi()

    // MARK: Sessions
    private let session: URLSession
    private let settingsSession: URLSession
    private let searchSession: URLSession
    private let streamSession: URLSession
    private let downloadSession: URLSession

    // MARK: Auth state
    private var token: String = ""
    private var tokenOwnerKey: String = ""
    private var fedTokens: [String: (token: String, expiresAtMs: Int64, scope: String)] = [:]
    private var inFlightLogin: Task<String, Error>?

    // MARK: Caches
    private var homeCache: (owner: String, ts: TimeInterval, value: HomeSectionsResult)?
    private var formatCache: [String: (ts: TimeInterval, value: FormatParts?)] = [:]
    private var artistInfoCache: [String: (ts: TimeInterval, value: ArtistInfo)] = [:]
    private var albumDetailCache: [String: (ts: TimeInterval, value: AlbumDetail)] = [:]
    private var albumTracksCache: [String: (ts: TimeInterval, value: [Track])] = [:]
    private var albumsCache: [String: (ts: TimeInterval, value: [Album])] = [:]
    private var artistsCache: [String: (ts: TimeInterval, value: [Artist])] = [:]
    private var librariesCache: (owner: String, ts: TimeInterval, value: [Library])?

    private static let arrayKeys = ["items", "results", "tracks", "albums", "artists"]
    private static let arrayKeysExtra = ["libraries", "data", "library_views", "views"]
    private static let detailTTL: TimeInterval = 600
    private static let nodeTTL: TimeInterval = 60
    private static let negativeFormatTTL: TimeInterval = 30
    private static let settledFormatTTL: TimeInterval = 600

    /// UI hook for prompting 6-digit TOTP 2FA code (wired in MainTabView).
    var totpPrompter: (@MainActor (_ message: String, _ subMessage: String) async -> String?)?

    func setTotpPrompter(_ prompter: (@MainActor (_ message: String, _ subMessage: String) async -> String?)?) {
        self.totpPrompter = prompter
    }

    private init() {
        func makeSession(connect: TimeInterval, resource: TimeInterval) -> URLSession {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = connect
            cfg.timeoutIntervalForResource = resource
            cfg.httpMaximumConnectionsPerHost = 8
            return URLSession(configuration: cfg)
        }
        session = makeSession(connect: 20, resource: 150)
        settingsSession = makeSession(connect: 10, resource: 30)
        searchSession = makeSession(connect: 10, resource: 45)
        streamSession = makeSession(connect: 15, resource: 120)
        downloadSession = makeSession(connect: 30, resource: 600)
    }

    // MARK: Base URL & Normalization (nonisolated helpers)

    nonisolated static var baseURL: String {
        PrefsStore.shared.serverUrl
    }

    nonisolated static func absoluteFor(originBase: String?, url: String?) -> String? {
        guard var raw = url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw.lowercased() != "null" else { return nil }
        if raw.hasSuffix("/dims/resize/Q_80,0") {
            raw = String(raw.dropLast("/dims/resize/Q_80,0".count))
        }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return upscaleGenieArt(raw)
        }
        let base = (originBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).flatMap { $0.isEmpty ? nil : $0 } ?? baseURL
        guard !base.isEmpty else { return raw }
        if raw.hasPrefix("/") {
            return upscaleGenieArt(base + raw)
        }
        return upscaleGenieArt(base + "/" + raw)
    }

    nonisolated static func upscaleGenieArt(_ url: String) -> String {
        guard let comps = URLComponents(string: url),
              let host = comps.host?.lowercased(),
              host == "genie.co.kr" || host.hasSuffix(".genie.co.kr") else { return url }
        return url.replacingOccurrences(of: "140x140", with: "600x600")
    }

    nonisolated static func originalGenieArt(_ url: String) -> String {
        guard let comps = URLComponents(string: url),
              let host = comps.host?.lowercased(),
              host == "genie.co.kr" || host.hasSuffix(".genie.co.kr") else { return url }
        return url.replacingOccurrences(of: "600x600", with: "140x140")
    }

    nonisolated static func isCredentialOrigin(_ urlString: String) -> Bool {
        guard let target = URL(string: urlString),
              let base = URL(string: baseURL),
              let th = target.host?.lowercased(),
              let bh = base.host?.lowercased() else { return false }
        let tp = target.port ?? (target.scheme == "https" ? 443 : 80)
        let bp = base.port ?? (base.scheme == "https" ? 443 : 80)
        return target.scheme?.lowercased() == base.scheme?.lowercased() && th == bh && tp == bp
    }

    // MARK: Format Label Composition (exact port of composeFormat & composeTranscodeLabel)

    nonisolated static func khzString(_ rateHz: Int) -> String {
        let khz = Double(rateHz) / 1000.0
        if khz.rounded() == khz {
            return String(Int(khz))
        }
        return String(format: "%.1f", khz)
    }

    nonisolated static func composeFormat(codec: String?, rateHz: Int?, bits: Int?, bitrateKbps: Int?) -> String {
        var head = ""
        if let c = codec?.trimmingCharacters(in: .whitespaces), !c.isEmpty, c.lowercased() != "null" {
            head = c.uppercased()
        }
        var parts: [String] = []
        if let r = rateHz, r > 0 {
            parts.append("\(khzString(r))kHz")
        }
        if let b = bits, b > 0 {
            parts.append("\(b)bit")
        } else if let br = bitrateKbps, br > 0 {
            parts.append("\(br)kbps")
        }
        if !parts.isEmpty {
            let tail = parts.joined(separator: " / ")
            return head.isEmpty ? tail : "\(head) · \(tail)"
        }
        return head
    }

    nonisolated static func composeTranscodeLabel(bitrateKbps: Int, rateHz: Int?, outCodec: String?) -> String {
        var head = ""
        if let c = outCodec?.trimmingCharacters(in: .whitespaces), !c.isEmpty, c.lowercased() != "null" {
            head = c.uppercased()
        }
        var parts: [String] = []
        if let r = rateHz, r > 0 {
            parts.append("\(khzString(r))kHz")
        }
        parts.append("\(bitrateKbps)kbps")
        let tail = parts.joined(separator: " / ")
        return head.isEmpty ? tail : "\(head) · \(tail)"
    }

    // MARK: Session Reset / Invalidation

    func resetSession() {
        token = ""
        tokenOwnerKey = ""
        fedTokens.removeAll()
        homeCache = nil
        formatCache.removeAll()
        artistInfoCache.removeAll()
        albumDetailCache.removeAll()
        albumTracksCache.removeAll()
        albumsCache.removeAll()
        artistsCache.removeAll()
        librariesCache = nil
    }

    func invalidateHomeCache() {
        homeCache = nil
    }

    // MARK: Authentication & 2FA TOTP

    func ensureToken() async throws -> String {
        let owner = PrefsStore.shared.currentOwnerKey ?? ""
        if !token.isEmpty && tokenOwnerKey == owner {
            return token
        }
        return try await login()
    }

    func currentToken() -> String {
        let owner = PrefsStore.shared.currentOwnerKey ?? ""
        return tokenOwnerKey == owner ? token : ""
    }

    func login(clearRecordOnRefusal: Bool = false) async throws -> String {
        let base = PrefsStore.shared.serverUrl
        let user = PrefsStore.shared.username
        let pass = PrefsStore.shared.password
        guard !base.isEmpty, !user.isEmpty else {
            throw ApiException("설정 탭에서 샤이니 서버를 먼저 등록해 주세요.")
        }
        if let running = inFlightLogin {
            return try await running.value
        }
        let task = Task<String, Error> {
            try await performLogin(url: base, username: user, password: pass, clearRecordOnRefusal: clearRecordOnRefusal)
        }
        inFlightLogin = task
        defer { inFlightLogin = nil }
        let tok = try await task.value
        self.token = tok
        self.tokenOwnerKey = "\(base.lowercased())\n\(user)"
        return tok
    }

    func testLogin(profile: ServerProfile) async throws -> String? {
        let base = profile.trimmedURL
        let user = profile.username.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty, !user.isEmpty else {
            throw ApiException("서버 주소와 계정을 입력해 주세요.")
        }
        let tok = try await performLogin(url: base, username: user, password: profile.password, clearRecordOnRefusal: false)
        // Check /auth/me for totp_enabled
        if let req = makeRequest(url: "\(base)/auth/me", method: "GET", token: tok) {
            if let (data, resp) = try? await settingsSession.data(for: req),
               let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let enabled = json["totp_enabled"] as? Bool {
                return enabled ? "2단계 인증(TOTP) 활성화됨" : "2단계 인증 미사용"
            }
        }
        return nil
    }

    private func performLogin(url base: String, username: String, password: String, clearRecordOnRefusal: Bool) async throws -> String {
        let loginURL = "\(base)/auth/login"
        let body: [String: Any] = [
            "username": username,
            "password": password,
            "device_name": PrefsStore.shared.deviceName,
            "app_name": "shyniamp"
        ]
        guard let req = makeRequest(url: loginURL, method: "POST", token: nil, body: body) else {
            throw ApiException("서버 주소가 올바르지 않습니다.")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ApiException("서버 응답이 올바르지 않습니다.")
        }
        if !(200..<300).contains(http.statusCode) {
            if clearRecordOnRefusal && [400, 401, 403].contains(http.statusCode) {
                PrefsStore.shared.clearLoginSuccess(url: base, user: username)
            }
            throw parseError(data: data, status: http.statusCode, path: "/auth/login")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ApiException("로그인 응답을 해석할 수 없습니다.")
        }
        if let tok = Self.firstString(json, ["token", "access_token"]), !tok.isEmpty {
            PrefsStore.shared.recordLoginSuccess(url: base, user: username)
            return tok
        }
        if let challenge = json["challenge_token"] as? String, !challenge.isEmpty {
            var message = "인증 앱의 6자리 인증번호를 입력해 주세요."
            for _ in 0..<3 {
                guard let prompter = self.totpPrompter else {
                    throw ApiException("2단계 인증이 필요합니다.")
                }
                let code = await prompter(message, "한 번 입력하면 이 기기는 30일 동안 인증번호 없이 로그인됩니다.")
                guard let code = code?.trimmingCharacters(in: .whitespaces), !code.isEmpty else {
                    throw ApiException("2단계 인증이 취소되었습니다.")
                }
                do {
                    let tok = try await submitTotp(base: base, challengeToken: challenge, code: code)
                    PrefsStore.shared.recordLoginSuccess(url: base, user: username)
                    PrefsStore.shared.recordTotpTrusted(url: base, user: username)
                    return tok
                } catch is TotpWrongCodeException {
                    message = "인증번호가 올바르지 않습니다. 다시 입력해 주세요."
                }
            }
            throw ApiException("2단계 인증 횟수를 초과했습니다.")
        }
        throw ApiException("로그인 토큰을 받지 못했습니다.")
    }

    private func submitTotp(base: String, challengeToken: String, code: String) async throws -> String {
        let body: [String: Any] = [
            "challenge_token": challengeToken,
            "code": code,
            "trust_device": true
        ]
        guard let req = makeRequest(url: "\(base)/auth/login/totp", method: "POST", token: nil, body: body) else {
            throw ApiException("서버 주소가 올바르지 않습니다.")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ApiException("서버 응답이 올바르지 않습니다.")
        }
        if http.statusCode == 400 {
            throw TotpWrongCodeException()
        }
        if !(200..<300).contains(http.statusCode) {
            throw parseError(data: data, status: http.statusCode, path: "/auth/login/totp")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tok = Self.firstString(json, ["token", "access_token"]), !tok.isEmpty else {
            throw ApiException("2단계 인증 응답이 올바르지 않습니다.")
        }
        return tok
    }

    // MARK: Federated Browse Tokens

    func fedBrowseToken(for ref: LibRef, force: Bool = false) async throws -> String {
        guard let serverId = ref.remoteServerId else {
            return try await ensureToken()
        }
        let key = "\(serverId):\(ref.lib)"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !force, let cached = fedTokens[key], cached.expiresAtMs - 60_000 > nowMs {
            return cached.token
        }
        let path = "/federation/servers/\(serverId)/browse-token?library_id=\(ref.lib)"
        let data = try await call(path: path, method: "POST", client: session)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tok = Self.firstString(json, ["token", "browse_token", "access_token"]), !tok.isEmpty else {
            throw ApiException("원격 서버 토큰을 받지 못했습니다.")
        }
        let scope = json["scope"] as? String ?? ""
        var expiresAtMs: Int64 = nowMs + 39_600_000 // 11h default
        if let expIn = Self.doubleValue(json["expires_in"]) {
            expiresAtMs = nowMs + min(Int64(expIn * 1000), 43_200_000)
        } else if let expAt = Self.doubleValue(json["expires_at"]) {
            expiresAtMs = min(Int64(expAt * (expAt < 10_000_000_000 ? 1000 : 1)), nowMs + 43_200_000)
        }
        fedTokens[key] = (tok, expiresAtMs, scope)
        return tok
    }

    func browseTokenForURL(_ urlString: String) async -> String? {
        if Self.isCredentialOrigin(urlString) {
            return try? await ensureToken()
        }
        // Check if URL matches any cached federated library peer base
        if let libs = librariesCache?.value {
            for lib in libs where lib.isRemote {
                if let pBase = lib.baseUrl, urlString.hasPrefix(pBase) {
                    return try? await fedBrowseToken(for: lib.ref)
                }
            }
        }
        return nil
    }

    func streamHeaders(for ref: LibRef) async throws -> [String: String] {
        let tok = ref.isRemote ? try await fedBrowseToken(for: ref) : try await ensureToken()
        return [
            "Authorization": "Bearer \(tok)",
            "X-Device-Id": PrefsStore.shared.deviceId
        ]
    }

    // MARK: Request Helpers

    private func makeRequest(url: String, method: String, token: String?, body: Any? = nil) -> URLRequest? {
        guard let parsed = URL(string: url) else { return nil }
        var req = URLRequest(url: parsed)
        req.httpMethod = method
        req.setValue(PrefsStore.shared.deviceId, forHTTPHeaderField: "X-Device-Id")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func call(path: String, method: String = "GET", body: Any? = nil, client: URLSession? = nil, retryAuth: Bool = true) async throws -> Data {
        let base = PrefsStore.shared.serverUrl
        guard !base.isEmpty else { throw ApiException("설정 탭에서 샤이니 서버를 먼저 등록해 주세요.") }
        let tok = try await ensureToken()
        let url = path.hasPrefix("http") ? path : "\(base)\(path)"
        guard let req = makeRequest(url: url, method: method, token: tok, body: body) else {
            throw ApiException("요청 주소가 올바르지 않습니다: \(path)")
        }
        let s = client ?? session
        let (data, resp) = try await s.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ApiException("서버 응답이 올바르지 않습니다.")
        }
        if http.statusCode == 401 && retryAuth {
            self.token = ""
            _ = try await login()
            return try await call(path: path, method: method, body: body, client: client, retryAuth: false)
        }
        if !(200..<300).contains(http.statusCode) {
            throw parseError(data: data, status: http.statusCode, path: path)
        }
        return data
    }

    private func callFor(ref: LibRef, path: String, method: String = "GET", body: Any? = nil, client: URLSession? = nil, retryAuth: Bool = true) async throws -> Data {
        if !ref.isRemote {
            return try await call(path: path, method: method, body: body, client: client, retryAuth: retryAuth)
        }
        let pBase = try await peerBase(for: ref)
        let tok = try await fedBrowseToken(for: ref, force: !retryAuth)
        let url = "\(pBase)\(path)"
        guard let req = makeRequest(url: url, method: method, token: tok, body: body) else {
            throw ApiException("원격 서버 주소가 올바르지 않습니다.")
        }
        let s = client ?? session
        let (data, resp) = try await s.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ApiException("원격 서버 응답이 올바르지 않습니다.")
        }
        if http.statusCode == 401 && retryAuth {
            return try await callFor(ref: ref, path: path, method: method, body: body, client: client, retryAuth: false)
        }
        if !(200..<300).contains(http.statusCode) {
            throw parseError(data: data, status: http.statusCode, path: path)
        }
        return data
    }

    private func peerBase(for ref: LibRef) async throws -> String {
        if let b = ref.baseUrl?.trimmingCharacters(in: CharacterSet(charactersIn: "/")), !b.isEmpty {
            return b
        }
        let libs = try await fetchLibraries()
        if let match = libs.first(where: { $0.remoteServerId == ref.remoteServerId && $0.baseUrl?.isEmpty == false }),
           let b = match.baseUrl?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) {
            return b
        }
        return PrefsStore.shared.serverUrl
    }

    private func parseError(data: Data, status: Int, path: String) -> ApiException {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = json["detail"] as? String, !detail.isEmpty {
            return ApiException(detail, statusCode: status)
        }
        return ApiException("요청 실패 (HTTP \(status)): \(path)", statusCode: status)
    }

    // MARK: Libraries & Federation

    func fetchLibraries(force: Bool = false) async throws -> [Library] {
        let owner = PrefsStore.shared.currentOwnerKey ?? ""
        if !force, let c = librariesCache, c.owner == owner, Date().timeIntervalSince1970 - c.ts < Self.nodeTTL {
            return c.value
        }
        // Prefer federated endpoint; fall back to /libraries
        if let fed = try? await fetchFederatedLibraries(allowRetry: true), !fed.isEmpty {
            librariesCache = (owner, Date().timeIntervalSince1970, fed)
            return fed
        }
        let data = try await call(path: "/libraries")
        let items = Self.extractList(from: data)
        let local = items.compactMap { dict -> Library? in
            guard let id = Self.intValue(dict["id"]) else { return nil }
            let name = Self.firstString(dict, ["name", "title"]) ?? "라이브러리 \(id)"
            let type = dict["type"] as? String ?? "music"
            return Library(id: id, name: name, type: type)
        }.filter(\.isMusic)
        librariesCache = (owner, Date().timeIntervalSince1970, local)
        return local
    }

    private func fetchFederatedLibraries(allowRetry: Bool) async throws -> [Library] {
        let data = try await call(path: "/libraries/federated")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["servers"] as? [[String: Any]] else {
            return []
        }
        if allowRetry && (root["refreshing"] as? Bool == true) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            return try await fetchFederatedLibraries(allowRetry: false)
        }
        var result: [Library] = []
        for srv in servers {
            let isRemote = srv["remote"] as? Bool ?? false
            let rsid = isRemote ? Self.intValue(srv["server_id"]) : nil
            let sName = Self.firstString(srv, ["server_name", "name"])
            let baseUrl = (srv["base_url"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let reachable = srv["reachable"] as? Bool ?? true
            guard let libs = srv["libraries"] as? [[String: Any]] else { continue }
            for dict in libs {
                guard let id = Self.intValue(dict["id"]) else { continue }
                let name = Self.firstString(dict, ["name", "title"]) ?? "라이브러리 \(id)"
                let type = dict["type"] as? String ?? "music"
                let fedId = dict["federated_id"] as? String
                let lib = Library(
                    id: id,
                    name: name,
                    type: type,
                    remoteServerId: rsid,
                    serverName: sName,
                    baseUrl: baseUrl,
                    federatedId: fedId,
                    reachable: reachable
                )
                if lib.isMusic {
                    result.append(lib)
                }
            }
        }
        return result
    }

    func decorateLibrary(_ lib: Library) async -> LibraryDecoration {
        guard let albums = try? await fetchAlbums(ref: lib.ref) else {
            return LibraryDecoration()
        }
        let cover = albums.first(where: { $0.thumbUrl?.isEmpty == false })?.thumbUrl
        let trackSum = albums.compactMap(\.trackCount)
        let total = trackSum.isEmpty ? nil : trackSum.reduce(0, +)
        return LibraryDecoration(coverUrl: cover, albumCount: albums.count, trackTotal: total)
    }

    // MARK: Home Sections

    func fetchHomeSections(force: Bool = false) async throws -> HomeSectionsResult {
        let owner = PrefsStore.shared.currentOwnerKey ?? ""
        if !force, let c = homeCache, c.owner == owner, Date().timeIntervalSince1970 - c.ts < Self.nodeTTL {
            return c.value
        }
        let data = try await call(path: "/home/sections")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["sections"] as? [[String: Any]] else {
            return HomeSectionsResult()
        }
        var result = HomeSectionsResult()
        for sec in sections {
            let key = sec["preset_key"] as? String ?? ""
            let items = sec["items"] as? [[String: Any]] ?? []
            if key == "quick_picks" {
                result.quickPicks = items.compactMap { dict in
                    let lib = Self.intValue(dict["library_view_id"]) ?? Self.intValue(dict["lib"]) ?? 0
                    let itemId = Self.intValue(dict["metadata_item_id"]) ?? Self.intValue(dict["id"]) ?? 0
                    guard lib > 0, itemId > 0 else { return nil }
                    let origin = Self.originKey(from: dict)
                    let title = Self.firstString(dict, ["card_title", "title", "name"]) ?? ""
                    let artist = Self.firstString(dict, ["artist_title", "artist"]) ?? ""
                    let album = Self.firstString(dict, ["album_title", "album"]) ?? ""
                    let dur = Self.durationMs(from: dict)
                    let art = Self.absoluteFor(originBase: nil, url: Self.firstString(dict, ["album_thumb_url", "artwork_url", "thumb_url"]))
                    return Track(
                        lib: lib, itemId: itemId, title: title, artist: artist, album: album,
                        durationMs: dur, artworkUrl: art, originKey: origin,
                        albumId: Self.intValue(dict["album_id"])
                    )
                }
            } else if key == "recent_albums" {
                result.recentAlbums = items.compactMap { dict in
                    let lib = Self.intValue(dict["library_view_id"]) ?? Self.intValue(dict["lib"]) ?? 0
                    let id = Self.intValue(dict["metadata_item_id"]) ?? Self.intValue(dict["id"]) ?? 0
                    guard lib > 0, id > 0 else { return nil }
                    let title = Self.firstString(dict, ["card_title", "title", "name"]) ?? ""
                    let art = Self.absoluteFor(originBase: nil, url: Self.firstString(dict, ["album_thumb_url", "thumb_url", "poster_url", "artwork_url"]))
                    return Album(
                        lib: lib, id: id, title: title,
                        year: Self.intValue(dict["year"]),
                        thumbUrl: art,
                        addedAt: dict["added_at"] as? String,
                        trackCount: Self.intValue(dict["track_count"]) ?? Self.intValue(dict["total_tracks"]),
                        originKey: Self.originKey(from: dict),
                        artistTitle: Self.firstString(dict, ["artist_title", "artist"])
                    )
                }
            }
        }
        homeCache = (owner, Date().timeIntervalSince1970, result)
        return result
    }

    // MARK: Albums, Artists, Tracks

    private nonisolated static func libraryCacheURL(kind: String, key: String) -> URL {
        let base = PrefsStore.shared.serverUrl.lowercased()
        let raw = "\(base)|\(kind)|\(key)"
        var h: UInt64 = 14695981039346656037
        for b in raw.utf8 {
            h ^= UInt64(b)
            h = h &* 1099511628211
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.appendingPathComponent("library_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(kind)_\(String(h, radix: 16)).json")
    }

    func cachedAlbums(ref: LibRef) async -> [Album]? {
        let key = ref.cacheKey
        if let c = albumsCache[key] { return c.value }
        let url = Self.libraryCacheURL(kind: "albums", key: key)
        let list: [Album]? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([Album].self, from: data),
                  !decoded.isEmpty else { return nil }
            return decoded
        }.value
        guard let list else { return nil }
        albumsCache[key] = (0, list) // ts=0 so next fetch refreshes silently in background
        return list
    }

    func cachedArtists(ref: LibRef) async -> [Artist]? {
        let key = ref.cacheKey
        if let c = artistsCache[key] { return c.value }
        let url = Self.libraryCacheURL(kind: "artists", key: key)
        let list: [Artist]? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([Artist].self, from: data),
                  !decoded.isEmpty else { return nil }
            return decoded
        }.value
        guard let list else { return nil }
        artistsCache[key] = (0, list)
        return list
    }

    func fetchAlbums(ref: LibRef, force: Bool = false) async throws -> [Album] {
        let key = ref.cacheKey
        if !force, let c = albumsCache[key], c.ts > 0, Date().timeIntervalSince1970 - c.ts < Self.detailTTL {
            return c.value
        }
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/albums")
        let originBase = ref.isRemote ? ref.baseUrl : nil
        let list: [Album] = Self.extractList(from: data).compactMap { dict in
            guard let id = Self.intValue(dict["id"]) else { return nil }
            let title = Self.firstString(dict, ["title", "name"]) ?? ""
            let art = Self.absoluteFor(originBase: originBase, url: Self.firstString(dict, ["thumb_url", "poster_url"]))
            return Album(
                lib: ref.lib, id: id, title: title,
                year: Self.intValue(dict["year"]),
                thumbUrl: art,
                addedAt: dict["added_at"] as? String,
                trackCount: Self.intValue(dict["track_count"]) ?? Self.intValue(dict["total_tracks"]),
                originKey: ref.originKey,
                artistTitle: Self.firstString(dict, ["artist_title", "artist"])
            )
        }
        albumsCache[key] = (Date().timeIntervalSince1970, list)
        if !list.isEmpty {
            let url = Self.libraryCacheURL(kind: "albums", key: key)
            Task.detached(priority: .utility) {
                if let enc = try? JSONEncoder().encode(list) {
                    try? enc.write(to: url, options: .atomic)
                }
            }
        }
        return list
    }

    func fetchAlbumDetail(ref: LibRef, albumId: Int) async throws -> AlbumDetail {
        let key = "\(ref.cacheKey):\(albumId)"
        if let c = albumDetailCache[key], Date().timeIntervalSince1970 - c.ts < Self.detailTTL {
            return c.value
        }
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/albums/\(albumId)")
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AlbumDetail()
        }
        let extra = dict["extra"] as? [String: Any] ?? [:]
        let originBase = ref.isRemote ? ref.baseUrl : nil
        let genres = (extra["genres"] as? [String]) ?? []
        let detail = AlbumDetail(
            year: Self.intValue(dict["year"]),
            summary: dict["summary"] as? String,
            releasedAt: dict["released_at"] as? String,
            genres: genres,
            studio: extra["studio"] as? String,
            producers: extra["producers"] as? String,
            artistId: Self.intValue(dict["artist_id"]) ?? Self.intValue(dict["parent_id"]),
            artistName: Self.firstString(dict, ["artist_title", "artist", "parent_title"]),
            thumbUrl: Self.absoluteFor(originBase: originBase, url: Self.firstString(dict, ["album_thumb_url", "thumb_url", "artwork_url", "cover_thumb_url"]))
        )
        albumDetailCache[key] = (Date().timeIntervalSince1970, detail)
        return detail
    }

    func fetchAlbumTracks(ref: LibRef, albumId: Int) async throws -> [Track] {
        let key = "\(ref.cacheKey):\(albumId)"
        if let c = albumTracksCache[key], Date().timeIntervalSince1970 - c.ts < Self.detailTTL {
            return c.value
        }
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/albums/\(albumId)/tracks")
        let originBase = ref.isRemote ? ref.baseUrl : nil
        let list = Self.extractList(from: data).compactMap { dict in
            Self.parseTrack(dict, defaultLib: ref.lib, defaultOrigin: ref.originKey, originBase: originBase, defaultAlbumId: albumId)
        }
        if !list.isEmpty {
            albumTracksCache[key] = (Date().timeIntervalSince1970, list)
        }
        return list
    }

    func fetchArtists(ref: LibRef, force: Bool = false) async throws -> [Artist] {
        let key = ref.cacheKey
        if !force, let c = artistsCache[key], c.ts > 0, Date().timeIntervalSince1970 - c.ts < Self.detailTTL {
            return c.value
        }
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/artists")
        let originBase = ref.isRemote ? ref.baseUrl : nil
        let list: [Artist] = Self.extractList(from: data).compactMap { dict in
            guard let id = Self.intValue(dict["id"]) else { return nil }
            let title = Self.firstString(dict, ["title", "name"]) ?? ""
            let art = Self.absoluteFor(originBase: originBase, url: Self.firstString(dict, ["thumb_url", "poster_url"]))
            return Artist(
                lib: ref.lib, id: id, title: title,
                thumbUrl: art, addedAt: dict["added_at"] as? String,
                originKey: ref.originKey,
                metadataCode: dict["metadata_code"] as? String
            )
        }
        artistsCache[key] = (Date().timeIntervalSince1970, list)
        if !list.isEmpty {
            let url = Self.libraryCacheURL(kind: "artists", key: key)
            Task.detached(priority: .utility) {
                if let enc = try? JSONEncoder().encode(list) {
                    try? enc.write(to: url, options: .atomic)
                }
            }
        }
        return list
    }

    func fetchArtistInfo(ref: LibRef, artistId: Int) async throws -> ArtistInfo {
        let key = "\(ref.cacheKey):\(artistId)"
        if let c = artistInfoCache[key], Date().timeIntervalSince1970 - c.ts < Self.detailTTL {
            return c.value
        }
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/artists/\(artistId)")
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ArtistInfo()
        }
        let originBase = ref.isRemote ? ref.baseUrl : nil
        let simArr = dict["similar"] as? [[String: Any]] ?? []
        let similar = simArr.compactMap { s -> SimilarArtist? in
            guard let name = Self.firstString(s, ["name", "title"]), !name.isEmpty else { return nil }
            let sid = Self.intValue(s["source_server_id"])
            return SimilarArtist(
                id: Self.intValue(s["id"]) ?? Self.intValue(s["artist_id"]),
                name: name,
                thumbUrl: Self.absoluteFor(originBase: originBase, url: s["thumb_url"] as? String),
                code: Self.firstString(s, ["metadata_code", "code", "artist_code"]),
                originKey: sid.map { "r\($0)" },
                lib: Self.intValue(s["library_id"]) ?? Self.intValue(s["source_library_id"]) ?? Self.intValue(s["library_view_id"])
            )
        }
        let info = ArtistInfo(
            metadataCode: dict["metadata_code"] as? String,
            thumbUrl: Self.absoluteFor(originBase: originBase, url: dict["thumb_url"] as? String),
            summary: dict["summary"] as? String,
            similar: similar
        )
        artistInfoCache[key] = (Date().timeIntervalSince1970, info)
        return info
    }

    func fetchArtistAlbums(ref: LibRef, artistId: Int) async throws -> [Album] {
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/artists/\(artistId)/albums")
        let originBase = ref.isRemote ? ref.baseUrl : nil
        return Self.extractList(from: data).compactMap { dict in
            guard let id = Self.intValue(dict["id"]) else { return nil }
            let title = Self.firstString(dict, ["title", "name"]) ?? ""
            return Album(
                lib: ref.lib, id: id, title: title,
                year: Self.intValue(dict["year"]),
                thumbUrl: Self.absoluteFor(originBase: originBase, url: Self.firstString(dict, ["thumb_url", "poster_url"])),
                addedAt: dict["added_at"] as? String,
                trackCount: Self.intValue(dict["track_count"]) ?? Self.intValue(dict["total_tracks"]),
                originKey: ref.originKey
            )
        }
    }

    func fetchTrackContext(ref: LibRef, itemId: Int) async throws -> TrackContext {
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/tracks/\(itemId)/context")
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ApiException("곡 정보를 불러오지 못했습니다.")
        }
        let originBase = ref.isRemote ? ref.baseUrl : nil
        return TrackContext(
            albumId: Self.intValue(dict["album_id"]) ?? 0,
            albumTitle: Self.firstString(dict, ["album_title", "album"]) ?? "",
            albumArt: Self.absoluteFor(originBase: originBase, url: dict["thumb_url"] as? String),
            artistId: Self.intValue(dict["artist_id"]) ?? 0,
            artistName: dict["artist"] as? String ?? ""
        )
    }

    func fetchMediaFormat(ref: LibRef, itemId: Int) async -> FormatParts? {
        let key = "\(ref.cacheKey):\(itemId)"
        if let c = formatCache[key] {
            let ttl = c.value == nil ? Self.negativeFormatTTL : Self.settledFormatTTL
            if Date().timeIntervalSince1970 - c.ts < ttl {
                return c.value
            }
        }
        guard let data = try? await callFor(ref: ref, path: "/libraries/\(ref.lib)/media_info/item/\(itemId)"),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let parts = dict["parts"] as? [[String: Any]],
              let p = parts.first else {
            formatCache[key] = (Date().timeIntervalSince1970, nil)
            return nil
        }
        var codec = Self.firstString(p, ["audio_codec", "codec"])
        var bits = Self.intValue(p["audio_bit_depth"]) ?? Self.intValue(p["bits_per_sample"]) ?? Self.intValue(p["bit_depth"])
        var rate = Self.intValue(p["audio_sample_rate_hz"]) ?? Self.intValue(p["sample_rate"]) ?? Self.intValue(p["sampling_rate"])
        var bitrate = Self.intValue(p["bitrate_kbps"]) ?? Self.intValue(p["bitrate"])
        let dur = Self.durationMs(from: p)

        if let streams = p["streams"] as? [[String: Any]] {
            if let audio = streams.first(where: {
                let kind = (Self.firstString($0, ["type", "stream_type", "kind"]) ?? "").lowercased()
                return kind == "audio" || kind == "2"
            }) {
                if codec == nil { codec = Self.firstString(audio, ["codec", "codec_name"]) }
                if bits == nil { bits = Self.intValue(audio["audio_bit_depth"]) ?? Self.intValue(audio["bits_per_sample"]) ?? Self.intValue(audio["bit_depth"]) }
                if rate == nil { rate = Self.intValue(audio["audio_sample_rate_hz"]) ?? Self.intValue(audio["sample_rate"]) ?? Self.intValue(audio["sampling_rate"]) }
                if bitrate == nil { bitrate = Self.intValue(audio["bitrate_kbps"]) ?? Self.intValue(audio["bitrate"]) }
            }
        }
        if let br = bitrate, br > 10000 { bitrate = br / 1000 }
        let fp = FormatParts(codec: codec, rateHz: rate, bits: bits, bitrateKbps: bitrate, durationMs: dur)
        formatCache[key] = (Date().timeIntervalSince1970, fp)
        return fp
    }

    // MARK: Lyrics

    func fetchLyricEntries(ref: LibRef, itemId: Int) async throws -> [LyricEntry] {
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/tracks/\(itemId)/lyrics")
        let arr: [[String: Any]]
        if let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            arr = list
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = obj["lyrics"] as? [[String: Any]] {
            arr = list
        } else {
            arr = []
        }
        return arr.compactMap { d in
            guard let id = Self.intValue(d["id"]) else { return nil }
            let format = (d["format"] as? String ?? "txt").lowercased()
            let available = d["available"] as? Bool ?? true
            return available ? LyricEntry(id: id, format: format, available: true) : nil
        }
    }

    func fetchLyricContent(ref: LibRef, itemId: Int, entryId: Int) async throws -> String {
        let data = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/tracks/\(itemId)/lyrics/\(entryId)")
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = obj["data"] as? String else {
            return ""
        }
        return text
    }

    /// Prefers "lrc" > "txt" > other, verifying non-empty lyric words.
    func fetchBestLyrics(ref: LibRef, itemId: Int) async throws -> (text: String, format: String)? {
        let entries = try await fetchLyricEntries(ref: ref, itemId: itemId)
        guard !entries.isEmpty else { return nil }
        let sorted = entries.sorted { a, b in
            func rank(_ f: String) -> Int { f == "lrc" ? 0 : (f == "txt" ? 1 : 2) }
            return rank(a.format) < rank(b.format)
        }
        for entry in sorted {
            if let text = try? await fetchLyricContent(ref: ref, itemId: itemId, entryId: entry.id),
               LrcParser.hasWords(text) {
                return (text, entry.format)
            }
        }
        return nil
    }

    // MARK: Stream Resolution

    func resolveStream(ref: LibRef, itemId: Int, startMs: Int64 = 0, bitrateOverride: Int? = nil) async throws -> ResolvedStream {
        let base = ref.isRemote ? try await peerBase(for: ref) : PrefsStore.shared.serverUrl
        let ppData = try await callFor(ref: ref, path: "/libraries/\(ref.lib)/items/\(itemId)/primary_part", client: streamSession)
        guard let pp = try? JSONSerialization.jsonObject(with: ppData) as? [String: Any],
              let partId = Self.intValue(pp["part_id"]) else {
            throw ApiException("재생할 파일이 없습니다.")
        }
        let libViewId = Self.intValue(pp["library_view_id"])
        let viewItemId = Self.intValue(pp["view_item_id"])
        let sectionId = Self.intValue(pp["library_section_id"])
        let effectiveLib = libViewId ?? ref.lib
        let br = bitrateOverride ?? PrefsStore.shared.bitrateKbps

        if br > 0 {
            var url = "\(base)/transcode/music/\(partId)?library_view_id=\(effectiveLib)&bitrate_kbps=\(br)"
            if startMs > 0 {
                url += "&start_ms=\(startMs)"
            }
            return ResolvedStream(url: url, transcode: true, partId: partId, metadataItemId: itemId, libraryViewId: effectiveLib, viewItemId: viewItemId)
        }

        // Direct stream ticket with fallback query parameter combinations (matches ShyniApi.java)
        var attempts: [[String: String]] = []
        if let lv = libViewId, let vi = viewItemId {
            attempts.append(["library_view_id": "\(lv)", "view_item_id": "\(vi)"])
        }
        if let lv = libViewId {
            attempts.append(["library_view_id": "\(lv)"])
        }
        if let sec = sectionId {
            attempts.append(["library_section_id": "\(sec)"])
        }
        attempts.append([:])

        var lastError: Error?
        for q in attempts {
            let query = q.isEmpty ? "" : "?" + q.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "&")
            do {
                let tData = try await callFor(ref: ref, path: "/stream-ticket/\(partId)\(query)", method: "POST", client: streamSession)
                if let ticket = Self.extractTicket(from: tData) {
                    var allowed = CharacterSet.urlQueryAllowed
                    allowed.remove(charactersIn: "+&=/#?:;")
                    let enc = ticket.addingPercentEncoding(withAllowedCharacters: allowed) ?? ticket
                    let url = "\(base)/stream/\(partId)?ticket=\(enc)"
                    return ResolvedStream(url: url, transcode: false, partId: partId, metadataItemId: itemId, libraryViewId: effectiveLib, viewItemId: viewItemId)
                }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? ApiException("스트림 티켓을 발급받지 못했습니다.")
    }

    func streamDownloadSession() -> URLSession { downloadSession }

    // MARK: Playlists CRUD

    func fetchPlaylists() async throws -> (user: [Playlist], system: [Playlist]) {
        let data = try await call(path: "/music-playlists")
        let all = Self.extractList(from: data).compactMap { dict -> Playlist? in
            let id = Self.intValue(dict["id"])
            let presetKey = dict["preset_key"] as? String
            guard id != nil || presetKey != nil else { return nil }
            let name = Self.firstString(dict, ["name", "title"]) ?? "재생목록"
            let cover = Self.absoluteFor(originBase: nil, url: Self.firstString(dict, ["cover_thumb_url", "thumb_url", "poster_url"]))
            return Playlist(
                id: id,
                name: name,
                trackCount: Self.intValue(dict["track_count"]),
                coverUrl: cover,
                presetKey: presetKey,
                totalDurationSec: Self.int64Value(dict["total_duration_sec"]),
                playbackMode: dict["playback_mode"] as? String,
                updatedAt: Self.firstString(dict, ["updated_at", "modified_at", "last_modified_at", "changed_at"])
            )
        }
        return (all.filter { !$0.isSystem }, all.filter { $0.isSystem })
    }

    func createPlaylist(name: String) async throws -> Playlist {
        let data = try await call(path: "/music-playlists", method: "POST", body: ["name": name])
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let id = Self.intValue(dict["id"]) {
            return Playlist(id: id, name: Self.firstString(dict, ["name", "title"]) ?? name, trackCount: 0)
        }
        let lists = try await fetchPlaylists()
        if let found = lists.user.first(where: { $0.name == name }) {
            return found
        }
        throw ApiException("재생목록을 생성하지 못했습니다.")
    }

    func fetchPlaylistDetail(id: Int) async throws -> PlaylistDetail {
        let data = try await call(path: "/music-playlists/\(id)")
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ApiException("재생목록을 불러오지 못했습니다.")
        }
        let name = Self.firstString(dict, ["name", "title"]) ?? "재생목록"
        let cover = Self.absoluteFor(originBase: nil, url: Self.firstString(dict, ["cover_thumb_url", "thumb_url", "poster_url"]))
        let trackDicts = dict["tracks"] as? [[String: Any]] ?? []
        let tracks = trackDicts.compactMap { Self.parseTrack($0, defaultLib: 0, defaultOrigin: "local", originBase: nil) }
        let pl = Playlist(id: id, name: name, trackCount: Self.intValue(dict["track_count"]) ?? tracks.count, coverUrl: cover)
        return PlaylistDetail(
            playlist: pl,
            tracks: tracks,
            readOnly: dict["read_only"] as? Bool ?? false,
            canReorder: dict["can_reorder_tracks"] as? Bool ?? false,
            acceptsAdditions: dict["accepts_manual_additions"] as? Bool ?? true
        )
    }

    func fetchSystemPlaylistTracks(presetKey: String) async throws -> [Track] {
        let data = try await call(path: "/music-playlists/system/\(presetKey)")
        return Self.extractList(from: data).compactMap { Self.parseTrack($0, defaultLib: 0, defaultOrigin: "local", originBase: nil) }
    }

    func renamePlaylist(id: Int, name: String) async throws {
        _ = try await call(path: "/music-playlists/\(id)", method: "PATCH", body: ["name": name])
    }

    func deletePlaylist(id: Int) async throws {
        _ = try await call(path: "/music-playlists/\(id)", method: "DELETE")
    }

    func addTrackToPlaylist(playlistId: Int, track: Track) async throws -> AddResult {
        var body: [String: Any] = [
            "kind": "track",
            "metadata_item_id": track.itemId,
            "library_view_id": track.lib
        ]
        if track.originKey.hasPrefix("r"), let rid = Int(track.originKey.dropFirst()) {
            body["source_server_id"] = rid
            body["source_track_ids"] = [track.itemId]
        }
        let data = try await call(path: "/music-playlists/\(playlistId)/items", method: "POST", body: body)
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let count = Self.intValue(dict["added_count"]) ?? Self.intValue(dict["matched_count"]),
           count == 0 {
            return .alreadyPresent
        }
        return .added
    }

    func addArtistToPlaylist(playlistId: Int, artist: Artist, trackLimit: Int? = nil) async throws -> Int {
        var body: [String: Any] = [
            "kind": "artist",
            "metadata_item_id": artist.id,
            "library_view_id": artist.lib
        ]
        if let limit = trackLimit {
            body["track_limit"] = limit
        }
        if artist.originKey.hasPrefix("r"), let rid = Int(artist.originKey.dropFirst()) {
            body["source_server_id"] = rid
        }
        let data = try await call(path: "/music-playlists/\(playlistId)/items", method: "POST", body: body)
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return Self.intValue(dict["added_count"]) ?? Self.intValue(dict["matched_count"]) ?? 0
        }
        return 0
    }

    func removePlaylistEntry(playlistId: Int, entryId: Int) async throws {
        _ = try await call(path: "/music-playlists/\(playlistId)/items/\(entryId)", method: "DELETE")
    }

    func reorderPlaylistTracks(playlistId: Int, entryIds: [Int]) async throws {
        _ = try await call(path: "/music-playlists/\(playlistId)/items/order", method: "PUT", body: ["item_ids": entryIds])
    }

    func reorderPlaylists(_ playlists: [Playlist]) async throws {
        let items: [[String: Any]] = playlists.compactMap { pl in
            if let pkey = pl.presetKey {
                return ["type": "system_preset", "key": pkey]
            } else if let id = pl.id {
                return ["type": "user_playlist", "key": id]
            }
            return nil
        }
        _ = try await call(path: "/music-playlists/order", method: "PUT", body: ["items": items])
    }

    // MARK: Playlist URL Import (Genie / Spotify) & Tag Playlists

    struct ImportReportRow: Identifiable, Equatable {
        let id: String
        let position: Int
        let title: String
        let artistName: String
        let status: String // "unmatched", "unavailable", "duplicate", "stored"
        let reasonMessage: String?
        let keptPosition: Int?

        var statusLabel: String {
            switch status {
            case "unmatched": return "미매칭"
            case "unavailable": return "재생 소스 없음"
            case "duplicate": return "중복"
            default: return status
            }
        }
    }

    struct ImportJobResult: Equatable {
        let requestId: String
        let status: String // "pending", "ready", "failed", etc.
        let pollAfterMs: Int
        var playlistId: Int? = nil
        var playlistName: String? = nil
        var trackCount: Int = 0
        var unmatchedCount: Int = 0
        var unavailableCount: Int = 0
        var duplicateCount: Int = 0
        var excludedRows: [ImportReportRow] = []
        var errorMessage: String? = nil
    }

    struct TagOption: Identifiable, Equatable {
        let id: String
        let label: String
    }

    struct TagPickerPayload: Equatable {
        var tags: [TagOption] = []
        var trends: [TagOption] = []
        var selectedTagIds: [String] = []
        var selectedTrendIds: [String] = []
        var maxTags: Int = 5
        var maxTrends: Int = 2
    }

    func startPlaylistImportJob(url: String, matchMode: String, onlineSearch: Bool, requestId: String = UUID().uuidString) async throws -> ImportJobResult {
        let body: [String: Any] = [
            "url": url,
            "request_id": requestId,
            "match_mode": matchMode,
            "online_search": onlineSearch
        ]
        let data = try await call(path: "/music-playlists/import-jobs", method: "POST", body: body)
        return Self.parseImportJob(data: data, fallbackRequestId: requestId)
    }

    func pollPlaylistImportJob(requestId: String) async throws -> ImportJobResult {
        let enc = requestId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? requestId
        let data = try await call(path: "/music-playlists/import-jobs/\(enc)", method: "GET", client: settingsSession)
        return Self.parseImportJob(data: data, fallbackRequestId: requestId)
    }

    func recoverPlaylistImportJob() async -> ImportJobResult? {
        guard let data = try? await call(path: "/music-playlists/import-jobs", method: "GET", client: settingsSession),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        // Check single job object or array of jobs
        if let st = json["status"] as? String, st == "pending",
           let reqId = json["request_id"] as? String, !reqId.isEmpty {
            return Self.parseImportJobDict(json, fallbackRequestId: reqId)
        }
        if let jobs = json["jobs"] as? [[String: Any]] {
            if let pending = jobs.first(where: { ($0["status"] as? String) == "pending" }),
               let reqId = pending["request_id"] as? String {
                return Self.parseImportJobDict(pending, fallbackRequestId: reqId)
            }
        }
        return nil
    }

    func fetchMusicTags() async throws -> TagPickerPayload {
        let data = try await call(path: "/music-playlists/tags", method: "GET", client: settingsSession)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return TagPickerPayload()
        }
        var payload = TagPickerPayload()
        payload.tags = Self.parseTagOptions(json["tags"] ?? json["available_tags"] ?? json["items"])
        if payload.tags.isEmpty, let cats = json["categories"] as? [[String: Any]] {
            var flat: [TagOption] = []
            for c in cats {
                flat.append(contentsOf: Self.parseTagOptions(c["tags"] ?? c["items"]))
            }
            payload.tags = flat
        }
        payload.trends = Self.parseTagOptions(json["trends"] ?? json["available_trends"])
        payload.selectedTagIds = (json["selected_tag_ids"] as? [String]) ?? (json["tag_ids"] as? [String]) ?? []
        payload.selectedTrendIds = (json["selected_trend_ids"] as? [String]) ?? (json["trend_ids"] as? [String]) ?? []
        if let mt = Self.intValue(json["max_tags"]), mt > 0 { payload.maxTags = mt }
        if let mtr = Self.intValue(json["max_trends"]), mtr > 0 { payload.maxTrends = mtr }
        return payload
    }

    func setMusicTags(tagIds: [String], trendIds: [String]) async throws {
        var body: [String: Any] = ["tag_ids": Array(tagIds.prefix(5))]
        if !trendIds.isEmpty {
            body["trend_ids"] = Array(trendIds.prefix(2))
        }
        _ = try await call(path: "/music-playlists/tags", method: "PUT", body: body, client: settingsSession)
    }

    func deleteMusicTags() async throws {
        _ = try await call(path: "/music-playlists/tags", method: "DELETE", client: settingsSession)
    }

    private static func parseImportJob(data: Data, fallbackRequestId: String) -> ImportJobResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ImportJobResult(requestId: fallbackRequestId, status: "failed", pollAfterMs: 1500, errorMessage: "응답을 해석할 수 없습니다.")
        }
        return parseImportJobDict(json, fallbackRequestId: fallbackRequestId)
    }

    private static func parseImportJobDict(_ json: [String: Any], fallbackRequestId: String) -> ImportJobResult {
        let reqId = (json["request_id"] as? String) ?? fallbackRequestId
        let status = (json["status"] as? String) ?? "failed"
        let poll = max(1000, min(5000, intValue(json["poll_after_ms"]) ?? 1500))
        if let pl = json["playlist"] as? [String: Any] {
            var reportArr = pl["import_report"] as? [[String: Any]]
            if reportArr == nil, let recipients = pl["recipients"] as? [[String: Any]], let first = recipients.first {
                reportArr = first["import_report"] as? [[String: Any]]
            }
            var excluded: [ImportReportRow] = []
            if let rows = reportArr {
                for (idx, row) in rows.enumerated() {
                    let st = (row["status"] as? String ?? "").lowercased()
                    guard st == "unmatched" || st == "unavailable" else { continue }
                    let pos = intValue(row["position"]) ?? (idx + 1)
                    let title = firstString(row, ["title", "name"]) ?? "제목 없음"
                    let artist = firstString(row, ["artist_name", "artist"]) ?? ""
                    let reason = firstString(row, ["reason_message", "message"])
                    let kept = intValue(row["kept_position"])
                    excluded.append(ImportReportRow(
                        id: "\(pos)-\(st)-\(title)",
                        position: pos,
                        title: title,
                        artistName: artist,
                        status: st,
                        reasonMessage: reason,
                        keptPosition: kept
                    ))
                }
            }
            return ImportJobResult(
                requestId: reqId,
                status: status,
                pollAfterMs: poll,
                playlistId: intValue(pl["id"]) ?? intValue(pl["playlist_id"]) ?? intValue(json["playlist_id"]),
                playlistName: firstString(pl, ["name", "title"]) ?? "재생목록",
                trackCount: intValue(pl["track_count"]) ?? 0,
                unmatchedCount: intValue(pl["unmatched_count"]) ?? 0,
                unavailableCount: intValue(pl["unavailable_count"]) ?? 0,
                duplicateCount: intValue(pl["duplicate_count"]) ?? 0,
                excludedRows: excluded
            )
        }
        let err = firstString(json, ["detail", "message", "error"])
        return ImportJobResult(requestId: reqId, status: status, pollAfterMs: poll, errorMessage: err)
    }

    private static func parseTagOptions(_ raw: Any?) -> [TagOption] {
        guard let arr = raw as? [[String: Any]] else {
            if let strs = raw as? [String] {
                return strs.map { TagOption(id: $0, label: $0) }
            }
            return []
        }
        return arr.compactMap { d in
            guard let id = firstString(d, ["id", "tag_id", "key", "code", "name"]) else { return nil }
            let label = firstString(d, ["label", "name", "title"]) ?? id
            return TagOption(id: id, label: label)
        }
    }

    func setPlaylistCover(playlistId: Int, itemId: Int) async throws {
        _ = try await call(path: "/music-playlists/\(playlistId)/cover", method: "PATCH", body: ["item_id": itemId])
    }

    func setSystemPlaylistCover(presetKey: String, itemId: Int) async throws {
        _ = try await call(path: "/music-playlists/system/\(presetKey)/cover", method: "PATCH", body: ["item_id": itemId])
    }

    // MARK: Search

    func searchGlobal(query: String, kindsMask: Int, expand: Bool, sort: String) async throws -> [SearchHit] {
        var components = URLComponents(string: "\(PrefsStore.shared.serverUrl)/search")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "200")
        ]
        var types: [String] = []
        if kindsMask & PrefsStore.searchArtist != 0 { types.append("artist") }
        if kindsMask & PrefsStore.searchAlbum != 0 { types.append("album") }
        if kindsMask & PrefsStore.searchTrack != 0 { types.append("track") }
        if !types.isEmpty && types.count < 3 {
            items.append(URLQueryItem(name: "types", value: types.joined(separator: ",")))
        }
        if expand {
            items.append(URLQueryItem(name: "music_expand", value: "true"))
            if sort != PrefsStore.searchSortRelevance {
                items.append(URLQueryItem(name: "music_sort", value: sort))
            }
        }
        components.queryItems = items
        guard let urlStr = components.url?.absoluteString else { return [] }
        let data = try await call(path: urlStr, client: searchSession)
        return Self.parseSearchHits(data: data, defaultLib: 0, defaultOrigin: "local", kindsMask: kindsMask)
    }

    func searchLibrary(ref: LibRef, query: String, kindsMask: Int, expand: Bool, sort: String) async throws -> [SearchHit] {
        var components = URLComponents()
        components.path = "/libraries/\(ref.lib)/search"
        var items = [URLQueryItem(name: "q", value: query)]
        if expand {
            items.append(URLQueryItem(name: "music_expand", value: "true"))
            if sort != PrefsStore.searchSortRelevance {
                items.append(URLQueryItem(name: "music_sort", value: sort))
            }
        }
        components.queryItems = items
        let path = components.string ?? "/libraries/\(ref.lib)/search"
        let data = try await callFor(ref: ref, path: path, client: searchSession)
        return Self.parseSearchHits(data: data, defaultLib: ref.lib, defaultOrigin: ref.originKey, kindsMask: kindsMask, originBase: ref.isRemote ? ref.baseUrl : nil)
    }

    // MARK: Radio, Artist Mix & Preferred Artists

    func radioStart(seed: QueueItem, queueArtistCodes: [String]) async throws -> String {
        var body: [String: Any] = [
            "request_id": UUID().uuidString,
            "track_id": seed.itemId,
            "library_view_id": seed.lib,
            "limit": 25,
            "quick_pick": true
        ]
        if seed.originKey.hasPrefix("r"), let rid = Int(seed.originKey.dropFirst()) {
            body["source_server_id"] = rid
            body["source_track_id"] = seed.itemId
        }
        if !queueArtistCodes.isEmpty {
            body["playlist_artist_codes"] = Array(queueArtistCodes.prefix(50))
        }
        let data = try await call(path: "/music-playback/radio", method: "POST", body: body)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reqId = json["request_id"] as? String else {
            throw ApiException("라디오 요청 ID를 받지 못했습니다.")
        }
        return reqId
    }

    func radioPoll(requestId: String) async throws -> [Track]? {
        let data = try await call(path: "/music-playback/radio/\(requestId)")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let status = (json["status"] as? String ?? "").lowercased()
        if status == "failed" || status == "error" {
            let msg = (json["error"] as? String) ?? (json["detail"] as? String) ?? (json["message"] as? String) ?? "라디오 생성에 실패했습니다."
            throw ApiException(msg)
        }
        guard status == "ready" else { return nil }
        let arr = json["tracks"] as? [[String: Any]] ?? []
        return arr.compactMap { Self.parseTrack($0, defaultLib: 0, defaultOrigin: "local", originBase: nil) }
    }

    func fetchArtistMix(limit: Int = 30) async throws -> [Track] {
        let body: [String: Any] = ["request_id": UUID().uuidString, "limit": limit]
        let data = try await call(path: "/music-playback/artist-mix", method: "POST", body: body)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reqId = json["request_id"] as? String else { return [] }
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 3_000_000_000)
            if let tracks = try await radioPoll(requestId: reqId) {
                return tracks
            }
        }
        return []
    }

    func fetchPreferredArtists() async throws -> [PreferredArtist] {
        let data = try await call(path: "/music-playback/radio/settings", client: settingsSession)
        return Self.parsePreferredArtists(data: data)
    }

    func addPreferredArtist(code: String) async throws -> [PreferredArtist] {
        let data = try await call(path: "/music-playback/radio/preferred-artists", method: "POST", body: ["artist_code": code], client: settingsSession)
        return Self.parsePreferredArtists(data: data)
    }

    func removePreferredArtist(code: String) async throws -> [PreferredArtist] {
        let enc = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? code
        let data = try await call(path: "/music-playback/radio/preferred-artists/\(enc)", method: "DELETE", client: settingsSession)
        return Self.parsePreferredArtists(data: data)
    }

    // MARK: Playback Progress Reporting

    func reportPlaybackProgress(
        partId: Int,
        positionMs: Int64,
        state: String,
        metadataItemId: Int?,
        libraryViewId: Int?,
        viewItemId: Int?,
        durationMs: Int64?,
        decision: String
    ) async {
        var body: [String: Any] = [
            "part_id": partId,
            "position_ms": max(0, positionMs),
            "state": state,
            "device_id": PrefsStore.shared.deviceId,
            "decision": decision
        ]
        if let m = metadataItemId { body["metadata_item_id"] = m }
        if let lv = libraryViewId { body["library_view_id"] = lv }
        if let vi = viewItemId { body["view_item_id"] = vi }
        if let d = durationMs, d > 0 { body["duration_ms"] = d }
        _ = try? await call(path: "/playback/progress", method: "POST", body: body, client: settingsSession)
    }

    func reportMusicPlaybackState(trackId: Int, positionMs: Int64, durationMs: Int64?) async {
        var body: [String: Any] = [
            "track_id": trackId,
            "position_ms": max(0, positionMs),
            "origin_type": "track"
        ]
        if let d = durationMs, d > 0 { body["duration_ms"] = d }
        _ = try? await call(path: "/music-playback/state", method: "PUT", body: body, client: settingsSession)
    }

    // MARK: JSON Parsing Helpers

    private static func extractList(from data: Data) -> [[String: Any]] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        if let arr = obj as? [[String: Any]] { return arr }
        if let dict = obj as? [String: Any] {
            for key in arrayKeys + arrayKeysExtra {
                if let arr = dict[key] as? [[String: Any]] { return arr }
            }
        }
        return []
    }

    private static func parsePreferredArtists(data: Data) -> [PreferredArtist] {
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = dict["preferred_artists"] as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            guard let code = item["code"] as? String, !code.isEmpty else { return nil }
            let title = item["title"] as? String ?? code
            let thumb = absoluteFor(originBase: nil, url: firstString(item, ["thumb", "thumb_url"]))
            return PreferredArtist(code: code, title: title, thumbUrl: thumb)
        }
    }

    private static func parseTrack(_ dict: [String: Any], defaultLib: Int, defaultOrigin: String, originBase: String?, defaultAlbumId: Int? = nil) -> Track? {
        let sourceDict = dict["source"] as? [String: Any]
        let originServerId = intValue(dict["source_server_id"]) ?? sourceDict.flatMap { intValue($0["server_id"]) }
        let origin = originServerId.map { "r\($0)" } ?? defaultOrigin
        let id: Int?
        if origin == "local" {
            id = intValue(dict["metadata_item_id"]) ?? intValue(dict["item_id"]) ?? intValue(dict["id"])
        } else {
            id = intValue(dict["source_track_id"]) ?? intValue(dict["metadata_item_id"]) ?? intValue(dict["item_id"]) ?? intValue(dict["id"]) ?? sourceDict.flatMap { intValue($0["track_id"]) }
        }
        guard let id else { return nil }
        let lib: Int
        if origin == "local" {
            lib = intValue(dict["library_view_id"]) ?? intValue(dict["source_library_view_id"]) ?? intValue(dict["lib"]) ?? defaultLib
        } else {
            lib = intValue(dict["source_library_view_id"]) ?? intValue(dict["library_view_id"]) ?? sourceDict.flatMap { intValue($0["library_view_id"]) } ?? intValue(dict["lib"]) ?? defaultLib
        }
        let title = firstString(dict, ["title", "name", "card_title"]) ?? ""
        let artist = firstString(dict, ["artist", "artist_title"]) ?? ""
        let album = firstString(dict, ["album_title", "album"]) ?? ""
        let art = absoluteFor(originBase: originBase, url: firstString(dict, ["album_thumb_url", "artwork_url", "thumb_url"]))
        var br = intValue(dict["bitrate_kbps"]) ?? intValue(dict["bitrate"])
        if let b = br, b > 10000 { br = b / 1000 }
        return Track(
            lib: lib,
            itemId: id,
            title: title,
            artist: artist,
            album: album,
            durationMs: durationMs(from: dict),
            artworkUrl: art,
            codec: firstString(dict, ["audio_codec", "codec"]),
            entryId: intValue(dict["entry_id"]) ?? intValue(dict["playlist_item_id"]),
            originKey: origin,
            trackNumber: intValue(dict["track_number"]) ?? intValue(dict["index"]),
            sampleRateHz: intValue(dict["audio_sample_rate_hz"]) ?? intValue(dict["sample_rate"]),
            bitDepth: intValue(dict["audio_bit_depth"]) ?? intValue(dict["bit_depth"]),
            bitrateKbps: br,
            albumId: intValue(dict["album_id"]) ?? defaultAlbumId
        )
    }

    private static func parseSearchHits(data: Data, defaultLib: Int, defaultOrigin: String, kindsMask: Int, originBase: String? = nil) -> [SearchHit] {
        let items = extractList(from: data)
        var hits: [SearchHit] = []
        var seen = Set<String>()
        for d in items {
            let metaType = intValue(d["metadata_type"])
            let typeStr = (d["type"] as? String)?.lowercased() ?? ""
            let kind: Int
            if metaType == 8 || typeStr == "artist" { kind = PrefsStore.searchArtist }
            else if metaType == 9 || typeStr == "album" { kind = PrefsStore.searchAlbum }
            else if metaType == 10 || typeStr == "track" { kind = PrefsStore.searchTrack }
            else { continue }
            guard kindsMask & kind != 0 else { continue }
            let sourceDict = d["source"] as? [String: Any]
            let originServerId = intValue(d["source_server_id"]) ?? sourceDict.flatMap { intValue($0["server_id"]) }
            let origin = originServerId.map { "r\($0)" } ?? defaultOrigin
            let id: Int?
            if origin == "local" {
                id = intValue(d["metadata_item_id"]) ?? intValue(d["item_id"]) ?? intValue(d["id"])
            } else {
                id = intValue(d["source_track_id"]) ?? intValue(d["metadata_item_id"]) ?? intValue(d["item_id"]) ?? intValue(d["id"]) ?? sourceDict.flatMap { intValue($0["track_id"]) }
            }
            guard let id else { continue }
            let lib: Int
            if origin == "local" {
                lib = intValue(d["library_view_id"]) ?? intValue(d["source_library_view_id"]) ?? intValue(d["lib"]) ?? defaultLib
            } else {
                lib = intValue(d["source_library_view_id"]) ?? intValue(d["library_view_id"]) ?? sourceDict.flatMap { intValue($0["library_view_id"]) } ?? intValue(d["lib"]) ?? defaultLib
            }
            let key = "\(origin):\(kind):\(id)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let title = firstString(d, ["title", "name"]) ?? ""
            let subtitle = firstString(d, ["artist", "artist_title", "album_title"]) ?? ""
            let art = absoluteFor(originBase: originBase, url: firstString(d, ["album_thumb_url", "thumb_url", "poster_url", "artwork_url"]))
            hits.append(SearchHit(
                kind: kind,
                lib: lib,
                itemId: id,
                title: title,
                subtitle: subtitle,
                thumbUrl: art,
                originKey: origin,
                albumTitle: firstString(d, ["album_title", "album"]) ?? ""
            ))
        }
        return hits
    }

    private static func extractTicket(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let t = firstString(json, ["ticket", "stream_ticket", "media_ticket", "token"]), !t.isEmpty {
                return t
            }
            for (_, v) in json {
                if let s = v as? String, let r = s.range(of: "ticket=") {
                    let tail = String(s[r.upperBound...]).split(separator: "&").first.map(String.init)
                    if let tail, !tail.isEmpty { return tail }
                }
            }
        }
        return nil
    }

    private static func originKey(from dict: [String: Any]) -> String {
        if let sid = intValue(dict["source_server_id"]) {
            return "r\(sid)"
        }
        return "local"
    }

    private static func durationMs(from dict: [String: Any]) -> Int64 {
        if let ms = int64Value(dict["duration_ms"]) { return ms }
        if let sec = doubleValue(dict["duration_sec"]) { return Int64(sec * 1000) }
        if let dur = int64Value(dict["duration"]) { return dur }
        return 0
    }

    private static func firstString(_ dict: [String: Any], _ keys: [String]) -> String? {
        for k in keys {
            if let s = dict[k] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t.lowercased() != "null" { return t }
            }
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let i = any as? Int64 { return Int(i) }
        if let d = any as? Double { return Int(d) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func int64Value(_ any: Any?) -> Int64? {
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let d = any as? Double { return Int64(d) }
        if let s = any as? String { return Int64(s) }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let i = any as? Int64 { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }
}
