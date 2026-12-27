import SwiftUI

struct PreferredArtistsView: View {
    @State private var artists: [PreferredArtist] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if loading {
                    ProgressView("불러오는 중…").tint(ShyniTheme.accent).frame(maxWidth: .infinity).padding(.vertical, 60)
                } else if artists.isEmpty {
                    Text("등록된 선호 아티스트가 없습니다.\n아티스트 화면에서 선호 아티스트로 등록할 수 있습니다.")
                        .font(.system(size: 15.5))
                        .foregroundStyle(ShyniTheme.text2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                        .padding(.horizontal, 24)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(artists) { artist in
                            HStack(spacing: 12) {
                                ShyniArtworkView(urlString: artist.thumbUrl, title: artist.title, isCircular: true)
                                    .frame(width: 52, height: 52)
                                Text(artist.title)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.text)
                                Spacer()
                                Button("해제") {
                                    Task { await remove(artist) }
                                }
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(ShyniTheme.error)
                            }
                            .padding(12)
                            .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .padding(.horizontal, 16)
                }

                Text("선호 아티스트 중 최대 4명을 무작위로 선정해 믹스를 구성합니다.\n없으면 모든 아티스트를 대상으로 구성합니다.")
                    .font(.system(size: 14))
                    .foregroundStyle(ShyniTheme.text2)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
            .padding(.top, 12)
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle("선호 아티스트")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            artists = (try? await ShyniApi.shared.fetchPreferredArtists()) ?? []
            loading = false
        }
    }

    private func remove(_ artist: PreferredArtist) async {
        do {
            artists = try await ShyniApi.shared.removePreferredArtist(code: artist.code)
            PrefsStore.shared.bumpDataRevision()
        } catch {
            ToastCenter.shared.show("해제에 실패했습니다.", isError: true)
        }
    }
}
