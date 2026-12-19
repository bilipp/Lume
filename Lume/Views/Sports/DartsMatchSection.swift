//
//  DartsMatchSection.swift
//  Lume
//
//  A finished darts match on the game page: legs per set and each player's
//  3-dart average, 180s, checkout percentage and highest checkout, in place of
//  the Timeline / Stats / Lineup tabs. The PDC timeline has neither before the
//  result, so nothing shows until then.
//

import SwiftUI

/// What `DartsMatchSection` and `TVDartsMatchSection` render, or `nil` when a
/// game is not a finished darts match with legs or stats to show.
struct DartsMatchSummary: Equatable {
    /// One line of a block: a title and each player's figure, each spoken on
    /// its own under its own label.
    struct Row: Equatable {
        let title: String
        let home: Cell
        let away: Cell
    }

    struct Cell: Equatable {
        let text: String
        let isLeading: Bool
        let accessibilityLabel: String
        let accessibilityValue: String?
    }

    let homeName: String
    let awayName: String
    /// Legs per set, in set order; empty for a match played in legs only.
    let setRows: [Row]
    let statRows: [Row]

    init?(detail: SportsEventDetail?, fixture: SportsFixture, hidingScores: Bool) {
        guard fixture.isDarts, fixture.status.state == .final, !hidingScores, let detail,
              let home = fixture.home?.team, let away = fixture.away?.team
        else { return nil }
        let sets = detail.periodScores ?? []
        guard !sets.isEmpty || !detail.teamStats.isEmpty else { return nil }
        let homeName = home.shortName.isEmpty ? home.name : home.shortName
        let awayName = away.shortName.isEmpty ? away.name : away.shortName
        self.homeName = homeName
        self.awayName = awayName
        setRows = sets.enumerated().map { index, set in
            let number = index + 1
            func cell(_ legs: Int, other: Int, player: String) -> Cell {
                Cell(
                    text: "\(legs)",
                    isLeading: legs > other,
                    accessibilityLabel: String(localized: "\(player), set \(number)"),
                    accessibilityValue: String(localized: "\(legs) legs")
                )
            }
            return Row(
                title: String(localized: "Set \(number)"),
                home: cell(set.home, other: set.away, player: homeName),
                away: cell(set.away, other: set.home, player: awayName)
            )
        }
        statRows = detail.teamStats.map { stat in
            func cell(_ text: String, player: String) -> Cell {
                Cell(text: text, isLeading: false, accessibilityLabel: "\(player), \(stat.localizedName)", accessibilityValue: nil)
            }
            return Row(
                title: stat.localizedName,
                home: cell(stat.homeDisplay, player: homeName),
                away: cell(stat.awayDisplay, player: awayName)
            )
        }
    }
}

struct DartsMatchSection: View {
    let summary: DartsMatchSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !summary.setRows.isEmpty {
                block("Legs per Set", rows: summary.setRows)
            }
            if !summary.statRows.isEmpty {
                block("Match Stats", rows: summary.statRows)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .glassEffectCompat(.regular, in: RoundedRectangle(cornerRadius: 16))
    }

    private func block(_ title: LocalizedStringKey, rows: [DartsMatchSummary.Row]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                playerHeader
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        rowTitle(row.title)
                        valueText(row.home)
                        valueText(row.away)
                    }
                }
            }
            .font(.subheadline)
        }
    }

    private var playerHeader: some View {
        GridRow {
            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            playerName(summary.homeName)
            playerName(summary.awayName)
        }
        .accessibilityHidden(true)
    }

    private func rowTitle(_ title: String) -> some View {
        Text(verbatim: title)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
    }

    private func playerName(_ name: String) -> some View {
        Text(verbatim: name)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .gridColumnAlignment(.trailing)
    }

    private func valueText(_ cell: DartsMatchSummary.Cell) -> some View {
        Text(verbatim: cell.text)
            .monospacedDigit()
            .fontWeight(cell.isLeading ? .bold : .semibold)
            .frame(minWidth: 56, alignment: .trailing)
            .gridColumnAlignment(.trailing)
            .accessibilityLabel(Text(verbatim: cell.accessibilityLabel))
            .accessibilityValue(Text(verbatim: cell.accessibilityValue ?? ""))
    }
}

#if os(tvOS)

    struct TVDartsMatchSection: View {
        let summary: DartsMatchSummary

        var body: some View {
            VStack(alignment: .leading, spacing: 36) {
                if !summary.setRows.isEmpty {
                    block("Legs per Set", rows: summary.setRows)
                }
                if !summary.statRows.isEmpty {
                    block("Match Stats", rows: summary.statRows)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func block(_ title: LocalizedStringKey, rows: [DartsMatchSummary.Row]) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                header
                ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                    row(item)
                }
            }
        }

        private var header: some View {
            HStack(spacing: 24) {
                Spacer(minLength: 0)
                playerName(summary.homeName)
                playerName(summary.awayName)
            }
            .padding(.horizontal, 16)
            .accessibilityHidden(true)
        }

        /// A focusable row so the focus engine can scroll to it; VoiceOver reads
        /// its two values, each under its own label.
        private func row(_ row: DartsMatchSummary.Row) -> some View {
            HStack(spacing: 24) {
                Text(verbatim: row.title)
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                value(row.home)
                value(row.away)
            }
            .tvFocusRow()
            .accessibilityElement(children: .contain)
        }

        private func playerName(_ name: String) -> some View {
            Text(verbatim: name)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: Self.valueWidth, alignment: .trailing)
        }

        private func value(_ cell: DartsMatchSummary.Cell) -> some View {
            Text(verbatim: cell.text)
                .font(.system(size: 28, weight: cell.isLeading ? .bold : .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: Self.valueWidth, alignment: .trailing)
                .accessibilityLabel(Text(verbatim: cell.accessibilityLabel))
                .accessibilityValue(Text(verbatim: cell.accessibilityValue ?? ""))
        }

        private static let valueWidth: CGFloat = 200
    }

#endif
