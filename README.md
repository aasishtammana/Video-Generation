# TripReel

A personal iPhone app that turns the photos and videos from a trip into an
Instagram-style 9:16 reel: beat-timed cuts, zoom punches, whip pans, spins,
flashes, Ken Burns moves, 3D subject-pop parallax, speed ramps and animated
titles. Music gets added afterwards in Instagram.

Built without a Mac: GitHub Actions compiles an unsigned `.ipa`, and Sideloadly
(Windows) signs and installs it with a free Apple ID.

## Styles

Each style follows a kind of travel reel that does well on Instagram right now:

| Style | Structure | Title |
| --- | --- | --- |
| **Cinematic** | One or two long, slow shots with slow-fast-slow speed ramps, light-leak dissolves | Huge condensed place name dissolving in, placed *behind* you, with a small vertical tag (altitude or date) |
| **Flash** | 2.5 s hook, then a flicker of 10-30 shots at 3 frames each, then 1 s shots, then a closing shot | Big word slamming in, pulsing on the beat |
| **Beat Sync** | ~4 s hook, then a cut on every beat (128 BPM) with the odd zoom punch / flip / glitch | Typewriter letters with an underline |
| **Story** | Day-by-day order, photos ~1.5 s, videos ~2 s, bursts of quick cuts, "DAY 2 · PLACE" labels | Letters rising one by one |
| **Dreamy** | 2.5-3.5 s shots, dissolves and light leaks, slow drifts | Airy serif fading in with widening spacing |

Looks (Natural, Golden, Film, B&W) and length (10-60 s) can be mixed with any style.

## How it works

1. **Find**: pick the trip's first and last day; every photo and video from those days is loaded.
2. **Judge** (`Analysis/`): each shot gets sharpness, exposure, colour, faces, subject position
   and (iOS 18+) Apple's aesthetics score. Blurry, dark, blown-out, screenshot/document and
   near-duplicate shots are left out; for videos the best moment is found.
3. **Plan** (`Planning/ReelPlanner.swift`): builds the style's structure on a beat grid and fills it
   with the best shots, spread across the days.
4. **Render** (`Rendering/`): Core Image composes every 1080x1920 frame (camera moves, transitions,
   colour look, film grain, vignette, text, subject cut-out for text-behind-you) and AVAssetWriter
   writes a 30 fps H.264 file.
5. **Preview**, then Save to Photos or Share straight to Instagram. Remix reshuffles the edit.

## Testing without a Mac

`.github/workflows/autotest.yml` builds the app for the iOS simulator, fills the simulator's photo
library with a fake 3-day trip (`ci/make_test_media.py`), launches the app with `-autotest`, renders
every style, and publishes contact sheets, key frames and small copies of the reels to the
`ci-output` branch.

## How it builds

- `project.yml` describes the Xcode project. [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  turns it into `TripReel.xcodeproj` on the build machine, so the project file is never committed.
- Fonts: Anton and Bebas Neue (SIL Open Font License, see `Licenses/`).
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
