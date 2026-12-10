import Foundation

/// Song ideas for each style, from what is trending on Instagram Reels and TikTok. The app
/// can't play or add music (that is licensed), so these are names to search for in Instagram's
/// or TikTok's own music library when posting. Update `asOf` and the picks every few weeks.
struct SongIdea: Identifiable, Equatable {
    let title: String
    let artist: String
    /// Why it fits (shown as a short note).
    let note: String
    var id: String { title + "|" + artist }
}

enum Songs {
    static let asOf = "Dec 9, 2026"

    private static func s(_ title: String, _ artist: String, _ note: String) -> SongIdea {
        SongIdea(title: title, artist: artist, note: note)
    }

    private static let picks: [String: [SongIdea]] = [
        "cinematic": [
            s("November Rain", "Guns N' Roses", "A go-to for cinematic, epic travel reels this season"),
            s("Time", "Pink Floyd", "470K Reels in November"),
            s("Valleys", "WOAH", "Used for slow, cinematic scenery"),
        ],
        "epic": [
            s("Flower In A Hurricane", "Justice, Tame Impala & SZA", "#1 by new Reels this week"),
            s("November Rain", "Guns N' Roses", "A go-to for epic travel reels this season"),
            s("Runaway", "Kanye West ft. Pusha T", "A slow build for big reveals"),
        ],
        "skyportal": [
            s("Flower In A Hurricane", "Justice, Tame Impala & SZA", "#1 by new Reels this week"),
            s("My Moon My Man", "FINNEAS", "Top TikTok trend, now spreading on Reels"),
            s("The Less I Know The Better", "Tame Impala", "532K Reels: travel and aesthetic montages"),
        ],
        "textportal": [
            s("Flower In A Hurricane", "Justice, Tame Impala & SZA", "#1 by new Reels this week"),
            s("Runaway", "Kanye West ft. Pusha T", "A slow build for big reveals"),
            s("Time", "Pink Floyd", "470K Reels in November"),
        ],
        "pov": [
            s("I'm With You", "Avril Lavigne", "Top trend this week: slowed, dreamy edits"),
            s("oh yeah?", "Steve Lacy", "Year-end side quests and small adventures"),
            s("Boom Clap", "Charli xcx", "Top 10 on TikTok and Reels this week"),
        ],
        "flash": [
            s("Coming Up Roses", "Harry Styles", "Recaps at about one second per clip"),
            s("Boom Clap", "Charli xcx", "Top 10 on TikTok and Reels this week"),
            s("Housewife", "Tate McRae", "386K Reels in November, fast transitions"),
        ],
        "beat": [
            s("Vogue", "Madonna", "Rising now: a new shot on each beat"),
            s("Boom Clap", "Charli xcx", "Top 10 on TikTok and Reels this week"),
            s("Timber", "Pitbull ft. Ke$ha", "Travel adventures with fast transitions"),
        ],
        "hype": [
            s("Housewife", "Tate McRae", "386K Reels in November, fast transitions"),
            s("Timber", "Pitbull ft. Ke$ha", "Travel adventures with fast transitions"),
            s("Kung Fu Fighting", "Carl Douglas", "Top trend this week: it all lands on the drop"),
        ],
        "infinitezoom": [
            s("The Less I Know The Better", "Tame Impala", "532K Reels: travel and aesthetic montages"),
            s("Coming Up Roses", "Harry Styles", "Recaps at about one second per clip"),
            s("Flower In A Hurricane", "Justice, Tame Impala & SZA", "#1 by new Reels this week"),
        ],
        "monopop": [
            s("Time", "Pink Floyd", "Nostalgic before-and-afters, 470K Reels"),
            s("Runaway", "Kanye West ft. Pusha T", "A slow build for big reveals"),
            s("Vogue", "Madonna", "Rising now: a new shot on each beat"),
        ],
        "photodump": [
            s("Coming Up Roses", "Harry Styles", "Month-by-month recaps, one second a clip"),
            s("These Words", "Natasha Bedingfield", "Feel-good recap montages"),
            s("You Make My Dreams", "Daryl Hall & John Oates", "Quick clips of favourite places"),
        ],
        "camcorder": [
            s("Ring Ring Ring", "Tyler, The Creator", "Rising now: sunny, easy-going clips"),
            s("Ring My Bell", "Anita Ward", "Retro edits"),
            s("Upside Down", "Diana Ross", "Before-and-after transitions"),
        ],
        "filmroll": [
            s("Gypsy", "Fleetwood Mac", "Coastal scenery and slow montages"),
            s("Yellow", "Coldplay", "Rising now: golden-hour moments"),
            s("Less Than a Lover", "JENNIE", "Romantic travel recaps"),
        ],
        "goodvibes": [
            s("Easy", "Commodores", "Calm, easy-going reels this week"),
            s("oh yeah?", "Steve Lacy", "Year-end side quests and small adventures"),
            s("Saturday Love", "Cherrelle ft. Alexander O'Neal", "\"Come with me\" videos"),
        ],
        "splitscreen": [
            s("Vogue", "Madonna", "Rising now: a new shot on each beat"),
            s("Pump It", "The Black Eyed Peas", "Mini vlogs that label each part of the day"),
            s("Upside Down", "Diana Ross", "Before-and-after transitions"),
        ],
        "top5": [
            s("You Make My Dreams", "Daryl Hall & John Oates", "Quick clips of favourite places"),
            s("Pump It", "The Black Eyed Peas", "Mini vlogs that label each part of the day"),
            s("Boom Clap", "Charli xcx", "Top 10 on TikTok and Reels this week"),
        ],
        "story": [
            s("oh yeah?", "Steve Lacy", "Year-end side quests and small adventures"),
            s("Coming Up Roses", "Harry Styles", "Month-by-month recaps, one second a clip"),
            s("Timber", "Pitbull ft. Ke$ha", "Travel adventures with fast transitions"),
        ],
        "journal": [
            s("golden hour (piano instrumental)", "Chilled Pig", "2.2M Reels: calm music for trips"),
            s("My Own Universe", "PattiJ North", "Slowing down, cosy moments"),
            s("Less Than a Lover", "JENNIE", "Romantic travel recaps"),
        ],
        "golden": [
            s("Yellow", "Coldplay", "Rising now: golden-hour moments"),
            s("golden hour (piano instrumental)", "Chilled Pig", "2.2M Reels: calm music for trips"),
            s("Angel Of My Dreams", "JADE", "328K Reels in November: travel montages"),
        ],
        "chill": [
            s("I'm With You", "Avril Lavigne", "Top trend this week: slowed, dreamy edits"),
            s("My Moon My Man", "FINNEAS", "Top TikTok trend, now spreading on Reels"),
            s("Angel Of My Dreams", "JADE", "328K Reels in November: travel montages"),
        ],
    ]

    /// A December trip gets the season's biggest song too.
    private static let december = s("Last Christmas", "Wham!", "#1 on TikTok this week")

    static func ideas(for styleID: String, dates: [Date]) -> [SongIdea] {
        var list = picks[styleID] ?? picks["cinematic"] ?? []
        if dates.contains(where: { Calendar.current.component(.month, from: $0) == 12 }) {
            list.append(december)
        }
        return list
    }
}
