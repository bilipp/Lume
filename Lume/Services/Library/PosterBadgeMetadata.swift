//
//  PosterBadgeMetadata.swift
//  Lume
//
//  Fast, cached quality (4K / UHD / DV / HDR / HDR10) and aggregator score
//  (IMDb / Rotten Tomatoes / Metacritic) extraction for movie and series
//  posters, plus pre-rendered 2x/3x CoreGraphics CGImage caching for the
//  60 fps AppKit/Core Animation poster rail on macOS.
//

import Foundation
import SwiftUI

#if os(macOS)
    import AppKit
    import CoreGraphics
    import CoreText
#endif

// MARK: - Quality Badge Model

nonisolated enum PosterQualityBadge: String, CaseIterable, Hashable, Sendable {
    case uhd4K = "4K"
    case uhd = "UHD"
    case dolbyVision = "DV"
    case hdr10 = "HDR10"
    case hdr = "HDR"

    var label: String { rawValue }

    /// Short uppercase style bucket used as part of image cache keys.
    var styleKey: String {
        switch self {
        case .uhd4K, .uhd: "res"
        case .dolbyVision: "dv"
        case .hdr10, .hdr: "hdr"
        }
    }

    var textColor: Color {
        switch self {
        case .uhd4K, .uhd:
            .white.opacity(0.94)
        case .dolbyVision:
            Color(red: 0.90, green: 0.87, blue: 1.0)
        case .hdr10, .hdr:
            Color(red: 0.98, green: 0.89, blue: 0.68)
        }
    }

    var borderColor: Color {
        switch self {
        case .uhd4K, .uhd:
            .white.opacity(0.20)
        case .dolbyVision:
            Color(red: 0.78, green: 0.72, blue: 1.0).opacity(0.32)
        case .hdr10, .hdr:
            Color(red: 0.98, green: 0.82, blue: 0.45).opacity(0.30)
        }
    }

    #if os(macOS)
        var textCGColor: CGColor {
            switch self {
            case .uhd4K, .uhd:
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.94)
            case .dolbyVision:
                CGColor(srgbRed: 0.90, green: 0.87, blue: 1.0, alpha: 0.96)
            case .hdr10, .hdr:
                CGColor(srgbRed: 0.98, green: 0.89, blue: 0.68, alpha: 0.96)
            }
        }

        var borderCGColor: CGColor {
            switch self {
            case .uhd4K, .uhd:
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22)
            case .dolbyVision:
                CGColor(srgbRed: 0.78, green: 0.72, blue: 1.0, alpha: 0.34)
            case .hdr10, .hdr:
                CGColor(srgbRed: 0.98, green: 0.82, blue: 0.45, alpha: 0.32)
            }
        }
    #endif
}

// MARK: - Score Badge Model

nonisolated enum PosterScoreKind: String, CaseIterable, Hashable, Sendable {
    case imdb
    case rottenTomatoes
    case metacritic

    var shortLabel: String {
        switch self {
        case .imdb: "IMDb"
        case .rottenTomatoes: "RT"
        case .metacritic: "MC"
        }
    }

    var fullName: String {
        switch self {
        case .imdb: "IMDb"
        case .rottenTomatoes: "Rotten Tomatoes"
        case .metacritic: "Metacritic"
        }
    }
}

nonisolated struct PosterScore: Hashable, Identifiable, Sendable {
    let kind: PosterScoreKind
    /// Compact, unmirrored score text (e.g. `"8.7"`, `"94%"`, `"82"`).
    let value: String
    /// Parsed numeric value (0...10 for IMDb, 0...100 for RT/Metacritic) used for tinting.
    let numeric: Double?

    var id: String { kind.rawValue }

    /// Tone bucket for color coding and image cache keying.
    var toneKey: String {
        switch kind {
        case .imdb:
            return "gold"
        case .rottenTomatoes:
            return (numeric ?? 0) >= 60 ? "fresh" : "rotten"
        case .metacritic:
            let score = numeric ?? 0
            if score >= 61 { return "good" }
            if score >= 40 { return "mixed" }
            return "low"
        }
    }

    var accentRGB: (r: Double, g: Double, b: Double) {
        switch kind {
        case .imdb:
            // Champagne gold
            (0.95, 0.79, 0.34)
        case .rottenTomatoes:
            // Fresh: coral-red · Rotten: calm mint
            (numeric ?? 0) >= 60 ? (0.96, 0.38, 0.31) : (0.38, 0.80, 0.66)
        case .metacritic:
            if (numeric ?? 0) >= 61 {
                (0.39, 0.77, 0.42) // green
            } else if (numeric ?? 0) >= 40 {
                (0.95, 0.73, 0.25) // amber
            } else {
                (0.92, 0.36, 0.33) // muted coral-red
            }
        }
    }

    var accentColor: Color {
        let c = accentRGB
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    var accessibilityText: String {
        "\(kind.fullName) \(value)"
    }

    #if os(macOS)
        var accentCGColor: CGColor {
            let c = accentRGB
            return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        }

        var borderCGColor: CGColor {
            let c = accentRGB
            return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 0.34)
        }
    #endif
}

