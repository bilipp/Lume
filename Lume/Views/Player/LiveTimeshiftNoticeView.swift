import SwiftUI

/// Shows the live window's notice briefly at the top of the player. Reads
/// only `notice`, so the window's ticks never re-render it.
struct LiveTimeshiftNoticeView: View {
    let state: LiveTimeshiftState
    var controlsVisible = false

    var body: some View {
        ZStack {
            if let notice = state.notice {
                StatusToast(
                    id: notice.id,
                    message: notice.message,
                    systemImage: notice.systemImage,
                    edge: .top,
                    duration: .seconds(4)
                ) {
                    if state.notice?.id == notice.id { state.notice = nil }
                }
                .task(id: notice.id) {
                    AccessibilityNotification.Announcement(notice.message).post()
                }
            }
        }
        .padding(.top, topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.25), value: state.notice)
        .allowsHitTesting(false)
    }

    /// Below the controls' 44 pt top bar while it is up. tvOS has no top bar.
    private var topInset: CGFloat {
        #if os(tvOS)
            0
        #else
            controlsVisible ? 56 : 0
        #endif
    }
}
