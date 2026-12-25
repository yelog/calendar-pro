import SwiftUI

struct PomodoroStatisticsWindowView: View {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    @ObservedObject var statsStore: PomodoroStatsStore
    let onClose: () -> Void

    var body: some View {
        PomodoroStatisticsPanelView(
            todaySummary: statsStore.summary(forRecentDays: 1),
            sevenDaySummary: statsStore.summary(forRecentDays: 7),
            onClose: onClose
        )
        .frame(
            width: PomodoroStatisticsWindowController.panelSize.width,
            height: PomodoroStatisticsWindowController.panelSize.height
        )
        .clipShape(RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous))
        .overlay {
            if !usesLiquidGlass {
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.24), lineWidth: 1)
            }
        }
    }
}
