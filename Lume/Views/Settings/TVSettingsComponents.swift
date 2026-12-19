//
//  TVSettingsComponents.swift
//  Lume
//
//  Shared building blocks for the tvOS settings surfaces (Settings, Add
//  Playlist, Playlist detail). They give all three a single minimal, flat look
//  that mirrors the Apple TV Settings app: compact rows, small uppercase
//  section labels, and a quiet light focus highlight with no scale or shadow.
//

#if os(tvOS)

    import SwiftUI

    // MARK: - Metrics

    enum TVSettingsMetrics {
        static let rowFontSize: CGFloat = 26
        static let rowHPadding: CGFloat = 20
        static let rowVPadding: CGFloat = 14
        static let rowCornerRadius: CGFloat = 10
        static let labelFontSize: CGFloat = 18
        static let secondaryFontSize: CGFloat = 20
        static let statusFontSize: CGFloat = 24
        static let titleFontSize: CGFloat = 46
        static let contentMaxWidth: CGFloat = 760
        /// Width of the Settings detail pane content (sits next to the rail, so
        /// it gets a touch more room than the full-screen `contentMaxWidth`).
        static let detailMaxWidth: CGFloat = 860
        /// Width of a secondary column sitting beside a `contentMaxWidth` one.
        static let sideColumnWidth: CGFloat = 560
        static let background = Color(white: 0.09)
    }

    extension View {
        /// The flat dark fill shared by every tvOS settings surface.
        func tvSettingsBackground() -> some View {
            background(TVSettingsMetrics.background.ignoresSafeArea())
        }

        /// Frames a Settings pane's content beside the rail: its top level
        /// with the rail's first row, room below the last to scroll it clear.
        func tvSettingsPaneContent(maxWidth: CGFloat = TVSettingsMetrics.detailMaxWidth) -> some View {
            frame(maxWidth: maxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)
                .padding(.bottom, 72)
        }

        /// The quiet secondary line shared by the status and empty-state
        /// messages, inset to line up with the row labels above it.
        func tvSettingsSecondaryText() -> some View {
            font(.system(size: TVSettingsMetrics.statusFontSize))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
        }
    }

    // MARK: - Section label

    /// A small uppercase grouped-section header.
    struct TVSettingsSectionLabel: View {
        private let title: Text

        init(_ title: LocalizedStringKey) {
            self.title = Text(title)
        }

        init(verbatim title: String) {
            self.title = Text(verbatim: title)
        }

        var body: some View {
            // `.textCase` uppercases the *localized* string for display while the
            // catalog lookup still happens on the original-case key.
            title
                .textCase(.uppercase)
                .font(.system(size: TVSettingsMetrics.labelFontSize, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.bottom, 4)
        }
    }

    // MARK: - Read-only value row

    /// A non-interactive label/value row for read-only information. Not
    /// focusable, so the focus engine skips it and moves between the actual
    /// controls — matching the Apple TV Settings information rows.
    struct TVSettingsValueRow<Value: View>: View {
        private let label: LocalizedStringKey
        private let value: Value

        init(_ label: LocalizedStringKey, @ViewBuilder value: () -> Value) {
            self.label = label
            self.value = value()
        }

        var body: some View {
            HStack(spacing: 16) {
                Text(label)
                Spacer(minLength: 16)
                value
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: TVSettingsMetrics.rowFontSize))
            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            .padding(.vertical, TVSettingsMetrics.rowVPadding + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: TVSettingsMetrics.rowCornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
        }
    }

    extension TVSettingsValueRow where Value == Text {
        init(_ label: LocalizedStringKey, value: String) {
            // `value` is dynamic data (a name, URL, status), so it stays verbatim.
            self.init(label) { Text(verbatim: value) }
        }
    }

    // MARK: - Action row

    /// A full-width row that runs an action: icon, title, and a spinner while
    /// `isBusy`.
    struct TVSettingsActionRow: View {
        private let title: LocalizedStringKey
        private let systemImage: String
        private let isDestructive: Bool
        private let isBusy: Bool
        private let action: () -> Void

        init(
            _ title: LocalizedStringKey,
            systemImage: String,
            isDestructive: Bool = false,
            isBusy: Bool = false,
            action: @escaping () -> Void
        ) {
            self.title = title
            self.systemImage = systemImage
            self.isDestructive = isDestructive
            self.isBusy = isBusy
            self.action = action
        }

        var body: some View {
            Button(action: action) {
                HStack(spacing: 16) {
                    Image(systemName: systemImage)
                        .font(.system(size: 22, weight: .medium))
                    Text(title)
                    Spacer(minLength: 0)
                    if isBusy { ProgressView() }
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle(isDestructive: isDestructive))
        }
    }

    // MARK: - Labelled text field

    /// A labelled input row. The field itself keeps the native tvOS appearance
    /// (its focus treatment is system-drawn and can't be cleanly replaced); only
    /// the small uppercase label and spacing are ours.
    struct TVSettingsField: View {
        let title: LocalizedStringKey
        let placeholder: LocalizedStringKey
        @Binding var text: String
        var isSecure: Bool = false
        var contentType: UITextContentType?

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .textCase(.uppercase)
                    .font(.system(size: TVSettingsMetrics.labelFontSize, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                Group {
                    if isSecure {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .font(.system(size: TVSettingsMetrics.rowFontSize))
                .textContentType(contentType)
                .autocorrectionDisabled()
            }
        }
    }

    /// Runs `body` once a field's keyboard has dismissed: tvOS hands focus back
    /// to the field as it does, overriding a focus write made right away.
    func afterTVKeyboardDismiss(_ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            body()
        }
    }

    // MARK: - Reorderable row

    /// One row of a reorderable tvOS settings list: caller-supplied leading
    /// content, then up / down controls and an optional remove button. The row
    /// is a full-width focus band — a narrow target wouldn't catch "down" from
    /// the row above.
    ///
    /// `onMove` receives the offset (-1 / +1); `name` is only used for the
    /// controls' VoiceOver labels.
    struct TVSettingsReorderRow<Leading: View>: View {
        private let name: String
        private let index: Int
        private let count: Int
        private let onMove: (Int) -> Void
        private let onRemove: (() -> Void)?
        private let leading: Leading

        init(
            name: String,
            index: Int,
            count: Int,
            onMove: @escaping (Int) -> Void,
            onRemove: (() -> Void)? = nil,
            @ViewBuilder leading: () -> Leading
        ) {
            self.name = name
            self.index = index
            self.count = count
            self.onMove = onMove
            self.onRemove = onRemove
            self.leading = leading()
        }

        var body: some View {
            HStack(spacing: 16) {
                leading

                Spacer(minLength: 0)

                Button {
                    onMove(-1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(TVContentIconButtonStyle())
                .disabled(index == 0)
                .accessibilityLabel("Move \(name) up")

                Button {
                    onMove(1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(TVContentIconButtonStyle())
                .disabled(index == count - 1)
                .accessibilityLabel("Move \(name) down")

                if let onRemove {
                    Button(action: onRemove) {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(TVContentIconButtonStyle())
                    .accessibilityLabel("Remove \(name)")
                }
            }
            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            .padding(.vertical, TVSettingsMetrics.rowVPadding)
            .background(
                RoundedRectangle(cornerRadius: TVSettingsMetrics.rowCornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
        }
    }

    // MARK: - Reordering

    extension Array {
        /// Swaps the element at `index` with the one `offset` slots away,
        /// reporting whether the move was in bounds.
        mutating func move(at index: Int, by offset: Int) -> Bool {
            let target = index + offset
            guard indices.contains(index), indices.contains(target) else { return false }
            swapAt(index, target)
            return true
        }
    }

    // MARK: - Button styles

    /// A minimal full-width content row: a faint resting fill that turns to a
    /// quiet light highlight with dark text when focused. Flat — no scale or
    /// shadow. Pass `isDestructive` for a red treatment.
    struct TVSettingsRowButtonStyle: ButtonStyle {
        var isDestructive: Bool = false

        func makeBody(configuration: Configuration) -> some View {
            StyleBody(configuration: configuration, isDestructive: isDestructive)
        }

        struct StyleBody: View {
            let configuration: ButtonStyleConfiguration
            let isDestructive: Bool
            @Environment(\.isFocused) private var isFocused
            @Environment(\.isEnabled) private var isEnabled

            var body: some View {
                let foreground: Color = isDestructive
                    ? (isFocused ? .white : .red)
                    : (isFocused ? .black : .white)
                let fill: AnyShapeStyle = isFocused
                    ? (isDestructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(Color.white.opacity(0.95)))
                    : AnyShapeStyle(Color.white.opacity(0.05))
                return configuration.label
                    .font(.system(size: TVSettingsMetrics.rowFontSize))
                    .foregroundStyle(foreground)
                    .opacity(isEnabled ? 1 : 0.4)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                    .padding(.vertical, TVSettingsMetrics.rowVPadding + 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: TVSettingsMetrics.rowCornerRadius, style: .continuous)
                            .fill(fill)
                    )
                    .animation(.easeOut(duration: 0.15), value: isFocused)
            }
        }
    }

    /// A compact, auto-width action button (e.g. Add Playlist / Cancel). Quiet
    /// resting fill, light highlight with dark text on focus. `prominent` gives a
    /// slightly stronger resting fill for the primary action.
    struct TVSettingsActionButtonStyle: ButtonStyle {
        var prominent: Bool = false

        func makeBody(configuration: Configuration) -> some View {
            StyleBody(configuration: configuration, prominent: prominent)
        }

        struct StyleBody: View {
            let configuration: ButtonStyleConfiguration
            let prominent: Bool
            @Environment(\.isFocused) private var isFocused
            @Environment(\.isEnabled) private var isEnabled

            var body: some View {
                let restFill = prominent ? Color.white.opacity(0.16) : Color.white.opacity(0.06)
                return configuration.label
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(isFocused ? .black : .white)
                    .opacity(isEnabled ? 1 : 0.4)
                    .padding(.horizontal, 40)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: TVSettingsMetrics.rowCornerRadius, style: .continuous)
                            .fill(isFocused ? AnyShapeStyle(Color.white.opacity(0.95)) : AnyShapeStyle(restFill))
                    )
                    .animation(.easeOut(duration: 0.15), value: isFocused)
            }
        }
    }

#endif
