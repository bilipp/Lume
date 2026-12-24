//
//  ProfileImage.swift
//  Lume
//

import SwiftUI

/// A TMDB profile photo: a spinner while it loads, a person glyph when there
/// is none or it fails. Callers size and clip it.
struct ProfileImage: View {
    let path: String?
    let size: String
    let maxPixelSize: CGFloat
    let placeholderFill: Color
    let iconFont: Font
    let iconStyle: AnyShapeStyle

    init(
        path: String?,
        size: String = "w185",
        maxPixelSize: CGFloat,
        placeholderFill: Color,
        iconFont: Font,
        iconStyle: some ShapeStyle
    ) {
        self.path = path
        self.size = size
        self.maxPixelSize = maxPixelSize
        self.placeholderFill = placeholderFill
        self.iconFont = iconFont
        self.iconStyle = AnyShapeStyle(iconStyle)
    }

    var body: some View {
        CachedAsyncImage(url: TMDBClient.profileURL(path, size: size), maxPixelSize: maxPixelSize) { phase in
            switch phase {
            case let .success(image):
                image.resizable().aspectRatio(contentMode: .fill)
            case .empty where path != nil:
                Rectangle().fill(placeholderFill).overlay { ProgressView() }
            default:
                Rectangle().fill(placeholderFill)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(iconFont)
                            .foregroundStyle(iconStyle)
                    }
            }
        }
    }
}
