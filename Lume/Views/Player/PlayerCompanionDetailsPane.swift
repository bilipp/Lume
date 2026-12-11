#if os(iOS)
    import SwiftData
    import SwiftUI

    /// The portrait companion pane for the synopsis and cast of the playing movie or recording. Shows only what
    /// is already stored and never fetches metadata during playback.
    struct PlayerCompanionDetailsPane: View {
        let media: PlayableMedia

        @Environment(\.modelContext) private var modelContext
        @Environment(\.contentRestriction) private var contentRestriction

        @State private var loaded: LoadedDetails?

        private struct LoadedDetails: Equatable {
            let mediaID: String
            let details: PlayerCompanionDetails?
        }

        /// What the pane shows: the loaded details of the playing media, or
        /// just its title until they arrive or when nothing is stored.
        private var details: PlayerCompanionDetails {
            if let loaded, loaded.mediaID == media.id, let details = loaded.details { return details }
            return PlayerCompanionDetails(title: media.title)
        }

        var body: some View {
            let details = details
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(details)
                    if let synopsis = details.synopsis {
                        // The pane scrolls, so the synopsis runs in full.
                        Text(synopsis)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !details.cast.isEmpty {
                        castSection(details.cast)
                    }
                }
                .frame(maxWidth: PlayerPortraitLayout.readableWidth, alignment: .leading)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .task(id: LoadKey(mediaID: media.id, restriction: contentRestriction)) {
                await load()
            }
        }

        private struct LoadKey: Equatable {
            let mediaID: String
            let restriction: ContentRestriction
        }

        private func header(_ details: PlayerCompanionDetails) -> some View {
            let metadata = DetailMetadata(
                year: details.year,
                duration: DetailFormat.duration(details.durationSecs),
                rating: details.rating
            )
            return VStack(alignment: .leading, spacing: 6) {
                Text(details.title)
                    .font(.title3.weight(.bold))
                    .multilineTextAlignment(.leading)
                if metadata.hasContent {
                    MetadataLineView(metadata: metadata)
                }
            }
            .accessibilityElement(children: .combine)
        }

        private func castSection(_ cast: [String]) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Cast")
                    .font(.headline)
                Text(cast.joined(separator: ", "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .accessibilityElement(children: .combine)
        }

        private func load() async {
            let mediaID = media.id
            let result: PlayerCompanionDetails?
            if case .recording = media.contentRef {
                let store = RecordingServerStore.shared
                result = PlayerCompanionDetailsLoader.recordingDetails(
                    for: media,
                    among: store.recordings,
                    namespace: store.configService.activeServer?.progressNamespace
                )
            } else {
                result = await PlayerCompanionDetailsLoader.load(
                    for: media.contentRef, restriction: contentRestriction, container: modelContext.container
                )
            }
            guard !Task.isCancelled else { return }
            let next = LoadedDetails(mediaID: mediaID, details: result)
            if loaded != next { loaded = next }
        }
    }
#endif
