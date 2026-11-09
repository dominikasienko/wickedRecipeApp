import SwiftUI

/// Soft decorative glows anchored to the available container edges instead of
/// fixed points that only line up on one phone-sized screen.
struct WickedAmbientGlowLayer: View {
    var pinkOpacity: Double = 0.3
    var greenOpacity: Double = 0.3
    var blueOpacity: Double = 0

    var pinkDiameter: CGFloat = 300
    var greenDiameter: CGFloat = 250
    var blueDiameter: CGFloat = 280

    var body: some View {
        Color.clear
            .overlay(alignment: .topTrailing) {
                if pinkOpacity > 0 {
                    radialGlow(color: .glindaPink, opacity: pinkOpacity, diameter: pinkDiameter)
                        .offset(x: pinkDiameter * 0.35, y: -pinkDiameter * 0.33)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if greenOpacity > 0 {
                    radialGlow(color: .wickedGreen, opacity: greenOpacity, diameter: greenDiameter)
                        .offset(x: -greenDiameter * 0.25, y: greenDiameter * 0.28)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if blueOpacity > 0 {
                    radialGlow(color: .wickedBlue, opacity: blueOpacity, diameter: blueDiameter)
                        .offset(x: blueDiameter * 0.4, y: blueDiameter * 0.06)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func radialGlow(color: Color, opacity: Double, diameter: CGFloat) -> some View {
        RadialGradient(
            stops: [
                .init(color: color.opacity(opacity), location: 0),
                .init(color: color.opacity(opacity * 0.55), location: 0.48),
                .init(color: color.opacity(0), location: 1)
            ],
            center: .center,
            startRadius: 0,
            endRadius: diameter * 0.72
        )
        .frame(width: diameter, height: diameter)
    }
}

extension View {
    /// Centers content on wide windows while leaving narrow-device sizing unchanged.
    func wickedReadableWidth(_ maximumWidth: CGFloat = 900) -> some View {
        frame(maxWidth: maximumWidth)
            .frame(maxWidth: .infinity)
    }
}
