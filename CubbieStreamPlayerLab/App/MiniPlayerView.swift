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
    @State private var dragStartCenter: CGPoint?
    @State private var didDrag = false

    var body: some View {
        ZStack {
            Color.black
            if playback.mountsVideo(.mini) {
                model.engine?.surface
            }
            if model.showSpinner {
                ProgressView().controlSize(.small).tint(.white)
            }
            VStack {
                HStack {
                    Spacer()
                    Button { playback.close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.black.opacity(0.72), in: Circle())
                    }
                    .accessibilityLabel("Close player")
                    .padding(7)
                }
                Spacer()
                HStack {
                    Spacer()
                    Button { playback.expand() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.black.opacity(0.72), in: Circle())
                    }
                    .accessibilityLabel("Expand to full player")
                    .padding(7)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.28), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if dragStartCenter == nil {
                        let frame = MiniPlayerLayout.frame(
                            container: container, topSafeArea: topSafeArea,
                            bottomSafeArea: bottomSafeArea, leadingSafeArea: leadingSafeArea,
                            trailingSafeArea: trailingSafeArea, center: center)
                        dragStartCenter = CGPoint(x: frame.midX, y: frame.midY)
                    }
                    guard let dragStartCenter else { return }
                    didDrag = MiniPlayerInteraction.isDrag(translation: value.translation)
                    guard didDrag else { return }
                    center = MiniPlayerLayout.clampedCenter(
                        CGPoint(x: dragStartCenter.x + value.translation.width,
                                y: dragStartCenter.y + value.translation.height),
                        container: container, topSafeArea: topSafeArea,
                        bottomSafeArea: bottomSafeArea, leadingSafeArea: leadingSafeArea,
                        trailingSafeArea: trailingSafeArea)
                }
                .onEnded { value in
                    if !didDrag && !MiniPlayerInteraction.isDrag(translation: value.translation) {
                        playback.expand()
                    }
                    dragStartCenter = nil
                    didDrag = false
                }
        )
        .accessibilityLabel("Return to full player")
        .accessibilityAddTraits(.isButton)
    }
}