// MARK: - Combined Metadata

nonisolated struct PosterBadgeMetadata: Hashable, Sendable {
    let quality: [PosterQualityBadge]
    let scores: [PosterScore]

    static let empty = PosterBadgeMetadata(quality: [], scores: [])

    var isEmpty: Bool {
        quality.isEmpty && scores.isEmpty
    }

    /// Best single score for the quiet closed-poster corner chip (IMDb > RT > Metacritic).
    var primaryScore: PosterScore? {
        scores.first
    }

    static func from(
        rawTitle: String,
        ratingsData: Data?,
        fallbackRating: Double? = nil,
        showcaseScore: Double? = nil,
        containerExtension: String? = nil
    ) -> PosterBadgeMetadata {
        let quality = PosterBadgeParser.qualityBadges(for: rawTitle, containerExtension: containerExtension)
        let scores = PosterBadgeParser.scores(
            from: ratingsData,
            fallbackRating: fallbackRating,
            showcaseScore: showcaseScore
        )
        return PosterBadgeMetadata(quality: quality, scores: scores)
    }

    @MainActor
    static func forMovie(_ movie: Movie, showcaseScore: Double? = nil) -> PosterBadgeMetadata {
        let fallback = movie.rating > 0 && movie.rating <= 10 ? movie.rating : nil
        return from(
            rawTitle: movie.name,
            ratingsData: movie.externalRatingsData,
            fallbackRating: fallback,
            showcaseScore: showcaseScore,
            containerExtension: movie.containerExtension
        )
    }

    @MainActor
    static func forSeries(_ series: Series, showcaseScore: Double? = nil) -> PosterBadgeMetadata {
        let parsed = series.rating.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let fallback = parsed.flatMap { ($0 > 0 && $0 <= 10) ? $0 : nil }
        return from(
            rawTitle: series.name,
            ratingsData: series.externalRatingsData,
            fallbackRating: fallback,
            showcaseScore: showcaseScore
        )
    }

    @MainActor
    static func forItem(_ item: HomeMediaItem, showcaseScore: Double? = nil) -> PosterBadgeMetadata {
        switch item {
        case let .movie(movie):
            forMovie(movie, showcaseScore: showcaseScore)
        case let .series(series):
            forSeries(series, showcaseScore: showcaseScore)
        case .live:
            .empty
        }
    }
}

// MARK: - Cached Parser

