#if os(tvOS)
import SwiftUI

/// Names and colours for programme genres: the accent on guide cells and
/// the On now filter.
enum LiveTVGenreStyle {
    /// The genres the On now filter offers, in menu order.
    static let filterable: [LiveTVGenre] = [.sports, .movies, .news, .kids, .entertainment, .documentary, .music]

    static func name(_ genre: LiveTVGenre) -> String {
        switch genre {
        case .none: return LiveTVText.string("livetv.genre.other", "Other")
        case .news: return LiveTVText.string("livetv.genre.news", "News")
        case .sports: return LiveTVText.string("livetv.genre.sports", "Sports")
        case .movies: return LiveTVText.string("livetv.genre.movies", "Movies")
        case .kids: return LiveTVText.string("livetv.genre.kids", "Kids")
        case .documentary: return LiveTVText.string("livetv.genre.documentary", "Documentary")
        case .entertainment: return LiveTVText.string("livetv.genre.entertainment", "Entertainment")
        case .music: return LiveTVText.string("livetv.genre.music", "Music")
        }
    }

    /// The accent drawn on a cell's leading edge; nil draws none.
    static func color(_ genre: LiveTVGenre) -> Color? {
        switch genre {
        case .none: return nil
        case .news: return Color(liveTVHex: "#4F8CFF")
        case .sports: return Color(liveTVHex: "#34C759")
        case .movies: return Color(liveTVHex: "#FF9F0A")
        case .kids: return Color(liveTVHex: "#FFD60A")
        case .documentary: return Color(liveTVHex: "#64D2FF")
        case .entertainment: return Color(liveTVHex: "#BF5AF2")
        case .music: return Color(liveTVHex: "#FF375F")
        }
    }
}
#endif
