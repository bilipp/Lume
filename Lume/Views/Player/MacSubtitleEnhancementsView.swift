//
//  MacSubtitleEnhancementsView.swift
//  Lume
//
//  Self-contained dark glass popover/panel housing:
//   - Automatic subtitle download toggle (Bazarr -> OpenSubtitles)
//   - Live subtitle delay ±10 s (slider, stepper, quick -0.5 / Reset / +0.5)
//   - On-device English -> Arabic subtitle translation on Mac (Apple Translation)
//
//  Also exports `SubtitleDelayOSDBadge` and `SubtitleEnhancementsButton` so the
//  player host can mount everything cleanly in just a few lines.
//

import SwiftUI

#if os(macOS)
    import Translation
#endif

struct MacSubtitleEnhancementsView: View {
    @Bindable var autoSubtitles: AutoSubtitleCoordinator
    @Bindable var delayController: SubtitleDelayController
    @Bindable var translator: MacSubtitleTranslator

    /// Active sidecar subtitle available for translation or delay shifting.
    let activeSubtitle: ExternalSubtitle?
    /// Called when translation or delay switching wants to attach a subtitle live to the engine.
    let onApplySubtitle: (ExternalSubtitle) -> Void
    /// Optional button to open the full Bazarr / OpenSubtitles browser sheet.
    var onOpenSubtitleSearch: (() -> Void)?

    @AppStorage(AutoSubtitleCoordinator.enabledKey) private var autoDownloadEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider().overlay(.white.opacity(0.1))
            delaySection
            Divider().overlay(.white.opacity(0.1))
            translationSection
            Divider().overlay(.white.opacity(0.1))
            autoDownloadSection
        }
        .padding(16)
        .frame(width: 316)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
        .modifier(MacTranslationTaskAttachment(translator: translator))
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "captions.bubble.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text("Subtitle Tools")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Spacer()
            if let onOpenSubtitleSearch {
                Button(action: onOpenSubtitleSearch) {
                    Label("Browse", systemImage: "magnifyingglass")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Delay ±10s

    private var delaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Timing Delay")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(verbatim: delayController.formattedDelay)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(delayController.isZero ? .white.opacity(0.7) : Color.accentColor)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.08), in: Capsule())
            }

            HStack(spacing: 8) {
                Button {
                    delayController.adjust(by: -SubtitleDelayController.step)
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.weight(.bold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(Text("Show subtitles 0.25 s earlier"))

                Slider(
                    value: Binding(
                        get: { delayController.delaySeconds },
                        set: { delayController.setDelay($0, showOSD: true) }
                    ),
                    in: SubtitleDelayController.range,
                    step: SubtitleDelayController.step
                )
                .environment(\.layoutDirection, .leftToRight)

                Button {
                    delayController.adjust(by: SubtitleDelayController.step)
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(Text("Show subtitles 0.25 s later"))
            }

            HStack(spacing: 8) {
                quickDelayButton(label: "−0.5s") { delayController.adjust(by: -0.5) }
                Button {
                    delayController.reset()
                } label: {
                    Text("Reset")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(delayController.isZero)
                quickDelayButton(label: "+0.5s") { delayController.adjust(by: 0.5) }
            }
        }
    }

    private func quickDelayButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label)
                .font(.caption.monospacedDigit().weight(.medium))
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - English -> Arabic translation

    private var translationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Arabic Translation")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text("On-Device")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.5))
            }

            if let subtitle = activeSubtitle ?? translator.originalSubtitle {
                Text(verbatim: subtitle.label)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)

                translationActionContent(for: subtitle)
            } else {
                Text("Load an SRT or WebVTT subtitle track to translate it to Arabic on this Mac.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func translationActionContent(for subtitle: ExternalSubtitle) -> some View {
        switch translator.state {
        case .idle:
            Button {
                translator.translateToArabic(subtitle, onComplete: onApplySubtitle)
            } label: {
                Label("Translate to Arabic", systemImage: "translate")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

        case .checkingAvailability:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking Arabic language pack…")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }

        case .needsLanguagePack:
            VStack(alignment: .leading, spacing: 6) {
                Text("Arabic language pack is required. macOS can download it for offline translation.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    translator.translateToArabic(subtitle, onComplete: onApplySubtitle)
                } label: {
                    Label("Download & Translate", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case let .translating(done, total):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: translator.state.progressFraction)
                    .progressViewStyle(.linear)
                HStack {
                    Text("Translating \(done) / \(total)…")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button("Cancel") {
                        translator.cancel()
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.7))
                }
            }

        case .completed:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Text(translator.showingArabic ? "Showing Arabic" : "Showing Original")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button(translator.showingArabic ? "Original" : "Arabic") {
                    translator.toggleOriginalOrArabic(apply: onApplySubtitle)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case let .unavailable(message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)

        case let .failed(message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    translator.translateToArabic(subtitle, onComplete: onApplySubtitle)
                } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Automatic download toggle

    private var autoDownloadSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $autoDownloadEnabled) {
                Text("Auto-download subtitles")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Text("Checks Bazarr first, then OpenSubtitles when no subtitle is selected.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Translation task attachment

private struct MacTranslationTaskAttachment: ViewModifier {
    @Bindable var translator: MacSubtitleTranslator

    func body(content: Content) -> some View {
        #if os(macOS)
            if #available(macOS 15.0, *) {
                content.translationTask(translator.configuration) { session in
                    await translator.performTranslation(using: session)
                }
            } else {
                content
            }
        #else
            content
        #endif
    }
}

// MARK: - Floating OSD badge for delay adjustments

struct SubtitleDelayOSDBadge: View {
    let delayController: SubtitleDelayController

    var body: some View {
        if delayController.osdVisible {
            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Subtitle Delay")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                Text(verbatim: delayController.formattedDelay)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.72), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
            .allowsHitTesting(false)
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }
    }
}

// MARK: - Convenience toolbar button with popover

struct SubtitleEnhancementsButton: View {
    @Bindable var autoSubtitles: AutoSubtitleCoordinator
    @Bindable var delayController: SubtitleDelayController
    @Bindable var translator: MacSubtitleTranslator
    let activeSubtitle: ExternalSubtitle?
    let onApplySubtitle: (ExternalSubtitle) -> Void
    var onOpenSubtitleSearch: (() -> Void)?

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: delayController.isZero ? "captions.bubble" : "timer")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(delayController.isZero ? .white : Color.accentColor)
        }
        .buttonStyle(.plain)
        .help(Text("Subtitle Delay & Translation"))
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            MacSubtitleEnhancementsView(
                autoSubtitles: autoSubtitles,
                delayController: delayController,
                translator: translator,
                activeSubtitle: activeSubtitle,
                onApplySubtitle: onApplySubtitle,
                onOpenSubtitleSearch: onOpenSubtitleSearch
            )
        }
    }
}