nonisolated enum PosterBadgeParser {
    private final class Caches: @unchecked Sendable {
        let lock = NSLock()
        var quality: [String: [PosterQualityBadge]] = [:]
        var scoresByData: [Data: [PosterScore]] = [:]
    }

    private static let caches = Caches()
    private static let maxQualityEntries = 8000
    private static let maxScoreEntries = 2000

    static func qualityBadges(for rawTitle: String, containerExtension: String? = nil) -> [PosterQualityBadge] {
        let key: String
        if let ext = containerExtension, !ext.isEmpty {
            key = "\(rawTitle)\0\(ext)"
        } else {
            key = rawTitle
        }

        caches.lock.lock()
        if let hit = caches.quality[key] {
            caches.lock.unlock()
            return hit
        }
        caches.lock.unlock()

        let parsed = parseQuality(rawTitle: rawTitle, containerExtension: containerExtension)

        caches.lock.lock()
        if caches.quality.count >= maxQualityEntries {
            caches.quality.removeAll(keepingCapacity: true)
        }
        caches.quality[key] = parsed
        caches.lock.unlock()

        return parsed
    }

    static func scores(
        from ratingsData: Data?,
        fallbackRating: Double?,
        showcaseScore: Double?
    ) -> [PosterScore] {
        var result: [PosterScore] = []
        if let ratingsData, !ratingsData.isEmpty {
            result = decodedScores(from: ratingsData)
        }

        // Fill IMDb from ShowcaseTitle (Cinemeta) or provider rating when missing.
        if !result.contains(where: { $0.kind == .imdb }) {
            let bestIMDb: Double? = if let showcaseScore, showcaseScore > 0, showcaseScore <= 10 {
                showcaseScore
            } else if let fallbackRating, fallbackRating > 0, fallbackRating <= 10 {
                fallbackRating
            } else {
                nil
            }
            if let bestIMDb {
                let formatted = String(format: "%.1f", bestIMDb)
                result.insert(PosterScore(kind: .imdb, value: formatted, numeric: bestIMDb), at: 0)
            }
        }

        return result
    }

    private static func decodedScores(from data: Data) -> [PosterScore] {
        caches.lock.lock()
        if let hit = caches.scoresByData[data] {
            caches.lock.unlock()
            return hit
        }
        caches.lock.unlock()

        let decoded = (try? JSONDecoder().decode([ExternalRating].self, from: data)) ?? []
        var imdb: PosterScore?
        var rt: PosterScore?
        var mc: PosterScore?

        for rating in decoded {
            switch rating.source {
            case .imdb where imdb == nil:
                let raw = rating.compactValue.trimmingCharacters(in: .whitespaces)
                if let num = Double(raw), num > 0, num <= 10 {
                    imdb = PosterScore(kind: .imdb, value: String(format: "%.1f", num), numeric: num)
                }
            case .rottenTomatoes where rt == nil:
                let cleaned = rating.value.replacingOccurrences(of: " ", with: "")
                let numStr = cleaned.replacingOccurrences(of: "%", with: "")
                if let num = Double(numStr), num >= 0, num <= 100 {
                    let display = num == num.rounded() ? "\(Int(num))%" : "\(numStr)%"
                    rt = PosterScore(kind: .rottenTomatoes, value: display, numeric: num)
                }
            case .metacritic where mc == nil:
                let raw = rating.compactValue.trimmingCharacters(in: .whitespaces)
                if let num = Double(raw), num >= 0, num <= 100 {
                    let display = num == num.rounded() ? "\(Int(num))" : raw
                    mc = PosterScore(kind: .metacritic, value: display, numeric: num)
                }
            default:
                break
            }
        }

        let ordered = [imdb, rt, mc].compactMap { $0 }

        caches.lock.lock()
        if caches.scoresByData.count >= maxScoreEntries {
            caches.scoresByData.removeAll(keepingCapacity: true)
        }
        caches.scoresByData[data] = ordered
        caches.lock.unlock()

        return ordered
    }

    private static let hdr10Tokens: Set<String> = ["HDR10", "HDR10+"]
    private static let hdrGenericTokens: Set<String> = ["HDR", "HLG"]
    private static let dvTokens: Set<String> = ["DV", "DOVI", "DOLBYVISION"]

    private static func parseQuality(rawTitle: String, containerExtension: String?) -> [PosterQualityBadge] {
        let tags = VariantTags(title: rawTitle)
        var upperTokens = Set(
            rawTitle.uppercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" })
                .map(String.init)
        )
        if let containerExtension, !containerExtension.isEmpty {
            for token in containerExtension.uppercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" })
            {
                upperTokens.insert(String(token))
            }
        }

        var badges: [PosterQualityBadge] = []

        // Resolution (only 4K / UHD — keep closed posters calm, skip HD/SD noise)
        if tags.quality == .uhd || upperTokens.contains("4K") || upperTokens.contains("2160P") || upperTokens.contains("UHD") {
            if upperTokens.contains("4K") || upperTokens.contains("2160P") || upperTokens.contains("8K") || tags.qualityLabel == "4K" {
                badges.append(.uhd4K)
            } else {
                badges.append(.uhd)
            }
        }

        // Dolby Vision
        let hasDV = tags.isDolbyVision
            || !upperTokens.isDisjoint(with: dvTokens)
            || rawTitle.range(of: "dolby-vision", options: .caseInsensitive) != nil
        if hasDV {
            badges.append(.dolbyVision)
        }

        // HDR / HDR10
        let hasHDR10 = !upperTokens.isDisjoint(with: hdr10Tokens)
        let hasHDR = tags.isHDR || !upperTokens.isDisjoint(with: hdrGenericTokens)
        if hasHDR10 {
            badges.append(.hdr10)
        } else if hasHDR {
            badges.append(.hdr)
        }

        return Array(badges.prefix(3))
    }
}

// MARK: - Pre-rendered CGImage Badge Cache (macOS Core Animation Rail)

