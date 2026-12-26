import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let saved = model.library.saved
        let history = model.library.history

        ScrollView {
            VStack(alignment: .leading, spacing: 64) {
                VStack(alignment: .leading, spacing: 30) {
                    SectionTitle(text: "Watch Later")
                    if saved.isEmpty {
                        StatusMessage(
                            symbol: "bookmark", title: "Nothing saved",
                            detail: "Press and hold on any video, then choose Watch Later."
                        )
                    } else {
                        VideoGrid(videos: saved)
                    }
                }
                VStack(alignment: .leading, spacing: 30) {
                    SectionTitle(text: "History")
                    if history.isEmpty {
                        StatusMessage(
                            symbol: "clock.arrow.circlepath", title: "No history",
                            detail: "Videos you watch show up here, ready to pick up where you left off."
                        )
                    } else {
                        LazyVGrid(columns: VideoGrid.columns, spacing: Theme.gridSpacing) {
                            ForEach(history) { entry in
                                VideoCard(
                                    video: entry.video, queue: history.map(\.video), progress: entry.progress,
                                    onRemove: { model.library.removeFromHistory(entry.video) }
                                )
                            }
                        }
                        .focusSection()
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .horizontal)
    }
}
