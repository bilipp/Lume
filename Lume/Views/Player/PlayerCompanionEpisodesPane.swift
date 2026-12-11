#if os(iOS)
    import SwiftData
    import SwiftUI

    /// The portrait companion pane for the seasons and episodes of the playing series. Stream changes go
    /// through `onSelect`, which the host routes to `switchMedia(to:)`. Shows cached episodes only and
    /// never asks the provider.
    struct PlayerCompanionEpisodesPane: View {
        let media: PlayableMedia
        let onSelect: (PlayableMedia) -> Void

        @Environment(\.modelContext) private var modelContext
        @Environment(\.contentRestriction) private var contentRestriction

        @State private var content: PlayerCompanionEpisodeContent?
        /// The stream `content` was loaded for.
        @State private var contentMediaID: String?
        /// A season the viewer picked, kept only while the same stream plays: a
        /// new episode opens on its own season.
        @State private var seasonPick: SeasonPick?

        private struct SeasonPick: Hashable {
            let mediaID: String
            let season: Int
        }

        private struct LoadKey: Hashable {
            let mediaID: String
            let season: Int?
        }

        private var pickedSeason: Int? {
            guard let seasonPick, seasonPick.mediaID == media.id else { return nil }
            return seasonPick.season
        }

        var body: some View {
            Group {
                if let content {
                    if content.isEmpty {
                        ContentUnavailableView("No episodes available", systemImage: "rectangle.stack")
                    } else {
                        episodeList(content)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: LoadKey(mediaID: media.id, season: pickedSeason)) {
                await load()
            }
        }

        private func episodeList(_ content: PlayerCompanionEpisodeContent) -> some View {
            VStack(spacing: 0) {
                header(content)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(content.episodes) { episode in
                                PlayerCompanionEpisodeRow(
                                    episode: episode,
                                    isPlaying: episode.id == content.playingEpisodeID
                                ) {
                                    select(episode, in: content)
                                }
                                .id(episode.id)
                            }
                        }
                        .frame(maxWidth: PlayerPortraitLayout.readableWidth)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: content.playingEpisodeID, initial: true) { _, playingID in
                        guard let playingID, content.episodes.contains(where: { $0.id == playingID }) else { return }
                        Task { proxy.scrollTo(playingID, anchor: .center) }
                    }
                }
            }
        }

        private func header(_ content: PlayerCompanionEpisodeContent) -> some View {
            HStack {
                Text("Episodes")
                    .font(.headline)
                Spacer()
                if content.seasons.count > 1 {
                    SeasonPicker(
                        seasons: content.seasons,
                        selection: Binding(
                            get: { pickedSeason ?? content.season ?? content.seasons.first ?? 1 },
                            set: { seasonPick = SeasonPick(mediaID: media.id, season: $0) }
                        )
                    )
                }
            }
            .frame(maxWidth: PlayerPortraitLayout.readableWidth)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }

        private func select(_ episode: PlayerCompanionEpisode, in content: PlayerCompanionEpisodeContent) {
            guard episode.id != content.playingEpisodeID,
                  let target = PlayerCompanionEpisodeLoader.media(forEpisodeID: episode.id, in: modelContext)
            else { return }
            onSelect(target)
        }

        private func load() async {
            let mediaID = media.id
            let container = modelContext.container
            let loaded: PlayerCompanionEpisodeContent = if let season = pickedSeason, let content, contentMediaID == mediaID {
                await PlayerCompanionEpisodeLoader.load(season: season, of: content, container: container)
            } else {
                await PlayerCompanionEpisodeLoader.load(
                    for: media.contentRef,
                    season: pickedSeason,
                    restriction: contentRestriction,
                    container: container
                )
            }
            guard !Task.isCancelled else { return }
            contentMediaID = mediaID
            if content != loaded {
                content = loaded
            }
        }
    }

    /// One episode of the pane: still, number and title, runtime, resume bar.
    private struct PlayerCompanionEpisodeRow: View {
        let episode: PlayerCompanionEpisode
        let isPlaying: Bool
        let onTap: () -> Void

        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        private var stillSize: CGSize {
            horizontalSizeClass == .regular ? CGSize(width: 160, height: 90) : CGSize(width: 112, height: 63)
        }

        var body: some View {
            Button(action: onTap) {
                HStack(alignment: .top, spacing: 12) {
                    still
                    VStack(alignment: .leading, spacing: 3) {
                        Text(heading)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if isPlaying {
                            Text("Playing")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                        } else if let runtime = DetailFormat.minutes(episode.durationSecs) {
                            Text(runtime)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let progress = SeriesEpisodeProgress.resumeFraction(
                            watchProgress: episode.watchProgress,
                            durationSecs: episode.durationSecs,
                            isWatched: episode.isWatched
                        ) {
                            ProgressView(value: progress)
                                .progressViewStyle(.linear)
                                .tint(.accentColor)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .background {
                    if isPlaying {
                        RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.15))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isPlaying ? .isSelected : [])
        }

        private var heading: String {
            let number = String(localized: "E\(episode.episodeNumber)")
            return episode.title.isEmpty ? number : "\(number) · \(episode.title)"
        }

        private var still: some View {
            CachedAsyncImage(url: episode.imageURL, maxPixelSize: stillSize.width) { phase in
                switch phase {
                case let .success(image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Rectangle().fill(Color.gray.opacity(0.25))
                        .overlay {
                            Text("E\(episode.episodeNumber)")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: stillSize.width, height: stillSize.height)
            .watchedBadge(episode.isWatched)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
#endif
