//
//  SmartZoomBarDetector.swift
//  Lume
//
//  Detects letterbox and pillarbox black bars for `PlayerAspectMode.smartZoom`
//  by reusing Lume's `HueFrameSource`, `HueFrameDownscaler`, and
//  `HueChannelLayout.activePicture(in:)`. Polls only while Smart Zoom is active
//  and smooths scale changes with hysteresis so dark scenes never pump.
//

import CoreGraphics
import Foundation
import Observation

/// Pure geometry math for Smart Zoom black-bar cropping, separated for testing.
nonisolated enum SmartZoomScaleMath {
    /// Upper clamp so extreme aspect ratios never over-crop dialogue or faces.
    static let maxSmartCropScale: CGFloat = 1.65

    /// Computes the uniform crop scale that removes symmetrical letterbox or
    /// pillarbox bars detected inside `grid`. Returns `1.0` when no significant
    /// bars are present (or the entire frame is dark).
    static func cropScale(for grid: HueFrameGrid) -> CGFloat {
        let active = HueChannelLayout.activePicture(in: grid)
        let activeWidthFraction = CGFloat(active.columns.count) / CGFloat(max(grid.width, 1))
        let activeHeightFraction = CGFloat(active.rows.count) / CGFloat(max(grid.height, 1))
        // Ignore single-pixel edge jitter (< 5% bars).
        guard activeWidthFraction < 0.95 || activeHeightFraction < 0.95 else { return 1.0 }
        let rawScale = max(1.0 / max(activeWidthFraction, 0.35), 1.0 / max(activeHeightFraction, 0.35))
        return min(max(rawScale, 1.0), maxSmartCropScale)
    }
}

@MainActor
@Observable
final class SmartZoomBarDetector {
    static let shared = SmartZoomBarDetector()

    /// Smoothed uniform zoom factor applied when `PlayerAspectMode.smartZoom` is active.
    private(set) var detectedScale: CGFloat = 1.0

    @ObservationIgnored private weak var source: (any HueFrameSource)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var pendingScale: CGFloat?
    @ObservationIgnored private var consecutiveMatches = 0

    private init() {}

    func setSource(_ newSource: (any HueFrameSource)?) {
        if source !== newSource {
            source = newSource
            resetState()
        }
        if isActive { restartLoop() }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            restartLoop()
        } else {
            pollTask?.cancel()
            pollTask = nil
            resetState()
        }
    }

    private func resetState() {
        detectedScale = 1.0
        pendingScale = nil
        consecutiveMatches = 0
    }

    private func restartLoop() {
        pollTask?.cancel()
        guard isActive, source != nil else { return }
        pollTask = Task { [weak self] in
            let downscaler = HueFrameDownscaler()
            while !Task.isCancelled {
                guard let self, self.isActive else { break }
                if let source = self.source {
                    let sample = source.latestFrame()
                    if case let .frame(frame) = sample {
                        let grid: HueFrameGrid? = await Task.detached(priority: .utility) {
                            switch frame {
                            case let .grid(existing): existing
                            case let .pixelBuffer(buffer): downscaler.grid(from: buffer)
                            }
                        }.value
                        if !Task.isCancelled, let grid {
                            self.ingest(scale: SmartZoomScaleMath.cropScale(for: grid))
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }

    private func ingest(scale candidate: CGFloat) {
        // Quantize to 0.02 steps so tiny luminance noise doesn't cause jitter.
        let quantized = (candidate * 50).rounded() / 50
        if abs(quantized - detectedScale) < 0.03 {
            pendingScale = nil
            consecutiveMatches = 0
            return
        }
        if let pending = pendingScale, abs(pending - quantized) < 0.03 {
            consecutiveMatches += 1
        } else {
            pendingScale = quantized
            consecutiveMatches = 1
        }
        // Require 3 consistent samples (~2s) before changing crop to prevent pumping on dark cuts.
        if consecutiveMatches >= 3 {
            detectedScale = quantized
            pendingScale = nil
            consecutiveMatches = 0
        }
    }
}