#if os(macOS)
    nonisolated enum PosterBadgeImageCache {
        struct RenderedBadge: @unchecked Sendable {
            let image: CGImage
            let size: CGSize
        }

        private final class Store: @unchecked Sendable {
            let lock = NSLock()
            var images: [String: RenderedBadge] = [:]
        }

        private static let store = Store()
        private static let maxEntries = 512

        static func qualityImage(for badge: PosterQualityBadge, scale: CGFloat) -> RenderedBadge? {
            let bucket = normalizedScale(scale)
            let key = "q|\(badge.rawValue)|\(bucket)"
            return cached(key: key) {
                renderQualityPill(badge: badge, scale: CGFloat(bucket))
            }
        }

        static func closedScoreImage(for score: PosterScore, scale: CGFloat) -> RenderedBadge? {
            let bucket = normalizedScale(scale)
            let key = "cs|\(score.kind.rawValue)|\(score.value)|\(score.toneKey)|\(bucket)"
            return cached(key: key) {
                renderScorePill(score: score, includeLabel: false, scale: CGFloat(bucket))
            }
        }

        static func openScoreImage(for score: PosterScore, scale: CGFloat) -> RenderedBadge? {
            let bucket = normalizedScale(scale)
            let key = "os|\(score.kind.rawValue)|\(score.value)|\(score.toneKey)|\(bucket)"
            return cached(key: key) {
                renderScorePill(score: score, includeLabel: true, scale: CGFloat(bucket))
            }
        }

        private static func normalizedScale(_ scale: CGFloat) -> Int {
            max(2, min(3, Int(scale.rounded())))
        }

        private static func cached(key: String, builder: () -> RenderedBadge?) -> RenderedBadge? {
            store.lock.lock()
            if let hit = store.images[key] {
                store.lock.unlock()
                return hit
            }
            store.lock.unlock()

            guard let built = builder() else { return nil }

            store.lock.lock()
            if store.images.count >= maxEntries {
                store.images.removeAll(keepingCapacity: true)
            }
            store.images[key] = built
            store.lock.unlock()
            return built
        }

        // MARK: CoreGraphics / CoreText Renderers

        private static func renderQualityPill(badge: PosterQualityBadge, scale: CGFloat) -> RenderedBadge? {
            let boldFont = NSFont.systemFont(ofSize: 9.5, weight: .bold) as CTFont
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: boldFont,
                kCTForegroundColorAttributeName: badge.textCGColor,
                kCTKernAttributeName: 0.45 as CGFloat,
            ]
            let attrStr = CFAttributedStringCreate(nil, badge.label as CFString, attrs as CFDictionary)!
            let line = CTLineCreateWithAttributedString(attrStr)
            let textW = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            let padX: CGFloat = 5.5
            let width = ceil(textW + padX * 2)
            let height: CGFloat = 17
            let radius: CGFloat = 4.5

            guard let ctx = makeContext(width: width, height: height, scale: scale) else { return nil }
            drawPillBackground(
                in: ctx,
                width: width,
                height: height,
                radius: radius,
                fill: CGColor(srgbRed: 0.025, green: 0.035, blue: 0.055, alpha: 0.74),
                border: badge.borderCGColor,
                lineWidth: 0.75
            )

            let capH = CTFontGetCapHeight(boldFont)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: (width - textW) / 2, y: (height - capH) / 2 + 0.15)
            CTLineDraw(line, ctx)

            guard let cg = ctx.makeImage() else { return nil }
            return RenderedBadge(image: cg, size: CGSize(width: width, height: height))
        }

        private static func renderScorePill(score: PosterScore, includeLabel: Bool, scale: CGFloat) -> RenderedBadge? {
            let valueFont = NSFont.monospacedDigitSystemFont(ofSize: includeLabel ? 10.5 : 10.0, weight: .semibold) as CTFont
            let labelFont = NSFont.systemFont(ofSize: 9.0, weight: .bold) as CTFont
            let iconSize: CGFloat = includeLabel ? 8.5 : 8.0
            let padX: CGFloat = includeLabel ? 6.5 : 5.5
            let height: CGFloat = includeLabel ? 19.0 : 17.0
            let radius: CGFloat = includeLabel ? 5.0 : 4.5
            let iconGap: CGFloat = 4.0
            let labelGap: CGFloat = 3.5

            let labelLine: CTLine?
            let labelW: CGFloat
            if includeLabel {
                let labelAttrs: [CFString: Any] = [
                    kCTFontAttributeName: labelFont,
                    kCTForegroundColorAttributeName: score.accentCGColor,
                    kCTKernAttributeName: 0.25 as CGFloat,
                ]
                let labelAttr = CFAttributedStringCreate(nil, score.kind.shortLabel as CFString, labelAttrs as CFDictionary)!
                let line = CTLineCreateWithAttributedString(labelAttr)
                labelLine = line
                labelW = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            } else {
                labelLine = nil
                labelW = 0
            }

            let valAttrs: [CFString: Any] = [
                kCTFontAttributeName: valueFont,
                kCTForegroundColorAttributeName: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.94),
            ]
            let valAttr = CFAttributedStringCreate(nil, score.value as CFString, valAttrs as CFDictionary)!
            let valLine = CTLineCreateWithAttributedString(valAttr)
            let valW = ceil(CTLineGetTypographicBounds(valLine, nil, nil, nil))

            let contentW = iconSize + iconGap + (includeLabel ? labelW + labelGap : 0) + valW
            let width = ceil(padX * 2 + contentW)

            guard let ctx = makeContext(width: width, height: height, scale: scale) else { return nil }
            drawPillBackground(
                in: ctx,
                width: width,
                height: height,
                radius: radius,
                fill: CGColor(srgbRed: 0.03, green: 0.042, blue: 0.068, alpha: includeLabel ? 0.78 : 0.74),
                border: includeLabel ? score.borderCGColor : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14),
                lineWidth: 0.75
            )

            // Icon glyph (always unmirrored)
            var cursorX = padX
            let iconRect = CGRect(x: cursorX, y: (height - iconSize) / 2, width: iconSize, height: iconSize)
            drawScoreGlyph(kind: score.kind, color: score.accentCGColor, in: iconRect, ctx: ctx)
            cursorX += iconSize + iconGap

            ctx.textMatrix = .identity
            if let labelLine {
                let capH = CTFontGetCapHeight(labelFont)
                ctx.textPosition = CGPoint(x: cursorX, y: (height - capH) / 2 + 0.1)
                CTLineDraw(labelLine, ctx)
                cursorX += labelW + labelGap
            }

            let valCapH = CTFontGetCapHeight(valueFont)
            ctx.textPosition = CGPoint(x: cursorX, y: (height - valCapH) / 2 + 0.1)
            CTLineDraw(valLine, ctx)

            guard let cg = ctx.makeImage() else { return nil }
            return RenderedBadge(image: cg, size: CGSize(width: width, height: height))
        }

        private static func makeContext(width: CGFloat, height: CGFloat, scale: CGFloat) -> CGContext? {
            let pxW = max(1, Int(ceil(width * scale)))
            let pxH = max(1, Int(ceil(height * scale)))
            guard let ctx = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.scaleBy(x: scale, y: scale)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSmoothing(false)
            ctx.setShouldSmoothFonts(false)
            return ctx
        }

        private static func drawPillBackground(
            in ctx: CGContext,
            width: CGFloat,
            height: CGFloat,
            radius: CGFloat,
            fill: CGColor,
            border: CGColor,
            lineWidth: CGFloat
        ) {
            let inset = lineWidth / 2
            let rect = CGRect(x: inset, y: inset, width: width - lineWidth, height: height - lineWidth)
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(fill)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(border)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
        }

        private static func drawScoreGlyph(kind: PosterScoreKind, color: CGColor, in rect: CGRect, ctx: CGContext) {
            ctx.saveGState()
            ctx.setFillColor(color)
            switch kind {
            case .imdb:
                // Crisp 5-point star
                let cx = rect.midX
                let cy = rect.midY - 0.15
                let outerR = rect.width * 0.54
                let innerR = outerR * 0.44
                let path = CGMutablePath()
                for i in 0 ..< 10 {
                    let angle = Double.pi / 2 + Double(i) * Double.pi / 5
                    let r = i.isMultiple(of: 2) ? outerR : innerR
                    let pt = CGPoint(x: cx + CGFloat(cos(angle)) * r, y: cy + CGFloat(sin(angle)) * r)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                ctx.addPath(path)
                ctx.fillPath()
            case .rottenTomatoes:
                // Clean circle cue
                ctx.fillEllipse(in: rect.insetBy(dx: 1.0, dy: 1.0))
            case .metacritic:
                // Crisp rounded square cue
                let sq = rect.insetBy(dx: 0.7, dy: 0.7)
                let path = CGPath(roundedRect: sq, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
    }
#endif
