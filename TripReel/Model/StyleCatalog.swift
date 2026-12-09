import Foundation

/// The styles the user picks from, each a recipe modelled on a kind of travel reel that does
/// well on Instagram. Order here is the order in the picker.
extension ReelStyle {
    static let all: [ReelStyle] = [
        cinematic, epic, skyPortal, textPortal, pov, flash, beat, hype, infiniteZoom, monoPop,
        photoDump, camcorder, filmRoll, goodVibes, splitScreen, top5, story, journal, golden, chill,
    ]

    static func named(_ id: String) -> ReelStyle? { all.first { $0.id == id } }

    /// One or two long, slow shots, speed ramps, and the title rising from behind the skyline.
    static let cinematic = ReelStyle(
        id: "cinematic", title: "Cinematic", blurb: "Long shots, speed ramps, title rises from behind the ridge",
        icon: "mountain.2.fill", rhythm: .cinematic, bpm: 80, titleLook: .reveal, titleOccludes: true,
        transitions: [(.dissolve, 3), (.lightLeak, 2), (.cut, 1)], hookTransition: .lightLeak,
        outroTransition: .dissolve, rampChance: 0.8, slowRamps: true, look: .warm, suggestedLength: 10)

    /// Wide black bars, teal-and-orange grade, the next place opening up in the sky.
    static let epic = ReelStyle(
        id: "epic", title: "Epic", blurb: "Letterbox bars, teal & orange, slow and huge",
        icon: "film", rhythm: .cinematic, bpm: 84, titleLook: .wide,
        transitions: [(.dissolve, 2), (.skyPortal, 2), (.lumaFade, 2), (.cut, 1)], hookTransition: .skyPortal,
        outroTransition: .dissolve, rampChance: 0.7, slowRamps: true, look: .tealOrange, frame: .letterbox,
        suggestedLength: 15)

    /// Every change of place happens through the sky: the next shot opens up above the ridge.
    static let skyPortal = ReelStyle(
        id: "skyportal", title: "Sky Portal", blurb: "The next place opens up in the sky",
        icon: "cloud.sun.fill", rhythm: .story, bpm: 90, titleLook: .reveal, titleOccludes: true,
        transitions: [(.skyPortal, 4), (.dissolve, 1)], hookTransition: .skyPortal,
        outroTransition: .skyPortal, rampChance: 0.5, slowRamps: true, look: .natural, suggestedLength: 15)

    /// The opening shot plays inside giant letters, then the camera flies through one of them.
    static let textPortal = ReelStyle(
        id: "textportal", title: "Text Portal", blurb: "Your shot plays inside giant letters, then you fly in",
        icon: "textformat.size", rhythm: .cinematic, bpm: 90, titleLook: .portal,
        transitions: [(.zoomThrough, 2), (.cut, 2), (.dissolve, 1)], hookTransition: .cut,
        outroTransition: .dissolve, rampChance: 0.5, slowRamps: true, look: .natural, suggestedLength: 12)

    /// "POV: you finally made it" over the first shot, then a cut on every beat.
    static let pov = ReelStyle(
        id: "pov", title: "POV", blurb: "A POV caption hook, then the beat drops",
        icon: "eye.fill", rhythm: .drop, bpm: 120, titleLook: .none,
        transitions: [(.cut, 6), (.zoomPunch, 1), (.flash, 1)], hookTransition: .flash,
        outroTransition: .zoomPunch, rampChance: 0.4, beatBumps: true, caption: .pov, suggestedLength: 12)

    /// A hook, then a flicker of dozens of shots (3 frames each), then a calm landing.
    static let flash = ReelStyle(
        id: "flash", title: "Flash", blurb: "Hook, then a flicker of every shot",
        icon: "bolt.fill", rhythm: .flash, bpm: 120, titleLook: .punch, titleOccludes: true,
        transitions: [(.cut, 3), (.zoomPunch, 2), (.whip(.left), 1), (.flash, 1), (.flip, 1)],
        hookTransition: .cut, outroTransition: .zoomPunch, rampChance: 0.4, beatBumps: true)

    /// A hook, then one cut on every beat.
    static let beat = ReelStyle(
        id: "beat", title: "Beat Sync", blurb: "A cut on every beat",
        icon: "metronome.fill", rhythm: .beat, bpm: 128, titleLook: .type,
        transitions: [(.cut, 6), (.zoomPunch, 2), (.whip(.left), 1), (.whip(.up), 1), (.flip, 1), (.glitch, 1),
                      (.flash, 1)],
        hookTransition: .zoomPunch, outroTransition: .zoomPunch, rampChance: 0.3, beatBumps: true)

    /// Fast speed ramps, zoom blur and glitch hits on the beat.
    static let hype = ReelStyle(
        id: "hype", title: "Hype", blurb: "Speed ramps, zoom blur, glitch hits",
        icon: "flame.fill", rhythm: .drop, bpm: 140, titleLook: .punch, titleOccludes: true,
        transitions: [(.zoomPunch, 3), (.glitch, 2), (.whip(.left), 2), (.spin, 1), (.flash, 1)],
        hookTransition: .zoomPunch, outroTransition: .flash, rampChance: 0.9, beatBumps: true, look: .vivid,
        suggestedLength: 12)

    /// Every cut zooms into the middle of the shot and out of the next one.
    static let infiniteZoom = ReelStyle(
        id: "infinitezoom", title: "Infinite Zoom", blurb: "Every cut zooms into the next shot",
        icon: "plus.magnifyingglass", rhythm: .beat, bpm: 100, titleLook: .punch,
        transitions: [(.zoomThrough, 1)], hookTransition: .zoomThrough, outroTransition: .zoomThrough,
        rampChance: 0.3, look: .vivid, shotBeats: 2)

