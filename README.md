# ntfy Client

An unofficial macOS menu bar app for [ntfy](https://ntfy.sh). Subscribe to topics on ntfy.sh or your own servers and get native macOS notifications.

- Any number of servers and topics, with one streaming connection per server
- Native notifications with click URLs, ntfy action buttons and image attachments
- Feed in the menu bar: filter by topic, unread markers, publish a message
- Per-topic emoji, sounds, minimum priority and mute; snooze everything from the menu bar
- Priority 5 can break through Focus (time-sensitive; release builds only)
- Catches up on missed messages after sleep, network changes or a restart, without duplicates
- Username/password or access-token auth, stored in the Keychain
- `ntfy://host/topic` links subscribe in one click
- Sandboxed, no third-party dependencies

Requires macOS 14 or later.

## Build

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The Xcode project is generated from `project.yml` and isn't committed.

```sh
make install   # build Release, copy to /Applications, launch
make test      # unit tests
make project   # just generate NtfyClient.xcodeproj to work in Xcode
make icon      # regenerate the app icon (Scripts/make-icon.swift)
```

Local builds are ad-hoc signed. Install to `/Applications` before turning on "Launch at login".

## Releasing

`Scripts/release.sh` runs the tests, archives once, then:

- **App Store:** signs and uploads to App Store Connect. The build lands in TestFlight; submit it for review there.
- **GitHub:** signs with Developer ID, notarizes and staples, then publishes a GitHub release with `ntfy-Client-<version>.dmg`, a `.zip` and `SHA256SUMS.txt`.

```sh
cp Scripts/release.env.example Scripts/release.env   # once: API key and team ID

git tag v1.2.0 && Scripts/release.sh     # release the tagged commit to both
Scripts/release.sh 1.2.0                 # or let the script tag HEAD as v1.2.0
Scripts/release.sh 1.2.0 github --draft  # one destination; GitHub release as a draft
Scripts/release.sh 1.2.0 --no-upload     # sign and package locally, publish nothing
```

The version comes from the tag (or the argument) and the build number is a UTC timestamp, so `MARKETING_VERSION` in `project.yml` only matters for local builds. The tag is created if needed and pushed only after the uploads succeed. The App Store build is signed automatically through the App Store Connect API key, which also handles notarization. The Developer ID build uses the Developer ID Application certificate in your keychain, with a provisioning profile that `Scripts/asc-profile.swift` creates through the API. The profile is needed for the time-sensitive notifications entitlement, and cloud-managed Developer ID signing needs Account Holder approval. Distribution builds use `NtfyClient/NtfyClient-Distribution.entitlements`; local builds can't carry provisioning-only entitlements, so they leave it out.

Before the first App Store upload, create the app record in App Store Connect with the bundle ID `org.bloomworks.ntfy`.


### App Store screenshots

`make screenshots` renders the app's real views with sample data (`NtfyClientTests/ScreenshotRenderer.swift`, skipped in normal test runs), frames them with `Scripts/screenshots/index.html` in headless Chrome, and writes 2880×1800 PNGs to `docs/app-store/screenshots/`.

## Where things live

| What | Where |
|---|---|
| Servers, topics, settings | `~/Library/Containers/org.bloomworks.ntfy/Data/Library/Application Support/NtfyClient/config.json` |
| Message history | `messages.json` in the same folder |
| Passwords and tokens | Keychain, service `org.bloomworks.ntfy.server` |

## Code map

- `NtfyClient/Networking/ConnectionManager.swift`: streams `/<topics>/json`, reconnects with backoff, on wake and when the network returns
- `NtfyClient/Model/DeliveryPolicy.swift`: whether a message notifies, and with which sound
- `NtfyClient/Services/AppModel.swift`: state, history and the glue between the pieces
- `NtfyClient/Services/Notifier.swift`: `UNUserNotificationCenter`, action buttons, attachments
- `NtfyClient/Views/`: popover and Settings window

See [docs/PLAN.md](docs/PLAN.md) for the roadmap.
