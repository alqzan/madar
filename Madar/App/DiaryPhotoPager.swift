import SwiftUI
import MadarCore

/// A day's photos as one swipeable gallery (owner, 30 Nov 2026: «صور المذكرات تُسحب»). The first photo sits on the right,
/// dots show only with several photos, and neighbouring pages ease in with a slight scale while swiping (off under Reduce Motion).
struct DiaryPhotoPager<Actions: View>: View {
    let photos: [DiaryDisplayPhoto]
    let open: (UUID) -> Void
    @ViewBuilder let actions: (UUID) -> Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: UUID?

    private var selected: UUID? { photos.first { $0.id == current }?.id ?? photos.first?.id }
    private var position: Int { (photos.firstIndex { $0.id == selected } ?? 0) + 1 }
    private let digits = MadarNumberFormatter()

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(photos) { photo in
                    page(photo)
                        .containerRelativeFrame(.horizontal)
                        .scrollTransition(axis: .horizontal) { content, phase in
                            content
                                .scaleEffect(reduceMotion || phase.isIdentity ? 1 : 0.94)
                                .opacity(reduceMotion || phase.isIdentity ? 1 : 0.8)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) { if photos.count > 1 { dots.padding(.bottom, 10) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("صور هذا اليوم")
        .accessibilityValue(digits.string(position) + " من " + digits.string(photos.count))
        .accessibilityIdentifier("diary-photo-pager")
    }

    private func page(_ photo: DiaryDisplayPhoto) -> some View {
        Button { open(photo.id) } label: {
            DiaryDataThumbnail(data: photo.data, maxPixel: 450) { $0.resizable().scaledToFill() }
                .frame(maxWidth: .infinity)
                .aspectRatio(4.0 / 3.0, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                .contentShape(Rectangle())
        }
        .buttonStyle(.madarPlain).accessibilityLabel("افتح الصورة").accessibilityIdentifier("diary-photo-page")
        .contextMenu { actions(photo.id) }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(photos) { photo in
                Circle().fill(.white.opacity(photo.id == selected ? 1 : 0.45)).frame(width: 7, height: 7)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(0.35), in: .capsule)
        .accessibilityHidden(true)
    }
}
