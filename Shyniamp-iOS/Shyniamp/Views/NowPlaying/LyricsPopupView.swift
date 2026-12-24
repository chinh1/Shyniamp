import SwiftUI

struct LyricsPopupView: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss

    @State private var text: String?
    @State private var format: String = ""
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("가사를 불러오는 중…")
                        .tint(ShyniTheme.accent)
                } else if let error {
                    Text(error)
                        .font(.system(size: 15.5))
                        .foregroundStyle(ShyniTheme.text2)
                } else if let text {
                    ScrollView {
                        Text(LrcParser.plainText(text))
                            .font(.system(size: 17.5))
                            .lineSpacing(6)
                            .foregroundStyle(ShyniTheme.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                    }
                } else {
                    Text("가사가 없습니다")
                        .font(.system(size: 15.5))
                        .foregroundStyle(ShyniTheme.text2)
                }
            }
            .background(ShyniTheme.bg)
            .navigationTitle(track.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !format.isEmpty {
                        Text(format.uppercased())
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(ShyniTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ShyniTheme.accent, lineWidth: 1))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .task {
                do {
                    let ref = LibRef.from(lib: track.lib, originKey: track.originKey)
                    if let best = try await ShyniApi.shared.fetchBestLyrics(ref: ref, itemId: track.itemId) {
                        text = best.text
                        format = best.format
                    }
                } catch {
                    self.error = "가사를 불러오지 못했습니다."
                }
                loading = false
            }
        }
    }
}
