# TripReel

A personal iPhone app that turns the photos and videos from a trip into an
Instagram-style 9:16 reel: beat-timed cuts, zoom punches, whip pans, spins,
flashes, Ken Burns moves, 3D subject-pop parallax, speed ramps and animated
titles. Music gets added afterwards in Instagram.

Built without a Mac: GitHub Actions compiles an unsigned `.ipa`, and Sideloadly
(Windows) signs and installs it with a free Apple ID.

## Styles

Twenty styles, each modelled on a kind of travel reel that does well on Instagram right now.
Pick one after choosing the dates or an album; every style can then be changed in the editor.

| Style | What it does |
| --- | --- |
| **Cinematic** | Long shots, speed ramps; the place name rises from behind the skyline |
| **Epic** | Letterbox bars, teal & orange, slow and huge, thin wide title |
| **Sky Portal** | The next place opens up in the sky while the land drops away |
| **Text Portal** | The opening shot plays inside giant letters, then the camera flies through them |
| **POV** | A white "POV: ..." caption over the hook, then the beat drops |
| **Flash** | Hook, then a flicker of every shot at 3 frames each |
| **Beat Sync** | A cut on every beat, typewriter title |
| **Hype** | Speed ramps, zoom blur and glitch hits |
| **Infinite Zoom** | Every cut zooms into the next shot |
| **Mono → Colour** | Black and white until the drop |
| **Photo Dump** | Tilted prints drop onto a pile, with handwritten dates |
| **Camcorder** | REC, date and time stamp, tape noise |
| **Film Roll** | Sprocket holes, grain and flicker |
| **Good Vibes** | One caption stays behind you across every cut |
| **Split Screen** | Three panels slide in on every cut |
| **Top 5** | Your best places, counting down |
| **Road Trip** | Day by day, with place labels |
| **Journal** | A cream page with the photo and handwritten dates |
| **Golden Hour** | Warm grade, light leaks everywhere |
| **Dreamy** | Slow, soft dissolves and drifts |

Looks (Natural, Vivid, Golden, Teal & Orange, Film, Vintage, Moody, B&W) and length (10-60 s)
can be mixed with any style.

## Editing a reel

After a reel is made, **Edit** opens the editor, with a live preview frame:

- **Style**: switch style or length (the reel is re-cut from your kept shots).
- **Text**: title, subtitle, POV caption; ten title fonts and six colours.
- **Shots**: reorder (drag, or Earlier / Later), swap in any shot, remove, make a shot longer or
  shorter on the beat, and choose which part of a video clip plays.
- **Look**: the colour grade.

**Render** makes the new video. Every reel is kept under **Your reels** on the first screen, so it
can be opened and changed again any time.

## How it works

1. **Find**: pick the trip's first and last day, or an album; every photo and video in it is loaded.
2. **Judge** (`Analysis/`): each shot gets sharpness, exposure, colour, faces, subject position
   and (iOS 18+) Apple's aesthetics score. Blurry, dark, blown-out, screenshot/document and
   near-duplicate shots are left out; for videos the best moment is found.
3. **Plan** (`Planning/ReelPlanner.swift`): builds the style's structure on a beat grid and fills it
   with the best shots, spread across the days.
4. **Render** (`Rendering/`): Core Image composes every 1080x1920 frame (camera moves, transitions,
   colour look, film grain, vignette, text, subject cut-out for text-behind-you) and AVAssetWriter
   writes a 30 fps H.264 file.
5. **Preview**, then Save to Photos or Share straight to Instagram. Remix reshuffles the edit;
   Edit changes anything in it.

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
