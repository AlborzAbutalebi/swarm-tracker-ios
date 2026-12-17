read the ai readme below if you want but what you need to know is:

Lets you view subagents spawned by your dot. In my experience you can have 6 concurrent 6.2 sol or 6.2 astra on any effort level running 24/7 WITHOUT USING CODEX USAGE LIMITS. unfortunatelty 6.3 astra isn't supported right now, but still pretty cool! Free tokens! yay!
Make your dot give you a folder that you setup once and then u can view your agents forever.

I made this by shouting at my dot while taking a bath. all hail the singularity

Here's the ai readme:


# Swarm Tracker for iPhone

A native SwiftUI viewer for shareable swarm milestones. It shows worker names, status, assignments, progress reports, and approved image, video, and PDF attachments. It is a viewer, not a direct API for ChatGPT, Dots, Codex, or any other agent service. The included example is synthetic.

## Build

Requires Xcode with an iOS SDK and iOS 17 or later. Open `SwarmTracker.xcodeproj`, choose an iOS simulator, then choose Product → Run. Use an Apple development team you control and a bundle identifier you can sign to run on your own iPhone. See [Apple’s device guide](https://developer.apple.com/documentation/Xcode/running-your-app-on-simulated-or-physical-devices).

```sh
swift test
xcodebuild -project SwarmTracker.xcodeproj -scheme SwarmTracker \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## Sources

- **Manual import.** Open the dashboard’s download-arrow menu and import a JSON snapshot conforming to `Examples/swarm-snapshot.schema.json`.
- **Follow Snapshot.** In the gear menu, choose a folder through the system Files picker. Put a file named `swarm-snapshot.json` in it. While the app is open it checks the selected folder about every 10 seconds. Replace the file atomically from a snapshot publisher you control; the app keeps the last good view if the next file is invalid or inaccessible. A local folder or an existing private cloud folder presented by Files can be used. A folder picker does not imply the app is allowed to upload or publish anything.
- **Optional HTTPS.** You can configure a private HTTPS snapshot endpoint you control. The read-only bearer token stays in the device Keychain. The client refuses redirects and won’t send its token to a different origin. It fetches about every 30 seconds while open. Do not use a service/admin token or a publicly shared folder.

There is no hosted service, automatic agent integration, background refresh, or push notification. A separate authorized writer must update your chosen source. Do not publish real snapshots, credentials, personal media, or private prompts. Disconnect the source and clear on-device copies in Sources whenever needed.

## Development

- `App/`: SwiftUI, folder and HTTPS readers, artifact previews.
- `Core/` and `Tests/`: portable Swift snapshot types, validation, and tests.
- `Examples/`: synthetic previews and the snapshot schema.
- `Tools/`: portable validation, project generation, and optional synthetic asset generation.

For the portable project validator, install `jsonschema tree-sitter tree-sitter-swift openstep-parser` then run `python3 Tools/validate_project.py`. The asset generator additionally needs Pillow, ReportLab, and FFmpeg.
