import SwiftUI

/// Direct SwiftUI port of Aeri Windows' cover dissolve (`ytm-rs/src/ui/cover_fade.rs`):
/// keeps the previous cover visible underneath while the next cover loads, then dissolves
/// smoothly over `0.5 s` ease-in-out so skipping tracks never flashes an empty placeholder.
struct CrossfadingCoverView: View {
    @Environment(SettingsStore.self) private var settings

    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 14

    @State private var shownImage: UIImage?
    @State private var previousImage: UIImage?
    @State private var topOpacity: Double = 1.0
    @State private var loadedURL: URL?

    var body: some View {
        ZStack {
            if let previousImage, topOpacity < 0.999 {
                Image(uiImage: previousImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            }

            if let shownImage {
                Image(uiImage: shownImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
                    .opacity(topOpacity)
            } else {
                ArtworkImage(url: nil, size: size, cornerRadius: cornerRadius)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
        .task(id: url) {
            guard let url, url != loadedURL else { return }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data),
                  !Task.isCancelled else {
                return
            }
            loadedURL = url
            if shownImage == nil || settings.reduceAnimations {
                previousImage = nil
                shownImage = image
                topOpacity = 1.0
            } else {
                previousImage = shownImage
                shownImage = image
                topOpacity = 0.0
                let fadeSecs = 0.5 / max(settings.animationSpeed, 0.25)
                withAnimation(.easeInOut(duration: fadeSecs)) {
                    topOpacity = 1.0
                }
            }
        }
    }
}

/// Direct SwiftUI port of Aeri Windows' staggered cascade arrival (`ytm-rs/src/ui/arrive.rs`):
/// each card/shelf rises from `rise` pt below with `ease-out-quint` and `45 ms` step stagger (capped at 14).
struct CascadeArriveModifier: ViewModifier {
    @Environment(SettingsStore.self) private var settings

    let index: Int
    var rise: CGFloat = 16

    @State private var appeared = false

    func body(content: Content) -> some View {
        let disabled = settings.reduceAnimations
        let speed = max(settings.animationSpeed, 0.25)
        let delay = Double(min(index, 14)) * (0.045 / speed)
        let duration = 0.56 / speed

        content
            .opacity(disabled || appeared ? 1.0 : 0.0)
            .offset(y: (disabled || appeared) ? 0 : rise)
            .onAppear {
                guard !appeared else { return }
                if disabled {
                    appeared = true
                } else {
                    withAnimation(.spring(response: duration, dampingFraction: 0.88).delay(delay)) {
                        appeared = true
                    }
                }
            }
    }
}

extension View {
    func aeriArrive(index: Int, rise: CGFloat = 16) -> some View {
        modifier(CascadeArriveModifier(index: index, rise: rise))
    }
}
