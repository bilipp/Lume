import SwiftUI

/// A capsule menu that picks one of a series' seasons.
struct SeasonPicker: View {
    let seasons: [Int]
    @Binding var selection: Int

    var body: some View {
        Menu {
            ForEach(seasons, id: \.self) { season in
                Button {
                    selection = season
                } label: {
                    if season == selection {
                        Label("Season \(season)", systemImage: "checkmark")
                    } else {
                        Text("Season \(season)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("Season \(selection)")
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.quaternary, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
