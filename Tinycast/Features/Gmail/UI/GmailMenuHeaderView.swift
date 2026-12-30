import SwiftUI

struct GmailMenuHeaderView: View {
    let totalUnread: Int
    let accountCount: Int
    let isRefreshing: Bool
    let lastSyncedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Gmail")
                    .font(.headline)
                Spacer()
                if isRefreshing {
                    Text("Syncing…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if accountCount == 0 {
                    Text("No accounts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if totalUnread == 0 {
                    Text("All caught up")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(totalUnread) unread")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                }
            }
            if let lastSyncedAt {
                Text("Updated \(lastSyncedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.md)
        .frame(width: 260)
    }
}
