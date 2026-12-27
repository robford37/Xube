#if DEBUG
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Observation

@MainActor
@Observable
final class UITestState {
    var requestCount = 0
}

enum UITestSupport {
    struct Setup {
        let client: XClient
        let storage: DefaultsStorage
        let state: UITestState
    }

    @MainActor
    static func makeSetup(arguments: [String] = ProcessInfo.processInfo.arguments) -> Setup? {
        guard let flagIndex = arguments.firstIndex(of: "-uiTestMode"),
              arguments.indices.contains(flagIndex + 1) else {
            return nil
        }
        let mode = arguments[flagIndex + 1]
        let state = UITestState()

        let suite = "com.electricrob.XTubeOpus.uiTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let storage = DefaultsStorage(defaults)

        let spaceX = XChannel(
            handle: "SpaceX", displayName: "SpaceX", userID: "34743251",
            avatarURL: nil, isVerified: true
        )
        let nasa = XChannel(
            handle: "NASA", displayName: "NASA", userID: "11348282",
            avatarURL: nil, isVerified: true
        )
        storage.save([spaceX, nasa], key: "feed.subscriptions")

        let sampleVideoURL = mode == "playback" ? UITestMediaGenerator.ensureSampleVideoURL() : nil

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UITestURLProtocol.self]
        UITestURLProtocol.configure(mode: mode, sampleVideoURL: sampleVideoURL) {
            Task { @MainActor in
                state.requestCount += 1
            }
        }
        let session = URLSession(configuration: config)
        let client = XClient(session: session)
        return Setup(client: client, storage: storage, state: state)
    }
}

/// Generates a lightweight, real 60-second H.264 MP4 in the app's temp directory for deterministic UI playback tests.
private enum UITestMediaGenerator {
    static func ensureSampleVideoURL() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("xube-uitest-sample-60s.mp4")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        let width = 640
        let height = 360
        let durationSeconds = 60

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        for second in 0..<durationSeconds {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.005)
            }
            var maybeBuffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybeBuffer)
            }
            guard let pixelBuffer = maybeBuffer else { break }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer),
               let ctx = CGContext(
                   data: base,
                   width: width,
                   height: height,
                   bitsPerComponent: 8,
                   bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                   space: colorSpace,
                   bitmapInfo: bitmapInfo
               ) {
                // Deep cinema blue/teal backdrop with a moving cyan progress accent so screenshots clearly show playback.
                ctx.setFillColor(red: 0.06, green: 0.11, blue: 0.20, alpha: 1.0)
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

                ctx.setFillColor(red: 0.10, green: 0.22, blue: 0.36, alpha: 1.0)
                ctx.fill(CGRect(x: 40, y: 50, width: width - 80, height: height - 100))

                let progress = CGFloat(second) / CGFloat(durationSeconds)
                let barX = 60 + progress * CGFloat(width - 160)
                ctx.setFillColor(red: 0.18, green: 0.78, blue: 0.96, alpha: 1.0)
                ctx.fill(CGRect(x: barX, y: CGFloat(height / 2 - 24), width: 40, height: 48))
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            let pts = CMTime(value: CMTimeValue(second), timescale: 1)
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }

        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        return writer.status == .completed ? url : nil
    }
}

