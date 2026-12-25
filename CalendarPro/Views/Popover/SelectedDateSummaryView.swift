import SwiftUI

struct SelectedDateSummaryView: View {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    let summary: SelectedDateSummary

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                dateLine
                if !summary.chips.isEmpty {
                    HStack(spacing: 4) {
                        chipViews
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 5) {
                adaptiveDateGroup
                if !summary.chips.isEmpty {
                    SummaryChipFlowLayout(horizontalSpacing: 4, verticalSpacing: 5) {
                        chipViews
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityIdentifier("calendar-popover-selected-date-summary")
    }

    private var dateLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(summary.solarDateText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: true, vertical: false)

            Text(summary.weekdayText)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)

            if let lunarDateText = summary.lunarDateText {
                Text(L("Lunar"))
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, 4)

                Text(lunarDateText)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var adaptiveDateGroup: some View {
        ViewThatFits(in: .horizontal) {
            dateLine
                .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(summary.solarDateText)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(summary.weekdayText)
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                if let lunarDateText = summary.lunarDateText {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(L("Lunar"))
                            .foregroundStyle(.secondary)
                        Text(lunarDateText)
                            .foregroundStyle(.primary)
                    }
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chipViews: some View {
        ForEach(summary.chips) { chip in
            chipView(chip)
        }
    }

    private func chipView(_ chip: CalendarDayDisplayMetadata.Chip) -> some View {
        Text(chip.text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(chipForegroundColor(for: chip.style))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 3)
            .accessibilityHidden(true)
    }

    private var accessibilityText: String {
        var components = [summary.fullSolarDateText]
        if let lunarDateText = summary.lunarDateText {
            components.append("\(L("Lunar")) \(lunarDateText)")
        }
        components.append(contentsOf: summary.chips.map { chip in
            switch chip.style {
            case .dayOff:
                L("Day off")
            case .workday:
                "\(chip.text), \(L("Adjusted working day"))"
            case .primary, .supplemental:
                chip.text
            }
        })
        return components.joined(separator: ", ")
    }

    private func chipForegroundColor(for style: CalendarDayDisplayMetadata.Chip.Style) -> Color {
        switch style {
        case .primary, .dayOff: usesLiquidGlass ? CalendarGridPalette.holiday : .red
        case .supplemental: .secondary
        case .workday: usesLiquidGlass ? CalendarGridPalette.workday : PopoverSurfaceMetrics.workdayColor
        }
    }
}

struct SummaryChipFlowPlan: Equatable {
    let size: CGSize
    let origins: [CGPoint]
    let itemSizes: [CGSize]
}

enum SummaryChipFlowPlanner {
    static func plan(
        sizes: [CGSize],
        availableWidth: CGFloat,
        horizontalSpacing: CGFloat,
        verticalSpacing: CGFloat
    ) -> SummaryChipFlowPlan {
        guard !sizes.isEmpty else {
            return SummaryChipFlowPlan(size: .zero, origins: [], itemSizes: [])
        }

        let widthLimit = availableWidth.isFinite ? max(0, availableWidth) : .greatestFiniteMagnitude
        var origins: [CGPoint] = []
        var itemSizes: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var contentWidth: CGFloat = 0
        var isRowEmpty = true

        for size in sizes {
            let itemWidth = min(max(0, size.width), widthLimit)
            let itemHeight = max(0, size.height)
            if !isRowEmpty, x + horizontalSpacing + itemWidth > widthLimit {
                y += rowHeight + verticalSpacing
                x = 0
                rowHeight = 0
                isRowEmpty = true
            }

            if !isRowEmpty {
                x += horizontalSpacing
            }
            origins.append(CGPoint(x: x, y: y))
            itemSizes.append(CGSize(width: itemWidth, height: itemHeight))
            x += itemWidth
            contentWidth = max(contentWidth, x)
            rowHeight = max(rowHeight, itemHeight)
            isRowEmpty = false
        }

        return SummaryChipFlowPlan(
            size: CGSize(width: contentWidth, height: y + rowHeight),
            origins: origins,
            itemSizes: itemSizes
        )
    }
}

struct SummaryChipFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 4
    var verticalSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        makePlan(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let plan = makePlan(
            proposal: ProposedViewSize(width: bounds.width, height: proposal.height),
            subviews: subviews
        )
        let placedOrigins = Self.placementOrigins(for: plan, in: bounds)
        for (index, subview) in subviews.enumerated() {
            let origin = placedOrigins[index]
            let itemSize = plan.itemSizes[index]
            subview.place(
                at: origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: itemSize.width, height: itemSize.height)
            )
        }
    }

    static func placementOrigins(for plan: SummaryChipFlowPlan, in bounds: CGRect) -> [CGPoint] {
        plan.origins.map { CGPoint(x: bounds.minX + $0.x, y: bounds.minY + $0.y) }
    }

    private func makePlan(proposal: ProposedViewSize, subviews: Subviews) -> SummaryChipFlowPlan {
        let availableWidth = proposal.width ?? .greatestFiniteMagnitude
        let widths = subviews.map { subview -> CGSize in
            let idealSize = subview.sizeThatFits(.unspecified)
            guard availableWidth.isFinite, idealSize.width > availableWidth else {
                return idealSize
            }
            return subview.sizeThatFits(ProposedViewSize(width: availableWidth, height: nil))
        }

        return SummaryChipFlowPlanner.plan(
            sizes: widths,
            availableWidth: availableWidth,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing
        )
    }
}

#Preview("Selected date summary") {
    SelectedDateSummaryView(
        summary: SelectedDateSummary(
            date: Date(),
            solarDateText: "10月1日",
            weekdayText: "周四",
            fullSolarDateText: "2026年10月1日，星期四",
            lunarDateText: "丙午年八月廿一",
            chips: [
                .init(text: "国庆节", style: .primary),
                .init(text: "休", style: .dayOff)
            ]
        )
    )
    .padding(16)
    .frame(width: 308, alignment: .leading)
}
