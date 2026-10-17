import SwiftUI

struct MiniPlayerView: View {
    let model: PlaybackViewModel
    let playback: PlaybackCoordinator
    @Binding var center: CGPoint?
    let container: CGSize
    let topSafeArea: CGFloat
    let bottomSafeArea: CGFloat
    let leadingSafeArea: CGFloat
    let trailingSafeArea: CGFloat
    @GestureState private var dragTranslation = CGSize.zero

    private var restingFrame: CGRect {
        MiniPlayerLayout.frame(
            container: container, topSafeArea: topSafeArea,
            bottomSafeArea: bottomSafeArea, leadingSafeArea: leadingSafeArea,
            trailingSafeArea: trailingSafeArea, center: center)
    }

    private var visibleDragOffset: CGSize {
        let start = restingFrame
        let destination = MiniPlayerLayout.clampedCenter(
            CGPoint(x: start.midX + dragTranslation.width,
                    y: start.midY + dragTranslation.height),
            container: container, topSafeArea: topSafeArea,
            bottomSafeArea: bottomSafeArea, leadingSafeArea: leadingSafeArea,
            trailingSafeArea: trailingSafeArea)
        return CGSize(width: destination.x - start.midX, height: destination.y - start.midY)
    }

    var body: some View {
        ZStack {
            Color.black
            if playback.mountsVideo(.mini) {
                model.engine?.surface
                    .allowsHitTesting(false)
            }
            if model.showSpinner {
                ProgressView().controlSize(.small).tint(.white)
                    .allowsHitTesting(false)
            }
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { playback.expand() }
                .gesture(
                    DragGesture(minimumDistance: MiniPlayerInteraction.dragThreshold,
                                coordinateSpace: .global)
                        .updating($dragTranslation) { value, translation, _ in
                            translation = value.translation
                        }
                        .onEnded { value in
                            let start = restingFrame
                            center = MiniPlayerLayout.clampedCenter(
                                CGPoint(x: start.midX + value.translation.width,
                                        y: start.midY + value.translation.height),
                                container: container, topSafeArea: topSafeArea,
                                bottomSafeArea: bottomSafeArea, leadingSafeArea: leadingSafeArea,
                                trailingSafeArea: trailingSafeArea)
                        }
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.28), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .overlay(alignment: .topTrailing) {
            Button { playback.close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.72), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close player")
            .padding(3)
        }
        .overlay(alignment: .bottomTrailing) {
            Button { playback.expand() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.72), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand to full player")
            .padding(3)
        }
        .offset(visibleDragOffset)
    }
}
