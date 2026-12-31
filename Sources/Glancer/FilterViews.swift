import CoreImage
import GlancerCore
import SwiftUI

/// Small pictures of what each filter does, drawn once and off the main thread.
actor FilterPreviews {
    static let shared = FilterPreviews()
    private var images: [PictureFilter: CGImage] = [:]
    private let context = CIContext()
    /// Just the face, so that it can be recognized at the size of a button.
    private lazy var face = CIImage(cgImage: DemoPicture.image).cropped(to: CGRect(x: 395, y: 105, width: 490, height: 490))

    func image(_ filter: PictureFilter) -> CGImage? {
        if let image = images[filter] { return image }
        let picture = filter.apply(to: face).transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25), highQualityDownsample: true)
        let image = context.createCGImage(picture, from: picture.extent.insetBy(dx: 1, dy: 1))
        images[filter] = image
        return image
    }
}

struct FilterPreview: View {
    let filter: PictureFilter
    @ViewState private var image: CGImage?

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
        }
        .task { image = await FilterPreviews.shared.image(filter) }
    }
}

/// The filters in a row, inside the mirror.
struct FilterStrip: View {
    @ObservedObject var preferences: Preferences
    let showsNames: Bool

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(PictureFilter.allCases) { filter in
                        let isOn = preferences.filter == filter
                        Button { preferences.filter = filter } label: {
                            VStack(spacing: 3) {
                                FilterPreview(filter: filter).frame(width: 32, height: 32).clipShape(Circle())
                                    .overlay(Circle().strokeBorder(isOn ? Color.accentColor : .white.opacity(0.5), lineWidth: isOn ? 2.5 : 1))
                                if showsNames { Text(filter.title).font(.system(size: 9.5, weight: isOn ? .bold : .medium)).lineLimit(1).fixedSize() }
                            }
                            .frame(width: showsNames ? 46 : 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(filter.fullTitle).accessibilityLabel(filter.fullTitle).accessibilityAddTraits(isOn ? .isSelected : [])
                        .id(filter)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { reader.scrollTo(preferences.filter, anchor: .center) }
        }
        .frame(maxWidth: CGFloat(PictureFilter.allCases.count) * (showsNames ? 50 : 40) + 12)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .floatingSurface(in: RoundedRectangle(cornerRadius: 16))
    }
}
