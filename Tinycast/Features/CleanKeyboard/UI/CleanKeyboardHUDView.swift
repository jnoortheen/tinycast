import SwiftUI

struct CleanKeyboardHUDView: View {
    private static let glowOpacity = 0.14
    private static let glowRadius: CGFloat = 150
    private static let rimOpacity = 0.25

    let session: CleanKeyboardSession
    let onExtend: () -> Void
    let onUnlock: () -> Void
    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            Image(systemName: "keyboard.fill")
                .font(metrics.typography.menuIcon)
                .foregroundStyle(Theme.Colors.progress)
                .frame(width: metrics.size.menuIcon, height: metrics.size.menuIcon)

            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                HStack(spacing: metrics.spacing.sm) {
                    Text("Keyboard Locked")
                        .font(metrics.typography.bar)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)

                    Text(session.formattedRemaining)
                        .font(metrics.typography.bar.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.Colors.progress)
                        .lineLimit(1)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.Colors.controlSurface)
                        Capsule()
                            .fill(Theme.Colors.progress)
                            .frame(width: proxy.size.width * session.remainingFraction)
                    }
                }
                .frame(height: metrics.scaled(3))
                .animation(.easeOut(duration: Theme.Duration.exit), value: session.remainingFraction)
            }
            .frame(minWidth: metrics.scaled(140))

            HStack(spacing: metrics.spacing.xs) {
                HUDActionPill(title: String(localized: "+15s"), emphasized: false, action: onExtend)
                HUDActionPill(title: String(localized: "Unlock"), emphasized: true, action: onUnlock)
            }
        }
        .padding(.horizontal, metrics.spacing.xl)
        .padding(.vertical, metrics.spacing.lg)
        .frame(maxWidth: metrics.size.hudMaxWidth, alignment: .leading)
        .fixedSize()
        .background { glow }
        .background(Theme.Colors.panelScrim)
        .background(GlassEffectView())
        .clipShape(Capsule())
        .overlay { rim }
        .accessibilityElement(children: .contain)
    }

    private var glow: some View {
        GeometryReader { proxy in
            Capsule().fill(
                RadialGradient(
                    colors: [
                        Theme.Colors.progress.opacity(Self.glowOpacity),
                        Theme.Colors.progress.opacity(0.03),
                        .clear
                    ],
                    center: UnitPoint(
                        x: (metrics.spacing.xl + metrics.size.menuIcon / 2) / proxy.size.width,
                        y: 0.5),
                    startRadius: 0,
                    endRadius: Self.glowRadius))
        }
    }

    private var rim: some View {
        Capsule().strokeBorder(
            LinearGradient(
                colors: [
                    Theme.Colors.progress.opacity(Self.rimOpacity),
                    Theme.Colors.progress.opacity(0.06),
                    .clear
                ],
                startPoint: .leading,
                endPoint: .trailing),
            lineWidth: Theme.Size.hairline)
    }
}

private struct HUDActionPill: View {
    let title: String
    let emphasized: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(metrics.typography.rowTrailing.weight(.medium))
                .foregroundStyle(emphasized ? Color.primary : Theme.Colors.textSecondary)
                .padding(.horizontal, metrics.spacing.md)
                .padding(.vertical, metrics.spacing.xs)
                .background(
                    Capsule().fill(backgroundColor)
                )
                .overlay {
                    Capsule().strokeBorder(Theme.Colors.border, lineWidth: Theme.Size.hairline)
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered in
            withAnimation(.easeOut(duration: Theme.Duration.hover)) {
                hovered = isHovered
            }
        }
    }

    private var backgroundColor: Color {
        if emphasized {
            return hovered
                ? Theme.Colors.progress.opacity(0.32)
                : Theme.Colors.progress.opacity(0.20)
        }
        return hovered ? Theme.Colors.controlHover : Theme.Colors.controlSurface
    }
}
