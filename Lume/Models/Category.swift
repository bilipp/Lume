import Foundation
import SwiftData
import SwiftUI

enum CategoryType: String, Codable, CaseIterable, Identifiable {
    case live
    case vod
    case series

    var id: String {
        rawValue
    }

    /// User-facing label, matching the tab names.
    var label: String {
        switch self {
        case .live: "Live TV"
        case .vod: "Movies"
        case .series: "Series"
        }
    }

    /// Localized variant of `label` for rendering in SwiftUI `Text`. `label`
    /// itself stays a plain `String` because it is also interpolated into
    /// composed strings elsewhere.
    var localizedLabel: LocalizedStringKey {
        LocalizedStringKey(label)
    }
}

@Model
final class Category {
    // `MainTabView` queries restricted categories on every Category-table change
    // (i.e. every sync) to build the child-profile restriction set; index
    // `isRestricted` so that query seeks instead of scanning all categories.
    // The iCloud reconciler exports customized categories (`isHidden ||
    // customOrder != nil`) on every pass; index both so it seeks the handful
    // of customized rows (SQLite's OR optimization needs each disjunct
    // independently indexed).
    #Index<Category>([\.isRestricted], [\.isHidden], [\.customOrder])

    @Attribute(.unique) var id: String
    var apiId: String
    var name: String
    var parentId: Int
    var typeRaw: String
    var playlist: Playlist?

    var isHidden: Bool = false
    /// Restricted from child profiles: while a child profile is active this
    /// category, and every title in it, is hidden from browsing and search.
    /// Toggling it is gated behind the parental-control PIN.
    var isRestricted: Bool = false
    /// The playlist's own order, refreshed from the provider on every sync.
    var sortOrder: Int = 0
    /// A user-defined order set in Content Management. `nil` means "follow the
    /// playlist order"; once the user reorders, every category in the group gets
    /// a dense value so it survives re-syncs (which only touch `sortOrder`).
    var customOrder: Int?
    var customIcon: String?
    var lastRefreshed: Date?
    /// When this category's full content was last imported from the portal on
    /// demand. Stalker playlists don't sync their whole catalog (the portal
    /// serves ~14 items per request); a default sync only seeds the newest
    /// titles, so a category is otherwise near-empty until opened. `nil` means
    /// never imported — opening the category blocks on a first fetch; once the
    /// stamp outlives `stalkerContentTTL`, opening it revalidates in the
    /// background instead. Unused by Xtream/m3u, whose categories are fully
    /// synced up front.
    var contentImportedAt: Date?
    /// Set on a Stalker `vod` category whose titles are all series: Movies
    /// leaves it out, and a `series` category stands in for it (see
    /// `StalkerVODSeries`). `nil` until its content is known, and while the
    /// playlist hides its Series tab. On a stand-in, `false` records that its
    /// `vod` category turned out to hold no series; the next sync removes it.
    var holdsOnlySeries: Bool?

    init(apiId: String, name: String, parentId: Int, typeRaw: String, playlist: Playlist? = nil) {
        id = "\(playlist?.id.uuidString ?? "unknown")-\(typeRaw)-\(apiId)"
        self.apiId = apiId
        self.name = name
        self.parentId = parentId
        self.typeRaw = typeRaw
        self.playlist = playlist
    }
}

extension Category {
    var type: CategoryType {
        get { CategoryType(rawValue: typeRaw) ?? .live }
        set { typeRaw = newValue.rawValue }
    }

    convenience init(apiId: String, name: String, parentId: Int, type: CategoryType, playlist: Playlist? = nil) {
        self.init(apiId: apiId, name: name, parentId: parentId, typeRaw: type.rawValue, playlist: playlist)
    }

    /// The categories the Movies tab lists. `!= true` would drop the rows where
    /// `holdsOnlySeries` is `nil`: SQLite compares NULL as neither.
    static var shownInMovies: Predicate<Category> {
        #Predicate {
            $0.typeRaw == "vod" && $0.isHidden == false && ($0.holdsOnlySeries == nil || $0.holdsOnlySeries == false)
        }
    }

    /// The category that holds the series a Stalker portal lists in this `vod`
    /// one (see `StalkerVODSeries`); nil for every other category.
    var stalkerSeriesCategoryId: String? {
        guard type == .vod, let playlist, playlist.sourceType == .stalker else { return nil }
        return StalkerVODSeries.idPrefix(playlistId: playlist.id) + apiId
    }

    /// The other row of a Stalker `vod` category and its series stand-in.
    private var stalkerCounterpartId: String? {
        if let stalkerSeriesCategoryId { return stalkerSeriesCategoryId }
        guard type == .series, let playlist, playlist.sourceType == .stalker,
              let source = StalkerVODSeries.sourceCategory(of: apiId) else { return nil }
        return "\(playlist.id.uuidString)-\(CategoryType.vod.rawValue)-\(source)"
    }

    /// Locks or unlocks the category for child profiles. A `vod` category and
    /// its stand-in are one category on the portal, so they share the lock.
    func toggleRestricted(in context: ModelContext) {
        isRestricted.toggle()
        guard let id = stalkerCounterpartId else { return }
        var descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        (try? context.fetch(descriptor))?.first?.isRestricted = isRestricted
    }

    /// Whether the titles are still to be fetched from a Stalker portal, which
    /// happens when the category is opened.
    var awaitsStalkerImport: Bool {
        contentImportedAt == nil && playlist?.sourceType == .stalker
    }

    /// How long an on-demand Stalker category import stays fresh. Past this,
    /// opening the category revalidates it against the portal in the background
    /// (see `MovieCategoryView` / `SeriesCategoryView`) so provider-added titles
    /// surface without a manual refresh — the only refresh path tvOS has.
    static let stalkerContentTTL: TimeInterval = 24 * 60 * 60

    /// Whether the last on-demand import is old enough to revalidate. `true`
    /// when the category was never imported at all.
    var stalkerContentStale: Bool {
        guard let contentImportedAt else { return true }
        return Date().timeIntervalSince(contentImportedAt) > Self.stalkerContentTTL
    }
}
