# TripReel

A personal iPhone app that turns the photos and videos from a trip into an
Instagram-style 9:16 reel: beat-style cuts, zoom punches, whip pans, Ken Burns
motion, speed ramps and animated text. Music gets added afterwards in Instagram.

Built without a Mac: GitHub Actions compiles an unsigned `.ipa`, and Sideloadly
(Windows) signs and installs it with a free Apple ID.

## Status

- [x] v0.1: pick trip dates, find the trip's photos and videos
- [ ] Pick the best shots (drop blurry, dark and near-duplicate ones)
- [ ] Render the 9:16 reel with cuts, transitions and motion
- [ ] Animated titles (place / date)
- [ ] Preview and save to Photos

## How it builds

- `project.yml` describes the Xcode project. [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  turns it into `TripReel.xcodeproj` on the build machine, so the project file is never committed.
- `.github/workflows/build.yml` runs on every push to `main` (or by hand from the
  Actions tab), builds the app on a macOS runner without code signing, and uploads
  `TripReel.ipa` as a build artifact.

## Install on your iPhone (Windows)

1. Open the repo on GitHub, go to **Actions**, click the latest green
   **Build IPA** run, and download **TripReel-ipa** at the bottom. Unzip it to get `TripReel.ipa`.
2. Install iTunes and iCloud **from apple.com (not the Microsoft Store versions)**,
   then install [Sideloadly](https://sideloadly.io).
3. Plug the iPhone in with a cable and tap **Trust** on the phone.
4. In Sideloadly, drag in `TripReel.ipa`, pick your iPhone, enter your Apple ID, and click **Start**.
5. On the iPhone: **Settings > General > VPN & Device Management**, tap your Apple ID, then **Trust**.
6. iOS 16 and newer: **Settings > Privacy & Security > Developer Mode**, turn it on and restart.

A free Apple ID signature lasts 7 days. Reinstall the same way when the app stops opening
(your reels saved in Photos are not affected).
