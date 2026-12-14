import SwiftUI

struct LoadingSkeleton: View {
    var radius: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var sweep = false

    var body: some View {
        Color.primary.opacity(0.11)
            .overlay {
                if !reduceMotion && scene == .active {
                    GeometryReader { frame in
                        LinearGradient(colors: [.clear, .white.opacity(0.13), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .offset(x: frame.size.width * (sweep ? 1 : -1))
                            .animation(.linear(duration: 1.55).repeatForever(autoreverses: false), value: sweep)
                            .onAppear { sweep = true }
                            .onDisappear { sweep = false }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct CarouselSkeleton: View {
    var body: some View {
        LoadingSkeleton()
            .overlay(alignment: .bottom) {
                VStack(spacing: 14) {
                    Capsule().frame(width: 198, height: 36)
                    Capsule().frame(width: 115, height: 13)
                    HStack(spacing: 11) {
                        ForEach(0..<10, id: \.self) { _ in Circle().frame(width: 7, height: 7) }
                    }
                    .padding(.top, 8)
                }
                .foregroundStyle(.white.opacity(0.16))
                .padding(.bottom, 15)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading featured games")
    }
}

struct ShelfSkeleton: View {
    let width: CGFloat
    let ratio: CGFloat

    var body: some View {
        let card = min(310, width * 0.67)
        VStack(alignment: .leading, spacing: 20) {
            LoadingSkeleton(radius: 8).frame(width: 168, height: 24)
            HStack(spacing: 14) {
                ForEach(0..<Int(ceil(width / max(1, card))), id: \.self) { _ in
                    LoadingSkeleton(radius: 22).frame(width: card, height: card / ratio)
                }
            }
        }
        .padding(.leading, 18)
        .frame(width: width, alignment: .leading)
        .clipped()
        .accessibilityHidden(true)
    }
}
