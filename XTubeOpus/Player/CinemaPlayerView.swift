import AVKit
import SwiftUI
import UIKit

struct CinemaPlayerView: View {
    @State private var controller: PlayerController
    private let library: LibraryStore
    private let onExit: () -> Void

    init(queue: PlaybackQueue, model: AppModel, onExit: @escaping () -> Void) {
        _controller = State(initialValue: PlayerController(
            queue: queue, client: model.client, library: model.library, preferences: model.preferences
        ))
        library = model.library
        self.onExit = onExit
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerHost(
                controller: controller,
                video: controller.video,
                clipIndex: controller.clipIndex,
                nextVideoID: controller.nextVideo?.id,
                isUpNextVisible: controller.upNext != nil,
                isSaved: library.isSaved(controller.video),
                onToggleSaved: { library.toggleSaved(controller.video) },
                onExit: onExit
            )
            .ignoresSafeArea()
            .disabled(isFailed)

            overlay
        }
        .animation(.easeOut(duration: 0.3), value: controller.upNext?.video.id)
        .onExitCommand(perform: onExit)
        .onAppear {
            controller.onFinished = onExit
            controller.start()
        }
        .onDisappear { controller.stop() }
    }

    private var isFailed: Bool {
        if case .failed = controller.status { return true }
        return false
    }

    @ViewBuilder
    private var overlay: some View {
        switch controller.status {
        case .loading:
            VStack(spacing: 28) {
                ProgressView().scaleEffect(1.6)
                Text(controller.video.title)
                    .font(.headline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: 1100)
            }
        case .failed(let message):
            PlaybackErrorView(
                message: message,
                hasNext: controller.nextVideo != nil,
                onRetry: { controller.retry() },
                onNext: { controller.playNext() },
                onExit: onExit
            )
        case .playing:
            if let upNext = controller.upNext {
                UpNextCard(upNext: upNext)
                    // Clears the native Play Now and Cancel buttons underneath.
                    .padding(.bottom, 190)
                    .padding(.trailing, 80)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }
}

private struct UpNextCard: View {
    let upNext: PlayerController.UpNext

    var body: some View {
        HStack(spacing: 24) {
            VideoThumbnail(video: upNext.video)
                .frame(width: 256)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text("Up next in \(upNext.secondsRemaining)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.default, value: upNext.secondsRemaining)
                Text(upNext.video.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text(upNext.video.author.displayName)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(width: 380, alignment: .leading)
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct PlaybackErrorView: View {
    let message: String
    let hasNext: Bool
    let onRetry: () -> Void
    let onNext: () -> Void
    let onExit: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "play.slash")
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(Theme.secondaryText)
            Text("Can’t play this video").font(.title2.weight(.bold))
            Text(message)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 900)
            HStack(spacing: 28) {
                Button("Try Again", action: onRetry)
                if hasNext { Button("Play Next", action: onNext) }
                Button("Close", action: onExit)
            }
            .buttonStyle(PillButtonStyle())
            .padding(.top, 16)
        }
    }
}

// MARK: - UIKit

private struct PlayerHost: UIViewControllerRepresentable {
    let controller: PlayerController
    let video: XVideo
    let clipIndex: Int
    let nextVideoID: String?
    let isUpNextVisible: Bool
    let isSaved: Bool
    let onToggleSaved: () -> Void
    let onExit: () -> Void

    /// What the native controls currently show. Rebuilding a menu closes it, so that only happens on a change.
    struct ControlState: Equatable {
        let videoID: String
        let clipIndex: Int
        let nextVideoID: String?
        let isUpNextVisible: Bool
        let isSaved: Bool
    }

    final class Coordinator {
        var controls: ControlState?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> PlayerContainerController {
        PlayerContainerController(player: controller.player, onExit: onExit)
    }

    func updateUIViewController(_ container: PlayerContainerController, context: Context) {
        let controls = ControlState(
            videoID: video.id, clipIndex: clipIndex, nextVideoID: nextVideoID,
            isUpNextVisible: isUpNextVisible, isSaved: isSaved
        )
        guard controls != context.coordinator.controls else { return }
        context.coordinator.controls = controls
        container.playerController.transportBarCustomMenuItems = menuItems()
        container.playerController.contextualActions = isUpNextVisible ? upNextActions() : []
    }

    private func menuItems() -> [UIMenuElement] {
        var items: [UIMenuElement] = [
            UIAction(
                title: isSaved ? "Remove from Watch Later" : "Watch Later",
                image: UIImage(systemName: isSaved ? "bookmark.fill" : "bookmark")
            ) { _ in onToggleSaved() }
        ]
        if video.clips.count > 1 {
            let clips = video.clips.indices.map { index in
                UIAction(
                    title: "Clip \(index + 1)",
                    subtitle: video.clips[index].duration.map(DisplayFormat.duration),
                    state: index == clipIndex ? .on : .off
                ) { [controller] _ in controller.selectClip(index) }
            }
            items.append(UIMenu(
                title: "Clip \(clipIndex + 1) of \(video.clips.count)",
                image: UIImage(systemName: "square.stack"),
                options: .singleSelection,
                children: clips
            ))
        }
        if nextVideoID != nil {
            items.append(UIAction(title: "Play Next", image: UIImage(systemName: "forward.end")) { [controller] _ in
                controller.playNext()
            })
        }
        return items
    }

    /// Native actions take focus on their own, which an overlay on top of the player can't do.
    private func upNextActions() -> [UIAction] {
        [
            UIAction(title: "Play Now", image: UIImage(systemName: "play.fill")) { [controller] _ in controller.playNext() },
            UIAction(title: "Cancel", image: UIImage(systemName: "xmark")) { [controller] _ in controller.dismissUpNext() }
        ]
    }
}

/// Hosts the system player and claims the Menu/Back button.
///
/// Left alone, the first press only hides the transport bar and a second one is needed to leave.
/// Here a gesture recognizer that every other Menu recognizer must wait for makes one press always enough.
final class PlayerContainerController: UIViewController, UIGestureRecognizerDelegate {
    let playerController = AVPlayerViewController()
    private let onExit: () -> Void

    init(player: AVPlayer, onExit: @escaping () -> Void) {
        self.onExit = onExit
        super.init(nibName: nil, bundle: nil)
        playerController.player = player
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        addChild(playerController)
        playerController.view.frame = view.bounds
        playerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerController.view)
        playerController.didMove(toParent: self)

        let menuPress = UITapGestureRecognizer(target: self, action: #selector(menuPressed))
        menuPress.allowedPressTypes = [Self.menuPressType]
        menuPress.delegate = self
        view.addGestureRecognizer(menuPress)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [playerController] }

    @objc private func menuPressed() {
        onExit()
    }

    private static let menuPressType = NSNumber(value: UIPress.PressType.menu.rawValue)

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        otherGestureRecognizer.allowedPressTypes.contains(Self.menuPressType)
    }

    // Reached when a press arrives through the responder chain instead of the recognizer.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard !presses.contains(where: { $0.type == .menu }) else { return }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard !presses.contains(where: { $0.type == .menu }) else { return onExit() }
        super.pressesEnded(presses, with: event)
    }
}
