//
//  PosterBadgesOverlay.swift
//  Lume
//
//  Calm, Apple TV / Linear-grade poster badges for SwiftUI grid cards:
//  - Top-leading: compact quality micro-pills (4K, UHD, DV, HDR/HDR10)
//  - Bottom-trailing: subtle compact primary score chip (IMDb / RT / Metacritic)
//  - Hover reveal: compact bottom score strip with all available ratings
//
//  All badge tokens and numeric scores stay unmirrored in Arabic RTL while
//  corner alignments flip naturally via leading/trailing.
//

import SwiftUI

// MARK: - Grid Card Modifier

extension View {
    /// Overlays calm quality tags (top-leading), a quiet primary score chip
    /// (bottom-trailing when it will not collide with progress), and on macOS
    /// hover reveals the full compact IMDb / RT / Metacritic score strip.
    func posterBadges(
        _ metadata: PosterBadgeMetadata,
        hasProgress: Bool = false,
        isHovered: Bool = false
    ) -> some View {
        modifier(
            PosterBadgesModifier(
                metadata: metadata,
                hasProgress: hasProgress,
                isHovered: isHovered
            )
        )
    }
}

private struct PosterBadgesModifier: ViewModifier {
    let metadata: PosterBadgeMetadata
    let hasProgress: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        if metadata.isEmpty {
            content
        } else {
            content
                .overlay(alignment: .topLeading) {
                    if !metadata.quality.isEmpty {
                        PosterQualityBadgeRow(badges: metadata.quality)
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let primary = metadata.primaryScore, !hasProgress, !isHovered {
                        PosterCompactScoreChip(score: primary)
                            .padding(6)
                            .transition(.opacity)
                    }
                }
                #if os(macOS)
                    .overlay(alignment: .bottom) {
                        if isHovered, !metadata.scores.isEmpty {
                            PosterHoverRatingsBar(scores: metadata.scores)
                                .transition(.opacity)
                        }
                    }
                #endif
        }
    }
}

// MARK: - Top-Leading Quality Micro-Pills

struct PosterQualityBadgeRow: View {
    let badges: [PosterQualityBadge]

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(badges, id: \.self) { badge in
                Text(verbatim: badge.label)
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.45)
                    .foregroundStyle(badge.textColor)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2.5)
                    .background(Color(red: 0.025, green: 0.035, blue: 0.055).opacity(0.74), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(badge.borderColor, lineWidth: 0.75)
                    }
                    // Keep technical tokens like 4K / HDR / DV strictly LTR in Arabic.
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: badges.map(\.label).joined(separator: ", ")))
    }
}

// MARK: - Bottom-Trailing Compact Score Chip (Closed Posters)

struct PosterCompactScoreChip: View {
    let score: PosterScore

    var body: some View {
        HStack(spacing: 4) {
            PosterScoreGlyph(kind: score.kind, color: score.accentColor, size: 8)
            Text(verbatim: score.value)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2.5)
        .background(Color(red: 0.03, green: 0.042, blue: 0.068).opacity(0.74), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
        }
        // Keep score digits & symbols strictly LTR in Arabic RTL.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: score.accessibilityText))
    }
}

// MARK: - Hover Ratings Bar (Grid Cards)

struct PosterHoverRatingsBar: View {
    let scores: [PosterScore]

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: Color(red: 0.02, green: 0.028, blue: 0.045).opacity(0.86), location: 0.52),
                    .init(color: Color(red: 0.02, green: 0.028, blue: 0.045).opacity(0.97), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 56)
            .overlay(alignment: .bottomLeading) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3.5) {
                        ForEach(scores) { score in
                            PosterRatingPill(score: score)
                        }
                    }
                    .padding(.horizontal, 5)
                    .padding(.bottom, 6)
                }
                .scrollDisabled(true)
            }
        }
        .allowsHitTesting(false)
    }
}

struct PosterRatingPill: View {
    let score: PosterScore

    var body: some View {
        HStack(spacing: 3) {
            PosterScoreGlyph(kind: score.kind, color: score.accentColor, size: 7)
            Text(verbatim: score.kind.shortLabel)
                .font(.system(size: 8, weight: .bold))
                .tracking(0.15)
                .foregroundStyle(score.accentColor)
            Text(verbatim: score.value)
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.95))
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 4.2)
        .padding(.vertical, 2.5)
        .background(Color(red: 0.03, green: 0.042, blue: 0.068).opacity(0.80), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(score.accentColor.opacity(0.34), lineWidth: 0.75)
        }
        // Keep brand labels and score numbers unmirrored in Arabic RTL.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: score.accessibilityText))
    }
}

// MARK: - Crisp Minimal Source Glyph

private struct PosterScoreGlyph: View {
    let kind: PosterScoreKind
    let color: Color
    let size: CGFloat

    var body: some View {
        switch kind {
        case .imdb:
            Image(systemName: "star.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
        case .rottenTomatoes:
            Circle()
                .fill(color)
                .frame(width: size * 0.82, height: size * 0.82)
        case .metacritic:
            RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                .fill(color)
                .frame(width: size * 0.86, height: size * 0.86)
        }
    }
}
