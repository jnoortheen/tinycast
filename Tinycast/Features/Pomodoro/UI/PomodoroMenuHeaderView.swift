import SwiftUI

struct PomodoroMenuHeaderView: View {
    let session: PomodoroSession
    let configuration: PomodoroConfiguration

    private var state: PomodoroTimerState { session.state }

    private var accentColor: Color {
        state.phase.isBreak ? .green : .red
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.phase.title)
                    .font(.headline)
                if state.isPaused {
                    Text("Paused")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(session.formattedRemaining)
                    .font(.title3.monospacedDigit().weight(.semibold))
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.12))
                    Capsule()
                        .fill(accentColor)
                        .frame(width: proxy.size.width * session.progress)
                }
            }
            .frame(height: Theme.Size.planUsageMeter)

            HStack(spacing: Theme.Spacing.xs) {
                let target = configuration.sessionsBeforeLongBreak
                let completed = state.completedDots(configuration: configuration)
                ForEach(0..<target, id: \.self) { index in
                    Circle()
                        .fill(index < completed ? accentColor : Color.primary.opacity(0.18))
                        .frame(width: Theme.Size.colorDot, height: Theme.Size.colorDot)
                }
                Spacer()
                Text(PomodoroFormat.sessionSummary(state: state, configuration: configuration))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.md)
        .frame(width: 240)
    }
}
