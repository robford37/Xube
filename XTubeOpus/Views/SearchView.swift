import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var localVideos: [XVideo] = []
    @State private var remote = RemoteResult.none

    private enum RemoteResult: Equatable {
        case none
        case searching
        case channel(XChannel)
        case video(XVideo)
        case failed(String)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 56) {
                if trimmedQuery.isEmpty {
                    StatusMessage(
                        symbol: "magnifyingglass", title: "Search Xube",
                        detail: "Find a loaded video by its words, open any account by @handle, or paste the link to an X post."
                    )
                } else {
                    remoteSection
                    if !localVideos.isEmpty {
                        VStack(alignment: .leading, spacing: 30) {
                            SectionTitle(text: "Videos", detail: "From channels you’ve loaded")
                            VideoGrid(videos: localVideos)
                        }
                    } else if remote == .none {
                        StatusMessage(symbol: "film", title: "No matches", detail: "Try fewer words, or an exact @handle.")
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .searchable(text: $query, prompt: "Videos, @handle, or X post link")
        .autocorrectionDisabled()
        .task(id: query) { await search() }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder
    private var remoteSection: some View {
        switch remote {
        case .none:
            EmptyView()
        case .searching:
            HStack(spacing: 20) {
                ProgressView()
                Text("Looking on X").foregroundStyle(Theme.secondaryText)
            }
        case .channel(let channel):
            VStack(alignment: .leading, spacing: 30) {
                SectionTitle(text: "Channel")
                ChannelCard(channel: channel) { model.open(channel) }.frame(width: 410)
            }
            .focusSection()
        case .video(let video):
            VStack(alignment: .leading, spacing: 30) {
                SectionTitle(text: "Post")
                VideoCard(video: video, queue: [video]).frame(width: 560)
            }
            .focusSection()
        case .failed(let message):
            Text(message).font(.body).foregroundStyle(Theme.warning)
        }
    }

    private func search() async {
        let query = trimmedQuery
        localVideos = model.feeds.search(query.hasPrefix("@") ? String(query.dropFirst()) : query)
        remote = .none
        let target = SearchTarget(query)
        guard target != .text else { return }

        // The on-screen keyboard changes the text one letter at a time.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        remote = .searching
        let result = await resolve(target)
        guard !Task.isCancelled else { return }
        remote = result
    }

    private func resolve(_ target: SearchTarget) async -> RemoteResult {
        do {
            switch target {
            case .text:
                return .none
            case .post(let id):
                guard let video = try await model.client.video(postID: id) else { return .failed("That post doesn’t have a video.") }
                return .video(video)
            case .handle(let handle, let isExplicit):
                do {
                    return .channel(try await model.client.channel(handle: handle))
                } catch where !isExplicit {
                    // A plain word that happens to look like a handle isn't worth an error.
                    return .none
                }
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
