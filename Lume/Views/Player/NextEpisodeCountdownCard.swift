//
//  NextEpisodeCountdownCard.swift
//  Lume
//
//  Floating 10-second Next Episode countdown card shown when playback reaches
//  the credits marker (when available) or the final ~35 seconds of an episode.
//  Features thumbnail, S/E label, title, smooth 10→0 progress ring & bar,
//  Play Now, and Cancel. Supports English & Arabic RTL cleanly.
//

import SwiftUI

nonisolated enum NextEpisodeTiming {
    static let countdownDuration: TimeInterval = 10
    static let fallbackLeadTime: TimeInterval = 35
    static let minimumEpisodeDuration: TimeInterval = 60

    /// Returns `(start, advanceAt)` in episode seconds, or `nil` when duration is
    /// too short or unknown. Uses the credits marker when plausible for this
    /// encode; otherwise starts ~35 seconds before the end.
    static func window(
        outro: IntroSegments.Segment?,
        duration: TimeInterval
    ) -> (start: TimeInterval, advanceAt: TimeInterval)? {
        guard duration.isFinite, duration > minimumEpisodeDuration else { return nil }
        let safeEnd = max(1, duration - 1)

        if let outro,
           outro.duration >= IntroSegments.minimumUsableDuration,
           outro.start > 0,
           outro.start < safeEnd - 2,
           duration - outro.end <= 90,
           outro.end <= duration + 2
        {
            let start = outro.start
            return (start, min(safeEnd, start + countdownDuration))
        }

        let start = max(0, duration - fallbackLeadTime)
        return (start, min(safeEnd, start + countdownDuration))
    }
}

struct NextEpisodeCountdownCard: View {
    let nextMedia: PlayableMedia
    let remaining: TimeInterval
    let totalDuration: TimeInterval = NextEpisodeTiming.countdownDuration
    let onPlayNow: () -> Void
    let onCancel: () -> Void

    private var clampedRemaining: TimeInterval {
        min(totalDuration, max(0, remaining))
    }

    private var displaySeconds: Int {
        max(0, Int(ceil(clampedRemaining)))
    }

    private var progressFraction: Double {
        guard totalDuration > 0 else { return 0 }
        return min(1, max(0, clampedRemaining / totalDuration))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                thumbnail

                VStack(alignment: .leading, spacing: 3) {
                    Text("UP NEXT")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.6))

                    if let subtitle = nextMedia.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                            .environment(\.layoutDirection, .leftToRight)
                    }

                    Text(verbatim: nextMedia.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                countdownRing
            }

            HStack(spacing: 8) {
                Button(action: onPlayNow) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("Play Now")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(.white, in: Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }

            // Thin linear progress bar depleting smoothly 10 → 0
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.16))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(0, proxy.size.width * progressFraction))
                        .animation(.linear(duration: 0.12), value: progressFraction)
                }
            }
            .frame(height: 3)
        }
        .padding(14)
        .frame(maxWidth: 380)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.black.opacity(0.76))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(0.08))

            if let url = nextMedia.posterURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        placeholderGlyph
                    }
                }
            } else {
                placeholderGlyph
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private var placeholderGlyph: some View {
        Image(systemName: "play.rectangle.fill")
            .font(.system(size: 18))
            .foregroundStyle(.white.opacity(0.45))
    }

    private var countdownRing: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progressFraction)
                .stroke(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.12), value: progressFraction)
            Text(verbatim: "\(displaySeconds)")
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        }
        .frame(width: 38, height: 38)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next episode in \(displaySeconds) seconds")
    }
}
