import SwiftUI

/// A short message in a capsule at the top or bottom of a screen. It calls
/// `onExpire` once it has been shown for `duration`, unless `id` changed first.
struct StatusToast<ID: Hashable>: View {
    let id: ID
    let message: String
    let systemImage: String
    var edge: Edge = .bottom
    var duration: Duration = .seconds(3)
    let onExpire: () -> Void

    var body: some View {
        Label(message, systemImage: systemImage)
            .font(.callout.weight(.semibold))
            .lineLimit(2)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 8)
            .padding(.horizontal, 16)
            .padding(edge == .top ? .top : .bottom, 24)
            .transition(.move(edge: edge).combined(with: .opacity))
            .task(id: id) {
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                onExpire()
            }
    }
}
