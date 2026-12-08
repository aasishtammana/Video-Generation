# TripReel

A personal iPhone app that turns the photos and videos from a trip into an
Instagram-style 9:16 reel: beat-timed cuts, zoom punches, whip pans, spins,
flashes, Ken Burns moves, 3D subject-pop parallax, speed ramps and animated
titles. Music gets added afterwards in Instagram.

Built without a Mac: GitHub Actions compiles an unsigned `.ipa`, and Sideloadly
(Windows) signs and installs it with a free Apple ID.

## How it works

1. **Find**: pick the trip's first and last day; every photo and video from those days is loaded.
2. **Judge** (`Analysis/`): each shot gets sharpness, exposure, colour, faces, subject position
   and (iOS 18+) Apple's aesthetics score. Blurry, dark, blown-out, screenshot/document and
   near-duplicate shots are left out; for videos the best moment is found.
3. **Plan** (`Planning/ReelPlanner.swift`): the best shot opens under the title, the rest follow in
   time order, spread across days. Every cut lands on a beat grid (Chill 90, Upbeat 120, Hype 128 BPM),
   with bursts of quick cuts, a transition per cut and "Day N · Place" labels.
4. **Render** (`Rendering/`): Core Image composes every 1080x1920 frame (camera moves, transitions,
   colour look, film grain, vignette, text) and AVAssetWriter writes a 30 fps H.264 file.
5. **Preview**, then Save to Photos or Share straight to Instagram. Remix reshuffles the edit.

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
