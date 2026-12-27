# Xube

**Xube** shows videos and live broadcasts from X on your Apple TV. A companion iPhone app signs the Apple TV in to your X account by scanning a QR code on the TV, over your own Wi-Fi. Xube talks to X the same way the X website does, so there are no X API keys and no X API fees.

Xube is open source. You build it yourself in Xcode and install it on your own devices.

| App | Target / scheme | Platform | Bundle ID |
| --- | --- | --- | --- |
| Xube for Apple TV | `XTubeOpus` | tvOS 17 or later | `com.electricrob.XTubeOpus` |
| Xube for iPhone | `XTubeOpusCompanion` | iOS 17 or later | `com.electricrob.XTubeOpusCompanion` |

The project and target names still say `XTubeOpus`. The name shown on your Apple TV and iPhone is **Xube**.

## What you need

- A Mac with Xcode (Xcode 16 or later).
- An Apple ID. A free Apple ID works.
- An Apple TV (tvOS 17 or later) and an iPhone (iOS 17 or later), both on the same Wi-Fi network.
- A USB-C or network pairing between the Mac and each device, set up in Xcode.

## Setup

1. **Get the code and open the project.**

   ```sh
   git clone https://github.com/robford37/Xube.git
   cd Xube
   open XTubeOpus.xcodeproj
   ```

   (You can also download the ZIP from GitHub and open `XTubeOpus.xcodeproj`.)

2. **Choose your signing team.** In Xcode, click the project `XTubeOpus` in the left sidebar, then select a target under **TARGETS**. Open **Signing & Capabilities** and pick your own Apple ID under **Team**. Do this for both `XTubeOpus` (Apple TV) and `XTubeOpusCompanion` (iPhone). If you have never added your Apple ID, go to **Xcode > Settings > Accounts** and add it first.

   If Xcode says the bundle identifier is unavailable or already taken, change the prefix `com.electricrob.` to something unique to you, for example `com.yourname.XTubeOpus` and `com.yourname.XTubeOpusCompanion`. Keep the two bundle IDs different from each other.

3. **Connect your devices and run.** Pair your Apple TV and iPhone with Xcode (**Window > Devices and Simulators**). Turn on Developer Mode on each device if it asks (**Settings > Privacy & Security > Developer Mode**). Then:
   - Pick the **XTubeOpus** scheme and your Apple TV as the destination, and press **Run** (⌘R).
   - Pick the **XTubeOpusCompanion** scheme and your iPhone as the destination, and press **Run** (⌘R).

   The first time you run an app signed with a new Apple ID, the device may say the developer is not trusted. On the device, open **Settings > General > VPN & Device Management**, select your Apple ID, and tap **Trust**.

4. **Show the QR code on the Apple TV.** Open **Xube** on your Apple TV and go to the **Sign In** tab. It shows a QR code and a pairing code.

5. **Sign in on the iPhone and pair.** Open **Xube** on your iPhone and sign in to X on the X login page. Then scan the QR code on the Apple TV, or pick your Apple TV under **Nearby** (it appears when both devices are on the same Wi-Fi). Allow camera and local network access when iOS asks. The iPhone sends your X session to the Apple TV, and the TV signs in.

   You can also scan the TV's QR code with the iPhone Camera app. It opens a page served by the TV that can open the Xube iPhone app.

6. **Free Apple ID note.** Apps signed with a free Apple ID stop opening after 7 days. To renew, connect the device to the Mac, open the project in Xcode, and press **Run** (⌘R) again. Your sign-in and settings stay. A paid Apple Developer account signs apps for 1 year.

## Using Xube on Apple TV

- **Home** shows videos from your channels, and your Following feed once you are signed in.
- **Live** shows live broadcasts.
- **Channels** lists the channels you follow in Xube. Open a channel to see its videos.
- **Refresh**: Home and Live have a standalone **Refresh** button at the top right, below the tab bar, next to a line such as "Updated just now". Channels and each channel's page keep **Refresh** in their header. Select it with the Siri Remote to reload that feed. While it works, the button shows a spinner and "Refreshing…".
- **Back during playback**: while the video info and playback controls are showing, the first Back (Menu) press on the Siri Remote hides them and the video keeps playing full screen. Back leaves the video only when they are already hidden.
- **Search** finds channels and videos. **Library** holds saved videos and watch history. **Settings** has playback options and can reset the channel list.

The Apple TV works without an account. Signing in adds the Following feed and full channel histories.

The default channels are SpaceX, Tesla, Elon Musk, and ElectricRob. You can add or remove channels, and **Settings** can reset the list.

## Privacy and network notes

- Your X password is typed only into X's own login page on the iPhone. Xube never sees it.
- The iPhone reads the X session cookies after you sign in and sends them to the Apple TV over plain HTTP on your home network. Pair on a Wi-Fi network you trust.
- The Apple TV accepts a sign-in only while nobody is signed in, and replaces its pairing code after eight wrong guesses. The iPhone app sends a session only to local network addresses.
- Both apps keep the session in the Keychain.

## Tests

From the command line, using any installed simulator:

```sh
xcodebuild test -project XTubeOpus.xcodeproj -scheme XTubeOpus -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)'
xcodebuild test -project XTubeOpus.xcodeproj -scheme XTubeOpusCompanion -destination 'platform=iOS Simulator,name=iPhone 17'
```

The `XTubeOpus` scheme runs the unit tests (`XTubeOpusTests`) and the UI tests (`XTubeOpusUITests`), which drive the Siri Remote in the Simulator.

Use simulator names that exist on your Mac (`xcrun simctl list devices available`). The Simulator has no camera, so the iPhone scanner accepts a pasted pairing address instead.

## How it is organized

- `Shared/`: compiled into both apps. Pairing links and codes, HTTP messages, X sessions, Keychain.
- `XTubeOpus/Services/`: `XClient` talks to X, `XPayloadParser` turns replies into models, `VideoDeduplicator` merges and sorts.
- `XTubeOpus/Pairing/`: the TV's web server and its page.
- `XTubeOpus/Stores/`, `Player/`, `Views/`: app state, playback, and interface.
- `XTubeOpusCompanion/`: X login, QR scanner, Bonjour browser, and the connection to the TV.

X's web API is private and changes without notice. The query IDs are at the bottom of `XClient.swift` and the feature flags are in `XFeatures.swift`. Update those when a timeline stops loading.

`Scripts/generate_icons.py` redraws the icons (needs Pillow). `Scripts/generate_project.py` rebuilds the Xcode project after files are added outside Xcode.

## License

MIT. See [LICENSE](LICENSE).

Xube is not affiliated with X Corp.