private final class UITestURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var mode = "populated"
    private static var sampleVideoURL: URL?
    private static var onTimelineRequest: (@Sendable () -> Void)?
    private static var timelineCalls = 0

    static func configure(
        mode: String,
        sampleVideoURL: URL?,
        onTimelineRequest: @escaping @Sendable () -> Void
    ) {
        lock.withLock {
            self.mode = mode
            self.sampleVideoURL = sampleVideoURL
            self.onTimelineRequest = onTimelineRequest
            self.timelineCalls = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(string: "https://x.com")!
        let path = url.path

        if path.hasSuffix("guest/activate.json") {
            respond(url: url, status: 200, body: Data(#"{"guest_token":"uitest-token"}"#.utf8))
            return
        }

        let (currentMode, currentSampleURL, callNumber, callback) = Self.lock.withLock {
            () -> (String, URL?, Int, (@Sendable () -> Void)?) in
            if path.contains("broadcasts/show.json") || path.contains("live_video_stream/status/") {
                return (Self.mode, Self.sampleVideoURL, Self.timelineCalls, nil)
            }
            Self.timelineCalls += 1
            return (Self.mode, Self.sampleVideoURL, Self.timelineCalls, Self.onTimelineRequest)
        }

        if path.contains("broadcasts/show.json") {
            let json = """
            {
              "broadcasts": {
                "1liveuitest": {
                  "media_key": "28_uitest_live",
                  "state": "RUNNING"
                }
              }
            }
            """
            respond(url: url, status: 200, body: Data(json.utf8))
            return
        }

        if path.contains("live_video_stream/status/") {
            let streamURL = currentSampleURL?.absoluteString
                ?? "https://video.twimg.com/ext_tw_video/1900000000000000099/pu/vid/1920x1080/live.mp4"
            let json = """
            {
              "source": {
                "noRedirectPlaybackUrl": "\(streamURL)"
              }
            }
            """
            respond(url: url, status: 200, body: Data(json.utf8))
            return
        }

        callback?()

        let delaySeconds: TimeInterval
        switch currentMode {
        case "slowRefresh":
            // First two channel loads (SpaceX + NASA) are fast so the initial screen appears quickly;
            // subsequent manual refreshes sleep 1.4s so XCUITest can verify the refreshing state & no duplicate fetch.
            delaySeconds = callNumber > 12 ? 0.8 : 0.02
        case "slowInitialLoad":
            delaySeconds = 1.2
        default:
            delaySeconds = 0.02
        }

        let body: Data
        if currentMode == "empty" {
            body = Self.timelineJSON(entries: [])
        } else {
            let isNASA = url.absoluteString.contains("11348282")
            let handle = isNASA ? "NASA" : "SpaceX"
            let name = isNASA ? "NASA" : "SpaceX"
            let userID = isNASA ? "11348282" : "34743251"
            let baseID = isNASA ? 2_000_000_000_000_000_000 : 1_900_000_000_000_000_000
            var entries = (0..<4).map { idx in
                let videoURL = currentSampleURL?.absoluteString
                    ?? "https://video.twimg.com/ext_tw_video/\(baseID + idx)/pu/vid/\(idx == 0 ? 3840 : 1920)x\(idx == 0 ? 2160 : 1080)/video.mp4"
                return Self.videoEntryJSON(
                    tweetID: "\(baseID + idx)",
                    userID: userID,
                    handle: handle,
                    displayName: name,
                    text: "\(name) Flight Highlight \(idx + 1) — 4K Replay",
                    width: idx == 0 ? 3840 : 1920,
                    height: idx == 0 ? 2160 : 1080,
                    videoURL: videoURL
                )
            }
            if currentMode == "playback" && !isNASA {
                entries.insert(
                    Self.liveBroadcastEntryJSON(
                        tweetID: "1900000000000000099",
                        userID: userID,
                        handle: handle,
                        displayName: name,
                        title: "SpaceX Live Launch Stream"
                    ),
                    at: 0
                )
            }
            body = Self.timelineJSON(entries: entries)
        }

        DispatchQueue.global().asyncAfter(deadline: .now() + delaySeconds) {
            self.respond(url: url, status: 200, body: body)
        }
    }

    override func stopLoading() {}

    private func respond(url: URL, status: Int, body: Data) {
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func timelineJSON(entries: [String]) -> Data {
        let joined = entries.joined(separator: ",")
        let json = """
        {
          "data": {
            "user": {
              "result": {
                "timeline_v2": {
                  "timeline": {
                    "instructions": [
                      {
                        "type": "TimelineAddEntries",
                        "entries": [\(joined)]
                      }
                    ]
                  }
                }
              }
            }
          }
        }
        """
        return Data(json.utf8)
    }

    private static func videoEntryJSON(
        tweetID: String, userID: String, handle: String, displayName: String,
        text: String, width: Int, height: Int, videoURL: String
    ) -> String {
        """
        {
          "entryId": "tweet-\(tweetID)",
          "content": {
            "itemContent": {
              "tweet_results": {
                "result": {
                  "__typename": "Tweet",
                  "rest_id": "\(tweetID)",
                  "core": {
                    "user_results": {
                      "result": {
                        "rest_id": "\(userID)",
                        "is_blue_verified": true,
                        "legacy": {
                          "screen_name": "\(handle)",
                          "name": "\(displayName)"
                        }
                      }
                    }
                  },
                  "legacy": {
                    "id_str": "\(tweetID)",
                    "full_text": "\(text)",
                    "created_at": "Sun Dec 27 16:00:00 +0000 2026",
                    "extended_entities": {
                      "media": [
                        {
                          "type": "video",
                          "media_url_https": "https://pbs.twimg.com/ext_tw_video_thumb/\(tweetID)/pu/img/thumb.jpg",
                          "original_info": { "width": \(width), "height": \(height) },
                          "video_info": {
                            "duration_millis": 60000,
                            "variants": [
                              {
                                "bitrate": 8000000,
                                "content_type": "video/mp4",
                                "url": "\(videoURL)"
                              }
                            ]
                          }
                        }
                      ]
                    }
                  }
                }
              }
            }
          }
        }
        """
    }

    private static func liveBroadcastEntryJSON(
        tweetID: String, userID: String, handle: String, displayName: String, title: String
    ) -> String {
        """
        {
          "entryId": "tweet-\(tweetID)",
          "content": {
            "itemContent": {
              "tweet_results": {
                "result": {
                  "__typename": "Tweet",
                  "rest_id": "\(tweetID)",
                  "core": {
                    "user_results": {
                      "result": {
                        "rest_id": "\(userID)",
                        "is_blue_verified": true,
                        "legacy": {
                          "screen_name": "\(handle)",
                          "name": "\(displayName)"
                        }
                      }
                    }
                  },
                  "legacy": {
                    "id_str": "\(tweetID)",
                    "full_text": "\(title)",
                    "created_at": "Sun Dec 27 16:30:00 +0000 2026"
                  },
                  "card": {
                    "legacy": {
                      "name": "745291183405076480:broadcast",
                      "binding_values": [
                        { "key": "broadcast_id", "value": { "string_value": "1liveuitest" } },
                        { "key": "broadcast_media_key", "value": { "string_value": "28_uitest_live" } },
                        { "key": "broadcast_state", "value": { "string_value": "RUNNING" } },
                        { "key": "broadcast_title", "value": { "string_value": "\(title)" } },
                        { "key": "broadcast_width", "value": { "string_value": "1920" } },
                        { "key": "broadcast_height", "value": { "string_value": "1080" } }
                      ]
                    }
                  }
                }
              }
            }
          }
        }
        """
    }
}
#endif
