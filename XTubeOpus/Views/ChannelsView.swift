import SwiftUI

struct ChannelsView: View {
    @Environment(AppModel.self) private var model
    @State private var filterText = ""
    @State private var isAddingChannel = false
    @State private var following = FollowingList()

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.gridSpacing, alignment: .top), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                HStack(spacing: 28) {
                    TextField("Filter channels", text: $filterText)
                        .frame(maxWidth: 760)
                        .autocorrectionDisabled()
                    Button { isAddingChannel = true } label: { Label("Add Channel", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle())
                    Spacer()
                    RefreshButton(isRefreshing: isRefreshing, identifier: "channels.refresh") { await refresh() }
                }
                .focusSection()

                section("Your Channels", channels: matching(model.feeds.subscriptions), emptyText: "No channels match.") { channel in
                    ChannelCard(channel: channel) { model.open(channel) }
                        .contextMenu {
                            Button("Unsubscribe", systemImage: "minus.circle", role: .destructive) {
                                model.feeds.unsubscribe(from: channel)
                            }
                        }
                }

                if model.account.isSignedIn { followingSection }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .horizontal)
        .task(id: model.account.account?.handle) {
            following.reset()
            if model.account.isSignedIn { await following.loadMore(from: model.client) }
        }
        .sheet(isPresented: $isAddingChannel) { AddChannelView() }
    }

    private var isRefreshing: Bool {
        model.feeds.isRefreshing || following.isLoading
    }

    /// Reloads every channel's videos, which also updates names and pictures, and the list of accounts followed on X.
    private func refresh() async {
        async let channels: Void = model.feeds.refreshAll(force: true)
        if model.account.isSignedIn { await following.reload(from: model.client) }
        await channels
    }

    private func matching(_ channels: [XChannel]) -> [XChannel] {
        let query = filterText.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        guard !query.isEmpty else { return channels }
        return channels.filter { $0.id.contains(query) || $0.displayName.lowercased().contains(query) }
    }

    private var followingSection: some View {
        VStack(spacing: 40) {
            section(
                "From Your X Following", detail: "Press to add or remove",
                channels: matching(following.channels),
                emptyText: following.isLoading ? "Loading the accounts you follow…" : following.error ?? "No accounts match."
            ) { channel in
                let isSubscribed = model.feeds.isSubscribed(channel)
                ChannelCard(channel: channel, isAdded: isSubscribed) {
                    if isSubscribed {
                        model.feeds.unsubscribe(from: channel)
                    } else {
                        model.feeds.subscribe(to: channel)
                    }
                }
                .contextMenu {
                    Button("Open Channel", systemImage: "person.crop.circle") { model.open(channel) }
                }
            }
            if following.hasMore || following.error != nil {
                Button {
                    Task { await following.loadMore(from: model.client) }
                } label: {
                    HStack(spacing: 16) {
                        if following.isLoading { ProgressView() }
                        Text(following.error == nil ? "Show More Accounts" : "Try Again")
                    }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
    }

    private func section<Card: View>(
        _ title: String, detail: String? = nil, channels: [XChannel], emptyText: String,
        @ViewBuilder card: @escaping (XChannel) -> Card
    ) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            SectionTitle(text: title, detail: detail)
            if channels.isEmpty {
                Text(emptyText).font(.body).foregroundStyle(Theme.secondaryText)
            } else {
                LazyVGrid(columns: Self.columns, spacing: Theme.gridSpacing) {
                    ForEach(channels, content: card)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }
}

/// The accounts someone follows on X, loaded a page at a time.
@MainActor
@Observable
final class FollowingList {
    private(set) var channels: [XChannel] = []
    private(set) var isLoading = false
    private(set) var error: String?
    private var cursor: String?
    private var hasLoaded = false

    var hasMore: Bool { cursor != nil }

    func reset() {
        channels = []
        cursor = nil
        error = nil
        hasLoaded = false
    }

    /// Starts the list over from the first page. The accounts on screen stay until the new first page arrives.
    func reload(from client: XClient) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let page = try await client.followedAccounts(cursor: nil)
            var seen = Set<XChannel.ID>()
            channels = page.channels.filter { seen.insert($0.id).inserted }
            cursor = page.nextCursor
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadMore(from client: XClient) async {
        guard !isLoading, !hasLoaded || cursor != nil else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let page = try await client.followedAccounts(cursor: cursor)
            var seen = Set(channels.map(\.id))
            channels += page.channels.filter { seen.insert($0.id).inserted }
            cursor = page.nextCursor
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ChannelCard: View {
    let channel: XChannel
    /// `nil` when the card isn't for adding or removing.
    var isAdded: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                Avatar(channel: channel, diameter: 150)
                VStack(spacing: 5) {
                    HStack(spacing: 10) {
                        Text(channel.displayName).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        if channel.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                                .accessibilityLabel("Verified")
                        }
                    }
                    Text(channel.atHandle).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    Text(channel.followerCount.map { "\(DisplayFormat.count($0)) followers" } ?? " ")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.vertical, 32)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                if let isAdded {
                    Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                        .font(.system(size: 38))
                        .foregroundStyle(isAdded ? Theme.success : Theme.secondaryText)
                        .padding(20)
                        .accessibilityLabel(isAdded ? "Added" : "Not added")
                }
            }
        }
        .buttonStyle(CardButtonStyle())
    }
}

/// Looks up any public account by handle.
struct AddChannelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var result: XChannel?
    @State private var message: String?
    @State private var isSearching = false

    var body: some View {
        VStack(spacing: 36) {
            VStack(spacing: 12) {
                Text("Add a Channel").font(.title2.weight(.bold))
                Text("Enter the handle of any public X account.")
                    .font(.body)
                    .foregroundStyle(Theme.secondaryText)
            }
            TextField("@handle", text: $input)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(maxWidth: 800)
                .onSubmit { Task { await find() } }

            if let result {
                ChannelCard(channel: result, isAdded: model.feeds.isSubscribed(result)) {
                    model.feeds.subscribe(to: result)
                    dismiss()
                }
                .frame(width: 460)
            } else if isSearching {
                ProgressView()
            } else if let message {
                Text(message).font(.body).foregroundStyle(Theme.warning)
            }

            HStack(spacing: 28) {
                Button("Find Account") { Task { await find() } }
                    .disabled(input.isEmpty || isSearching)
                Button("Cancel") { dismiss() }
            }
            .buttonStyle(PillButtonStyle())
        }
        .padding(80)
        .frame(minWidth: 1100, minHeight: 760)
        .cinemaBackground()
    }

    private func find() async {
        result = nil
        guard let handle = XChannel.parseHandle(input) else {
            message = "Handles use only letters, numbers, and underscores."
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            result = try await model.client.channel(handle: handle)
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}
