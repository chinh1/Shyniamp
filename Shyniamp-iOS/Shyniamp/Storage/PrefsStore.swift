import Foundation
import SwiftUI
import Network
import CryptoKit
import Security
import UIKit

@Observable
final class PrefsStore {
    static let shared = PrefsStore()

    static let homeSectionKeys = ["quick_picks", "playlists", "system", "preferred", "recent_albums"]
    static let searchArtist = 1
    static let searchAlbum = 2
    static let searchTrack = 4
    static let searchSortLatest = "latest"
    static let searchSortPopular = "popular"
    static let searchSortRelevance = "relevance"

    private let defaults = UserDefaults.standard
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "shyniamp.network.monitor")
    private var networkAvailableCallbacks: [() -> Void] = []

    var isUnmetered: Bool = true
    var isConnected: Bool = true
    var dataRevision: Int = 0

    // Servers
    var servers: [ServerProfile] {
        didSet { saveServers() }
    }
    var activeServerIndex: Int {
        didSet { defaults.set(activeServerIndex, forKey: "active_server") }
    }

    // Appearance
    var themeMode: String {
        didSet { defaults.set(themeMode, forKey: "theme_mode") }
    }
    var themePreset: String {
        didSet { defaults.set(themePreset, forKey: "theme_preset") }
    }

    // Bitrate (0 = original)
    var bitrateWifi: Int {
        didSet { defaults.set(bitrateWifi, forKey: "bitrate_wifi") }
    }
    var bitrateMobile: Int {
        didSet { defaults.set(bitrateMobile, forKey: "bitrate_mobile") }
    }

    // Car / Auto notes
    var autoPlayOnAutoConnect: Bool {
        didSet { defaults.set(autoPlayOnAutoConnect, forKey: "auto_play_on_auto_connect") }
    }
    var keepVolumeOnNavGuidance: Bool {
        didSet { defaults.set(keepVolumeOnNavGuidance, forKey: "keep_volume_on_nav_guidance") }
    }

    // Radio
    var radioAutoExtend: Bool {
        didSet { defaults.set(radioAutoExtend, forKey: "radio_auto_extend") }
    }
    var radioBasisQueue: Bool {
        didSet { defaults.set(radioBasisQueue, forKey: "radio_basis_queue") }
    }

    // EQ
    var eqEnabled: Bool {
        didSet { defaults.set(eqEnabled, forKey: "eq_enabled") }
    }
    var eqPreset: Int {
        didSet { defaults.set(eqPreset, forKey: "eq_preset") }
    }
    var eqBandLevels: [Int] {
        didSet { defaults.set(eqBandLevels.map(String.init).joined(separator: ","), forKey: "eq_band_levels") }
    }
    var eqUserSlot: Int {
        didSet {
            let clamped = max(0, min(1, eqUserSlot))
            if eqUserSlot != clamped { eqUserSlot = clamped; return }
            defaults.set(clamped, forKey: "eq_user_slot")
        }
    }

    // Visualizer
    var vizEnabled: Bool {
        didSet { defaults.set(vizEnabled, forKey: "viz_enabled") }
    }
    var vizMode: String {
        didSet { defaults.set(vizMode, forKey: "viz_mode") }
    }
    var vizOn: Bool {
        didSet { defaults.set(vizOn, forKey: "viz_on") }
    }
    var lyricsTranslateOn: Bool {
        didSet { defaults.set(lyricsTranslateOn, forKey: "lyrics_translate_on") }
    }
    var lyricsStaticMode: Bool {
        didSet { defaults.set(lyricsStaticMode, forKey: "lyrics_static_mode") }
    }
    var streamCacheLimitMb: Int {
        didSet { defaults.set(streamCacheLimitMb, forKey: "stream_cache_limit_mb") }
    }
    var progressiveStreamingEnabled: Bool {
        didSet { defaults.set(progressiveStreamingEnabled, forKey: "progressive_streaming_enabled") }
    }

    // Experimental Waveform
    var deviceWaveformEnabled: Bool {
        didSet { defaults.set(deviceWaveformEnabled, forKey: "device_waveform_enabled") }
    }
    var realtimeWaveformEnabled: Bool {
        didSet { defaults.set(realtimeWaveformEnabled, forKey: "realtime_waveform_enabled") }
    }
    var waveformExponent: Float {
        didSet {
            let clamped = max(0.7, min(2.0, waveformExponent))
            if waveformExponent != clamped { waveformExponent = clamped; return }
            defaults.set(clamped, forKey: "waveform_exponent")
        }
    }

    // Widget opacity preference (mirrored from Android)
    var widgetTransparency: Int {
        didSet {
            let clamped = max(0, min(100, widgetTransparency))
            if widgetTransparency != clamped { widgetTransparency = clamped; return }
            defaults.set(clamped, forKey: "widget_transparency")
        }
    }

    // Layout & Forms
    var cardColumnsAlbum: Int {
        didSet {
            let c = max(1, min(8, cardColumnsAlbum))
            if cardColumnsAlbum != c { cardColumnsAlbum = c; return }
            defaults.set(c, forKey: "card_columns_album")
        }
    }
    var cardColumnsHome: Int {
        didSet {
            let c = max(1, min(8, cardColumnsHome))
            if cardColumnsHome != c { cardColumnsHome = c; return }
            defaults.set(c, forKey: "card_columns_home")
        }
    }
    var homeLayoutRaw: String {
        didSet { defaults.set(homeLayoutRaw, forKey: "home_layout") }
    }
    var artistAlbumsForm: String {
        didSet { defaults.set(artistAlbumsForm, forKey: "artist_albums_form") }
    }
    var libraryBrowseForm: String {
        didSet { defaults.set(libraryBrowseForm, forKey: "library_browse_form") }
    }
    var libraryListForm: String {
        didSet { defaults.set(libraryListForm, forKey: "library_list_form") }
    }
    var libraryRefreshSerial: Bool {
        didSet { defaults.set(libraryRefreshSerial, forKey: "library_refresh_serial") }
    }
    var librarySort: String {
        didSet { defaults.set(librarySort, forKey: "library_sort") }
    }
    var libraryView: String {
        didSet { defaults.set(libraryView, forKey: "library_view") }
    }
    var playlistSectionForm: String {
        didSet { defaults.set(playlistSectionForm, forKey: "playlist_section_form") }
    }
    var recentAlbumsPerLibrary: Bool {
        didSet {
            defaults.set(recentAlbumsPerLibrary, forKey: "recent_albums_per_library")
            if oldValue != recentAlbumsPerLibrary {
                bumpDataRevision()
            }
        }
    }
    var recentAlbumsSectionForm: String {
        didSet { defaults.set(recentAlbumsSectionForm, forKey: "recent_albums_section_form") }
    }
    var searchKindsMask: Int {
        didSet { defaults.set(searchKindsMask, forKey: "search_kinds_mask") }
    }

    let deviceId: String
    let deviceName: String

    private init() {
        // Device ID
        if let existing = defaults.string(forKey: "device_id"), !existing.isEmpty {
            deviceId = existing
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: "device_id")
            deviceId = generated
        }
        deviceName = UIDevice.current.name.isEmpty ? "shyniamp-ios" : UIDevice.current.name

        // Load servers & automatically migrate any legacy UserDefaults passwords into Keychain
        if let raw = defaults.string(forKey: "servers"),
           let data = raw.data(using: .utf8),
           var decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) {
            var migratedLegacyPassword = false
            for i in decoded.indices {
                let acct = Self.keychainAccountStatic(url: decoded[i].trimmedURL, username: decoded[i].username)
                if !decoded[i].password.isEmpty {
                    KeychainStore.set(decoded[i].password, account: acct)
                    migratedLegacyPassword = true
                } else if let stored = KeychainStore.get(account: acct) {
                    decoded[i].password = stored
                }
            }
            if migratedLegacyPassword {
                let sanitized = decoded.map { srv -> ServerProfile in
                    var copy = srv
                    copy.password = ""
                    return copy
                }
                if let cleanData = try? JSONEncoder().encode(sanitized),
                   let cleanRaw = String(data: cleanData, encoding: .utf8) {
                    defaults.set(cleanRaw, forKey: "servers")
                }
            }
            servers = decoded
        } else {
            servers = []
        }
        activeServerIndex = defaults.integer(forKey: "active_server")
        themeMode = defaults.string(forKey: "theme_mode") ?? "dark"
        themePreset = defaults.string(forKey: "theme_preset") ?? AppThemePreset.shyniamp.rawValue
        bitrateWifi = defaults.object(forKey: "bitrate_wifi") as? Int ?? 0
        bitrateMobile = defaults.object(forKey: "bitrate_mobile") as? Int ?? 0
        autoPlayOnAutoConnect = defaults.bool(forKey: "auto_play_on_auto_connect")
        keepVolumeOnNavGuidance = defaults.bool(forKey: "keep_volume_on_nav_guidance")
        radioAutoExtend = defaults.object(forKey: "radio_auto_extend") as? Bool ?? true
        radioBasisQueue = defaults.bool(forKey: "radio_basis_queue")

        eqEnabled = defaults.bool(forKey: "eq_enabled")
        eqPreset = defaults.object(forKey: "eq_preset") as? Int ?? 0
        if let csv = defaults.string(forKey: "eq_band_levels"), !csv.isEmpty {
            eqBandLevels = csv.split(separator: ",").compactMap { Int($0) }
        } else {
            eqBandLevels = Array(repeating: 0, count: 9)
        }
        eqUserSlot = defaults.object(forKey: "eq_user_slot") as? Int ?? 0

        vizEnabled = defaults.object(forKey: "viz_enabled") as? Bool ?? true
        vizMode = defaults.string(forKey: "viz_mode") ?? "bars"
        vizOn = defaults.bool(forKey: "viz_on")
        lyricsTranslateOn = defaults.bool(forKey: "lyrics_translate_on")
        lyricsStaticMode = defaults.bool(forKey: "lyrics_static_mode")
        let storedCacheMb = defaults.object(forKey: "stream_cache_limit_mb") as? Int ?? 250
        streamCacheLimitMb = max(250, storedCacheMb)
        progressiveStreamingEnabled = defaults.object(forKey: "progressive_streaming_enabled") as? Bool ?? true

        deviceWaveformEnabled = defaults.bool(forKey: "device_waveform_enabled")
        realtimeWaveformEnabled = defaults.bool(forKey: "realtime_waveform_enabled")
        let storedExp = defaults.object(forKey: "waveform_exponent") as? Float ?? 1.5
        waveformExponent = max(0.7, min(2.0, storedExp))

        let storedOpacity = defaults.object(forKey: "widget_transparency") as? Int ?? 15
        widgetTransparency = max(0, min(100, storedOpacity))

        let colsAlb = defaults.object(forKey: "card_columns_album") as? Int ?? 3
        cardColumnsAlbum = max(1, min(8, colsAlb))
        let colsHome = defaults.object(forKey: "card_columns_home") as? Int ?? 3
        cardColumnsHome = max(1, min(8, colsHome))
        homeLayoutRaw = defaults.string(forKey: "home_layout") ?? Self.homeSectionKeys.map { "\($0):1" }.joined(separator: ",")
        artistAlbumsForm = defaults.string(forKey: "artist_albums_form") ?? "grid"
        libraryBrowseForm = defaults.string(forKey: "library_browse_form") ?? "grid"
        libraryListForm = defaults.string(forKey: "library_list_form") ?? "list"
        libraryRefreshSerial = defaults.bool(forKey: "library_refresh_serial")
        librarySort = defaults.string(forKey: "library_sort") ?? "recent"
        libraryView = defaults.string(forKey: "library_view") ?? "albums"
        playlistSectionForm = defaults.string(forKey: "playlist_section_form") ?? "grid"
        recentAlbumsPerLibrary = defaults.bool(forKey: "recent_albums_per_library")
        recentAlbumsSectionForm = defaults.string(forKey: "recent_albums_section_form") ?? "grid"
        let mask = defaults.object(forKey: "search_kinds_mask") as? Int ?? 7
        searchKindsMask = mask == 0 ? 7 : mask

        startNetworkMonitor()
    }

    // MARK: Derived

    var activeServer: ServerProfile? {
        guard !servers.isEmpty else { return nil }
        let idx = max(0, min(servers.count - 1, activeServerIndex))
        return servers[idx]
    }

    var configured: Bool {
        guard let s = activeServer else { return false }
        return !s.trimmedURL.isEmpty && !s.username.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var serverUrl: String { activeServer?.trimmedURL ?? "" }
    var username: String { activeServer?.username.trimmingCharacters(in: .whitespaces) ?? "" }
    var password: String { activeServer?.password ?? "" }

    var serverKey: String {
        let raw = serverUrl.lowercased()
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    var currentOwnerKey: String? {
        guard configured else { return nil }
        return "\(serverUrl.lowercased())\n\(username)"
    }

    var bitrateKbps: Int {
        isUnmetered ? bitrateWifi : bitrateMobile
    }

    var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    func bumpDataRevision() {
        DispatchQueue.main.async { self.dataRevision += 1 }
    }

    // MARK: Server management (passwords stored in iOS Keychain)

    private func keychainAccount(url: String, username: String) -> String {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data("\(cleanUrl)\n\(cleanUser)".utf8))
        return "srv_" + digest.map { String(format: "%02x", $0) }.joined()
    }

    private func saveServers() {
        var sanitized: [ServerProfile] = []
        sanitized.reserveCapacity(servers.count)
        for srv in servers {
            let acct = keychainAccount(url: srv.trimmedURL, username: srv.username)
            if srv.password.isEmpty {
                KeychainStore.delete(account: acct)
            } else {
                KeychainStore.set(srv.password, account: acct)
            }
            var copy = srv
            copy.password = ""
            sanitized.append(copy)
        }
        if let data = try? JSONEncoder().encode(sanitized),
           let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: "servers")
        }
    }

    func addServer(_ profile: ServerProfile) {
        var cleaned = profile
        cleaned.url = profile.trimmedURL
        cleaned.username = profile.username.trimmingCharacters(in: .whitespaces)
        servers.append(cleaned)
        activeServerIndex = servers.count - 1
        bumpDataRevision()
    }

    func updateServer(at index: Int, with profile: ServerProfile) {
        guard servers.indices.contains(index) else { return }
        let old = servers[index]
        var cleaned = profile
        cleaned.url = profile.trimmedURL
        cleaned.username = profile.username.trimmingCharacters(in: .whitespaces)
        let oldAcct = keychainAccount(url: old.trimmedURL, username: old.username)
        let newAcct = keychainAccount(url: cleaned.trimmedURL, username: cleaned.username)
        if oldAcct != newAcct {
            KeychainStore.delete(account: oldAcct)
        }
        servers[index] = cleaned
        bumpDataRevision()
    }

    func removeServer(at index: Int) {
        guard servers.indices.contains(index) else { return }
        let removed = servers.remove(at: index)
        KeychainStore.delete(account: keychainAccount(url: removed.trimmedURL, username: removed.username))
        activeServerIndex = servers.isEmpty ? 0 : min(activeServerIndex, servers.count - 1)
        bumpDataRevision()
    }

    func switchServer(to index: Int) {
        guard servers.indices.contains(index) else { return }
        activeServerIndex = index
        bumpDataRevision()
    }

    // MARK: Login & TOTP Records

    private func loginRecordKey(url: String, user: String) -> String {
        let base = url.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let digest = SHA256.hash(data: Data("\(base)\n\(user)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    func loginSuccessAt(url: String? = nil, user: String? = nil) -> Int64 {
        let u = url ?? serverUrl
        let usr = user ?? username
        guard !u.isEmpty, !usr.isEmpty else { return 0 }
        let dict = defaults.dictionary(forKey: "login_success_at") as? [String: Int64] ?? [:]
        return dict[loginRecordKey(url: u, user: usr)] ?? 0
    }

    func recordLoginSuccess(url: String, user: String) {
        var dict = defaults.dictionary(forKey: "login_success_at") as? [String: Int64] ?? [:]
        dict[loginRecordKey(url: url, user: user)] = Int64(Date().timeIntervalSince1970 * 1000)
        defaults.set(dict, forKey: "login_success_at")
    }

    func clearLoginSuccess(url: String, user: String) {
        var dict = defaults.dictionary(forKey: "login_success_at") as? [String: Int64] ?? [:]
        dict.removeValue(forKey: loginRecordKey(url: url, user: user))
        defaults.set(dict, forKey: "login_success_at")
    }

    func recordTotpTrusted(url: String, user: String) {
        var dict = defaults.dictionary(forKey: "totp_trusted_at") as? [String: Int64] ?? [:]
        let key = "\(url.trimmingCharacters(in: CharacterSet(charactersIn: "/")))\n\(user)"
        dict[key] = Int64(Date().timeIntervalSince1970 * 1000)
        defaults.set(dict, forKey: "totp_trusted_at")
    }

    func totpTrustedAt(url: String, user: String) -> Int64 {
        let dict = defaults.dictionary(forKey: "totp_trusted_at") as? [String: Int64] ?? [:]
        let key = "\(url.trimmingCharacters(in: CharacterSet(charactersIn: "/")))\n\(user)"
        return dict[key] ?? 0
    }

    // MARK: Home Layout

    struct HomeSectionEntry: Identifiable, Equatable {
        let key: String
        var visible: Bool
        var id: String { key }

        var title: String {
            switch key {
            case "quick_picks": return "빠른 선곡"
            case "playlists": return "재생목록"
            case "system": return "믹스와 차트"
            case "preferred": return "선호 아티스트"
            case "recent_albums": return "최근 추가된 앨범"
            default: return key
            }
        }
    }

    var homeLayout: [HomeSectionEntry] {
        var result: [HomeSectionEntry] = []
        var seen = Set<String>()
        for part in homeLayoutRaw.split(separator: ",") {
            let pair = part.split(separator: ":")
            guard let k = pair.first.map(String.init), Self.homeSectionKeys.contains(k), !seen.contains(k) else { continue }
            let vis = pair.count > 1 ? pair[1] != "0" : true
            result.append(HomeSectionEntry(key: k, visible: vis))
            seen.insert(k)
        }
        for k in Self.homeSectionKeys where !seen.contains(k) {
            result.append(HomeSectionEntry(key: k, visible: true))
        }
        return result
    }

    func setHomeLayout(_ entries: [HomeSectionEntry]) {
        homeLayoutRaw = entries.map { "\($0.key):\($0.visible ? 1 : 0)" }.joined(separator: ",")
        bumpDataRevision()
    }

    // MARK: Recent Album Libraries (per server)

    private var serverHash: String {
        var hash: UInt64 = 14695981039346656037
        for byte in serverUrl.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash, radix: 16)
    }

    private func recentLibsKey() -> String {
        "recent_albums_libraries_\(serverHash)"
    }

    func recentAlbumLibraryOrder() -> [(id: String, visible: Bool)] {
        guard let raw = defaults.string(forKey: recentLibsKey()), !raw.isEmpty else { return [] }
        return raw.split(separator: ",").compactMap { item in
            let parts = item.split(separator: ":")
            guard parts.count >= 2 else { return nil }
            let visible = parts.last != "0"
            let fedId = parts.dropLast().joined(separator: ":")
            return (fedId, visible)
        }
    }

    func setRecentAlbumLibraryOrder(_ list: [(id: String, visible: Bool)]) {
        let raw = list.map { "\($0.id):\($0.visible ? 1 : 0)" }.joined(separator: ",")
        defaults.set(raw, forKey: recentLibsKey())
        bumpDataRevision()
    }

    // MARK: Search Preferences (per server)

    func searchExpand() -> Bool {
        defaults.object(forKey: "search_expand_\(serverHash)") as? Bool ?? true
    }
    func setSearchExpand(_ value: Bool) {
        defaults.set(value, forKey: "search_expand_\(serverHash)")
    }

    func searchSort() -> String {
        defaults.string(forKey: "search_sort_\(serverHash)") ?? Self.searchSortPopular
    }
    func setSearchSort(_ value: String) {
        defaults.set(value, forKey: "search_sort_\(serverHash)")
    }

    func searchUnified() -> Bool {
        defaults.object(forKey: "search_unified_\(serverHash)") as? Bool ?? true
    }
    func setSearchUnified(_ value: Bool) {
        defaults.set(value, forKey: "search_unified_\(serverHash)")
    }

    func searchExcludedLibIds() -> Set<String> {
        guard let raw = defaults.string(forKey: "search_lib_excluded_ids_\(serverHash)"), !raw.isEmpty else {
            return []
        }
        return Set(raw.split(separator: ",").map(String.init))
    }
    func setSearchExcludedLibIds(_ ids: Set<String>) {
        defaults.set(ids.sorted().joined(separator: ","), forKey: "search_lib_excluded_ids_\(serverHash)")
    }

    // MARK: EQ User Slots

    func eqUserLevels(slot: Int) -> [Int]? {
        let key = slot == 0 ? "eq_user_levels_1" : "eq_user_levels_2"
        guard let csv = defaults.string(forKey: key), !csv.isEmpty else { return nil }
        let levels = csv.split(separator: ",").compactMap { Int($0) }
        return levels.count == 9 ? levels : nil
    }

    func setEqUserLevels(slot: Int, levels: [Int]) {
        let key = slot == 0 ? "eq_user_levels_1" : "eq_user_levels_2"
        defaults.set(levels.map(String.init).joined(separator: ","), forKey: key)
    }

    // MARK: Network Monitor

    func onNetworkAvailable(_ callback: @escaping () -> Void) {
        networkAvailableCallbacks.append(callback)
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let connected = path.status == .satisfied
            let unmetered = !path.isExpensive && !path.isConstrained
            DispatchQueue.main.async {
                let becameOnline = !self.isConnected && connected
                self.isConnected = connected
                self.isUnmetered = unmetered
                if becameOnline {
                    self.networkAvailableCallbacks.forEach { $0() }
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    private static func keychainAccountStatic(url: String, username: String) -> String {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data("\(cleanUrl)\n\(cleanUser)".utf8))
        return "srv_" + digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Minimal iOS Keychain helper for server credentials (device-only, accessible after first unlock).
private enum KeychainStore {
    private static let service = "com.jassmusic.shyniamp.ios.servers"

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            attrs.forEach { addQuery[$0.key] = $0.value }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