    /// Black and white until the first cut, then full colour on the beat.
    static let monoPop = ReelStyle(
        id: "monopop", title: "Mono → Colour", blurb: "Black and white until the drop",
        icon: "circle.lefthalf.filled", rhythm: .beat, bpm: 110, titleLook: .wide,
        transitions: [(.cut, 5), (.zoomPunch, 2), (.flash, 1)], hookTransition: .flash,
        outroTransition: .dissolve, rampChance: 0.3, look: .vivid, monoHook: true)

    /// Prints dropping onto the screen on the beat, dates handwritten on them.
    static let photoDump = ReelStyle(
        id: "photodump", title: "Photo Dump", blurb: "Prints drop on the beat with handwritten dates",
        icon: "photo.stack.fill", rhythm: .beat, bpm: 110, titleLook: .script,
        transitions: [(.drop, 1)], hookTransition: .drop, outroTransition: .drop, rampChance: 0,
        frame: .prints, caption: .dates, shotBeats: 2, hookBeats: 4)

    /// 2000s camcorder: REC dot, date stamp, tape noise.
    static let camcorder = ReelStyle(
        id: "camcorder", title: "Camcorder", blurb: "REC, date stamp and tape noise",
        icon: "video.fill", rhythm: .beat, bpm: 100, titleLook: .vcr,
        transitions: [(.cut, 5), (.glitch, 2), (.flash, 1)], hookTransition: .glitch, outroTransition: .cut,
        rampChance: 0, look: .faded, frame: .camcorder, shotBeats: 2, hookBeats: 6)

    /// 35 mm film strip with sprocket holes, grain and light flicker.
    static let filmRoll = ReelStyle(
        id: "filmroll", title: "Film Roll", blurb: "Sprocket holes, grain and flicker",
        icon: "film.stack", rhythm: .dreamy, bpm: 96, titleLook: .wide,
        transitions: [(.cut, 3), (.flash, 1), (.dissolve, 2)], hookTransition: .flash,
        outroTransition: .dissolve, rampChance: 0.2, slowRamps: true, look: .film, frame: .filmRoll)

    /// One line stays on screen the whole reel, behind you, while the shots change.
    static let goodVibes = ReelStyle(
        id: "goodvibes", title: "Good Vibes", blurb: "One caption stays behind you across every cut",
        icon: "quote.opening", rhythm: .beat, bpm: 100, titleLook: .statement, titleOccludes: true,
        transitions: [(.cut, 1)], hookTransition: .cut, outroTransition: .cut, rampChance: 0, look: .film,
        shotBeats: 2, hookBeats: 4)

    /// Each shot fills three stacked panels (wide, mid, close) that slide in one after another.
    static let splitScreen = ReelStyle(
        id: "splitscreen", title: "Split Screen", blurb: "Three panels slide in on every cut",
        icon: "rectangle.split.1x2.fill", rhythm: .beat, bpm: 100, titleLook: .rise,
        transitions: [(.cut, 1)], hookTransition: .cut, outroTransition: .cut, rampChance: 0,
        frame: .split, shotBeats: 4, hookBeats: 4)

    /// The places counting down, five to one, each with its number.
    static let top5 = ReelStyle(
        id: "top5", title: "Top 5", blurb: "Your best places, counting down",
        icon: "list.number", rhythm: .countdown, bpm: 100, titleLook: .rise, titleOccludes: true,
        transitions: [(.whip(.left), 2), (.zoomPunch, 1)], hookTransition: .whip(.left),
        outroTransition: .whip(.left), rampChance: 0.4, caption: .countdown, suggestedLength: 20)

    /// Day by day, with chapter labels and a mix of transitions.
    static let story = ReelStyle(
        id: "story", title: "Road Trip", blurb: "Day by day, with place labels",
        icon: "map.fill", rhythm: .story, bpm: 120, titleLook: .rise, titleOccludes: true,
        transitions: [(.cut, 3), (.zoomPunch, 2), (.whip(.left), 2), (.whip(.up), 1), (.flip, 1), (.spin, 1),
                      (.flash, 1), (.lightLeak, 1)],
        hookTransition: .zoomPunch, outroTransition: .whip(.up), rampChance: 0.45, suggestedLength: 30,
        suggestsDayLabels: true)

    /// A cream page, the shots in a window, small handwritten dates.
    static let journal = ReelStyle(
        id: "journal", title: "Journal", blurb: "A cream page with handwritten dates",
        icon: "book.closed.fill", rhythm: .dreamy, bpm: 80, titleLook: .script,
        transitions: [(.dissolve, 3), (.cut, 1)], hookTransition: .dissolve, outroTransition: .dissolve,
        rampChance: 0.2, slowRamps: true, look: .faded, frame: .journal, caption: .dates, suggestedLength: 20)

    /// Warm light leaks over every change.
    static let golden = ReelStyle(
        id: "golden", title: "Golden Hour", blurb: "Warm grade, light leaks everywhere",
        icon: "sun.horizon.fill", rhythm: .dreamy, bpm: 86, titleLook: .elegant,
        transitions: [(.lightLeak, 4), (.dissolve, 2)], hookTransition: .lightLeak, outroTransition: .lightLeak,
        rampChance: 0.5, slowRamps: true, look: .warm)

    /// Soft, slow and dreamy, with dissolves and an elegant title.
    static let chill = ReelStyle(
        id: "chill", title: "Dreamy", blurb: "Slow, soft and dreamy",
        icon: "cloud.fill", rhythm: .dreamy, bpm: 90, titleLook: .elegant,
        transitions: [(.dissolve, 4), (.lightLeak, 2), (.cut, 1)], hookTransition: .dissolve,
        outroTransition: .dissolve, rampChance: 0.3, slowRamps: true, look: .film, suggestedLength: 20)
}
