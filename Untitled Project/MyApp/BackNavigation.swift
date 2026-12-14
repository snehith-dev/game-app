import SwiftUI

struct GlassBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.backward")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("Back")
    }
}

extension View {
    func swipeBack(_ action: @escaping () -> Void) -> some View {
        modifier(EdgeBackGesture(action: action))
    }
}

private struct EdgeBackGesture: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                // Reserve only the screen edge so paging and video scrubbing stay independent.
                Color.clear
                    .frame(width: 16)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                        .onEnded { gesture in
                            let sign: CGFloat = direction == .rightToLeft ? -1 : 1
                            let distance = sign * gesture.translation.width
                            let projected = sign * gesture.predictedEndTranslation.width
                            guard distance > abs(gesture.translation.height) * 1.5,
                                  distance >= 64 || (distance >= 28 && projected >= 100) else { return }
                            action()
                        })
                    .accessibilityHidden(true)
            }
            .accessibilityAction(.escape) { action() }
    }
}
