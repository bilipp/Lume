//
//  SearchNeedlePredicates.swift
//  Lume
//
//  The name predicates of a `SearchPlan` pass: every needle must be in the
//  name, scoped by `SearchScope`. Internal so the tests can run them against
//  a SQLite store, where predicate SQL is actually generated.
//
//  The playlist scope is emitted only when it applies rather than being
//  folded into an `||` with a captured flag: it used to read
//  `categoryId?.localizedStandardContains(playlistID)`, a second
//  `NSCoreDataStringSearch` per row, as expensive as the name match.
//

import Foundation
import SwiftData

nonisolated func searchMoviePredicate(needles: [String], scope: SearchScope) -> Predicate<Movie> {
    let named = SearchNeedlePredicates.movie(needles)
    let excluded = scope.excludedOptional
    let filters = !excluded.isEmpty
    guard scope.restrictToPlaylist else {
        return #Predicate { movie in
            named.evaluate(movie)
                && (!filters || movie.categoryId == nil || !excluded.contains(movie.categoryId))
        }
    }
    let prefix = scope.playlistIDPrefix
    return #Predicate { movie in
        named.evaluate(movie)
            && (!filters || movie.categoryId == nil || !excluded.contains(movie.categoryId))
            && movie.id.starts(with: prefix)
    }
}

nonisolated func searchSeriesPredicate(needles: [String], scope: SearchScope) -> Predicate<Series> {
    let named = SearchNeedlePredicates.series(needles)
    let excluded = scope.excludedOptional
    let filters = !excluded.isEmpty
    guard scope.restrictToPlaylist else {
        return #Predicate { series in
            named.evaluate(series)
                && (!filters || series.categoryId == nil || !excluded.contains(series.categoryId))
        }
    }
    let prefix = scope.playlistIDPrefix
    return #Predicate { series in
        named.evaluate(series)
            && (!filters || series.categoryId == nil || !excluded.contains(series.categoryId))
            && series.id.starts(with: prefix)
    }
}

/// Live channels also leave out the ones hidden in Content Management.
nonisolated func searchLiveStreamPredicate(needles: [String], scope: SearchScope) -> Predicate<LiveStream> {
    let named = SearchNeedlePredicates.liveStream(needles)
    let excluded = scope.excludedOptional
    let filters = !excluded.isEmpty
    guard scope.restrictToPlaylist else {
        return #Predicate { stream in
            named.evaluate(stream)
                && stream.isHidden == false
                && (!filters || stream.categoryId == nil || !excluded.contains(stream.categoryId))
        }
    }
    let prefix = scope.playlistIDPrefix
    return #Predicate { stream in
        named.evaluate(stream)
            && stream.isHidden == false
            && (!filters || stream.categoryId == nil || !excluded.contains(stream.categoryId))
            && stream.id.starts(with: prefix)
    }
}

/// Every needle in the name. `#Predicate` cannot loop, so each needle count
/// is spelled out; a needle repeated to fill a slot would cost another full
/// scan of the name column. Past `SearchPlan.maxNeedles`, the rest are ignored.
nonisolated enum SearchNeedlePredicates {
    static func movie(_ needles: [String]) -> Predicate<Movie> {
        let first = needles.first ?? ""
        switch needles.count {
        case ...1:
            return #Predicate { movie in
                movie.name.localizedStandardContains(first)
            }
        case 2:
            let second = needles[1]
            return #Predicate { movie in
                movie.name.localizedStandardContains(first)
                    && movie.name.localizedStandardContains(second)
            }
        case 3:
            let second = needles[1], third = needles[2]
            return #Predicate { movie in
                movie.name.localizedStandardContains(first)
                    && movie.name.localizedStandardContains(second)
                    && movie.name.localizedStandardContains(third)
            }
        default:
            let second = needles[1], third = needles[2], fourth = needles[3]
            return #Predicate { movie in
                movie.name.localizedStandardContains(first)
                    && movie.name.localizedStandardContains(second)
                    && movie.name.localizedStandardContains(third)
                    && movie.name.localizedStandardContains(fourth)
            }
        }
    }

    static func series(_ needles: [String]) -> Predicate<Series> {
        let first = needles.first ?? ""
        switch needles.count {
        case ...1:
            return #Predicate { series in
                series.name.localizedStandardContains(first)
            }
        case 2:
            let second = needles[1]
            return #Predicate { series in
                series.name.localizedStandardContains(first)
                    && series.name.localizedStandardContains(second)
            }
        case 3:
            let second = needles[1], third = needles[2]
            return #Predicate { series in
                series.name.localizedStandardContains(first)
                    && series.name.localizedStandardContains(second)
                    && series.name.localizedStandardContains(third)
            }
        default:
            let second = needles[1], third = needles[2], fourth = needles[3]
            return #Predicate { series in
                series.name.localizedStandardContains(first)
                    && series.name.localizedStandardContains(second)
                    && series.name.localizedStandardContains(third)
                    && series.name.localizedStandardContains(fourth)
            }
        }
    }

    static func liveStream(_ needles: [String]) -> Predicate<LiveStream> {
        let first = needles.first ?? ""
        switch needles.count {
        case ...1:
            return #Predicate { stream in
                stream.name.localizedStandardContains(first)
            }
        case 2:
            let second = needles[1]
            return #Predicate { stream in
                stream.name.localizedStandardContains(first)
                    && stream.name.localizedStandardContains(second)
            }
        case 3:
            let second = needles[1], third = needles[2]
            return #Predicate { stream in
                stream.name.localizedStandardContains(first)
                    && stream.name.localizedStandardContains(second)
                    && stream.name.localizedStandardContains(third)
            }
        default:
            let second = needles[1], third = needles[2], fourth = needles[3]
            return #Predicate { stream in
                stream.name.localizedStandardContains(first)
                    && stream.name.localizedStandardContains(second)
                    && stream.name.localizedStandardContains(third)
                    && stream.name.localizedStandardContains(fourth)
            }
        }
    }
}
