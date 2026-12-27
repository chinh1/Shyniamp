import SwiftUI

struct HomeLayoutView: View {
    @State private var entries: [PrefsStore.HomeSectionEntry] = PrefsStore.shared.homeLayout

    var body: some View {
        List {
            Section {
                Text("≡ 손잡이를 끌어 순서를 바꾸고, 체크를 해제하면 홈에서 숨깁니다. 최근 재생은 맨 위에 고정됩니다.")
                    .font(.system(size: 14.5))
                    .foregroundStyle(ShyniTheme.text2)
                    .listRowBackground(Color.clear)
            }

            Section {
                ForEach($entries) { $entry in
                    HStack(spacing: 12) {
                        Text(entry.title)
                            .font(.system(size: 16.5, weight: .medium))
                            .foregroundStyle(ShyniTheme.text.opacity(entry.visible ? 1.0 : 0.4))
                        Spacer()
                        Toggle("", isOn: $entry.visible)
                            .labelsHidden()
                            .tint(ShyniTheme.accent)
                            .onChange(of: entry.visible) { _, _ in
                                PrefsStore.shared.setHomeLayout(entries)
                            }
                    }
                }
                .onMove { from, to in
                    entries.move(fromOffsets: from, toOffset: to)
                    PrefsStore.shared.setHomeLayout(entries)
                }
            }
            Section {
                ShyniBottomSpacer(extra: 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("레이아웃")
        .navigationBarTitleDisplayMode(.inline)
    }
}
