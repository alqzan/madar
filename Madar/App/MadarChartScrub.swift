import SwiftUI
import MadarDesign

/// «رسوم تلمسها» (owner, 30 Nov): drag a finger across a time chart and the column or point under it becomes the
/// selection, with a selection tick per step and a readout that names the day in both calendars.
///
/// Gesture choice: a `simultaneousGesture` DragGesture with an 8 pt threshold. It takes the first movement, decides
/// once whether the finger is moving mostly sideways, and only then scrubs. A mostly vertical drag is ignored, so the
/// enclosing ScrollView keeps scrolling. A plain tap never reaches the threshold, so existing buttons still work.
enum MadarChartScrub {
    typealias LocationMap = (_ location: CGPoint, _ width: CGFloat, _ rightToLeft: Bool) -> Int?

    static func selectedIndex(at location: CGPoint, width: CGFloat, count: Int, rightToLeft: Bool,
                              gap: CGFloat = 0, inset: CGFloat = 0, map: LocationMap? = nil) -> Int? {
        guard count > 0, width.isFinite, width > 0, location.x.isFinite, location.y.isFinite else { return nil }
        if let map { return map(location, width, rightToLeft) }
        return index(x: location.x, width: width, count: count, rightToLeft: rightToLeft, gap: gap, inset: inset)
    }

    /// The index of the equal-width column under `x`. Columns are `gap` apart. With `rightToLeft` the first column sits
    /// on the right, as an RTL HStack lays them out. `inset` trims both ends of the plot (a chart drawn inside margins).
    /// Positions outside the plot clamp to the first or last column. An empty count or an empty width returns nil.
    static func index(x: CGFloat, width: CGFloat, count: Int, rightToLeft: Bool, gap: CGFloat = 0, inset: CGFloat = 0) -> Int? {
        guard count > 0, x.isFinite, width.isFinite, width > 0 else { return nil }
        let plot = max(0, width - inset * 2)
        guard plot > 0 else { return nil }
        let column = max(1, (plot - gap * CGFloat(count - 1)) / CGFloat(count))
        let pitch = column + gap
        let offset = min(max(x - inset, 0), plot)
        let fromStart = rightToLeft ? plot - offset : offset
        let raw = Int((fromStart / pitch).rounded(.down))
        return min(max(raw, 0), count - 1)
    }

    /// The centre x of column `index`, in the same coordinates as `index(x:...)` (physical, left edge at 0).
    static func centerX(index: Int, width: CGFloat, count: Int, rightToLeft: Bool, gap: CGFloat = 0, inset: CGFloat = 0) -> CGFloat {
        guard count > 0, width > 0 else { return 0 }
        let plot = max(0, width - inset * 2)
        let column = max(1, (plot - gap * CGFloat(count - 1)) / CGFloat(count))
        let fromStart = CGFloat(min(max(index, 0), count - 1)) * (column + gap) + column / 2
        return rightToLeft ? width - inset - fromStart : inset + fromStart
    }
}

/// Attaches the scrub gesture, the selection tick and the index binding to a chart.
/// `map` replaces the uniform column mapping for charts whose points are not columns (a line, a grid of cells):
/// it receives the touch location, the chart width and the layout direction, and returns the index or nil.
struct MadarChartScrubModifier: ViewModifier {
    let count: Int
    @Binding var selection: Int?
    var gap: CGFloat = 0
    var inset: CGFloat = 0
    /// False: lifting the finger clears the selection (a readout that only lives while touched).
    /// True: the selection stays, as a tap selection does on the money and reading charts.
    var keepsSelection: Bool = true
    var map: MadarChartScrub.LocationMap?

    @Environment(\.layoutDirection) var layoutDirection
    @State var width: CGFloat = 0
    /// nil until the first movement decides the direction; true when the drag runs sideways.
    @State var sideways: Bool?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .local)
                    .onChanged { value in
                        if sideways == nil {
                            sideways = abs(value.translation.width) > abs(value.translation.height)
                        }
                        guard sideways == true else { return }
                        let rtl = layoutDirection == .rightToLeft
                        let found = MadarChartScrub.selectedIndex(at: value.location, width: width, count: count, rightToLeft: rtl,
                                                                 gap: gap, inset: inset, map: map)
                        if found != selection, found != nil || !keepsSelection { selection = found }
                    }
                    .onEnded { _ in
                        sideways = nil
                        if !keepsSelection { selection = nil }
                    }
            )
            // One selection tick per step; the first engagement and every new column tick, clearing does not.
            .sensoryFeedback(.selection, trigger: selection) { old, new in new != nil && new != old }
    }
}

extension View {
    /// Scrubs a chart: `selection` follows the finger across `count` columns.
    func chartScrub(count: Int, selection: Binding<Int?>, gap: CGFloat = 0, inset: CGFloat = 0, keepsSelection: Bool = true,
                    map: MadarChartScrub.LocationMap? = nil) -> some View {
        modifier(MadarChartScrubModifier(count: count, selection: selection, gap: gap, inset: inset, keepsSelection: keepsSelection, map: map))
    }
}

/// A small floating readout above a scrubbed point. It centres on `anchorX` and stays inside the chart's width.
/// Place it in an `.overlay` of the chart; it never takes touches. Its content lays out right to left, and the
/// positioning uses physical coordinates.
struct MadarScrubBubble<Content: View>: View {
    let anchorX: CGFloat
    let containerWidth: CGFloat
    var top: CGFloat = 0
    let identifier: String
    let content: Content
    @Environment(\.roomTheme) private var theme
    @State private var bubbleWidth: CGFloat = 0

    init(anchorX: CGFloat, containerWidth: CGFloat, top: CGFloat = 0, identifier: String, @ViewBuilder content: () -> Content) {
        self.anchorX = anchorX; self.containerWidth = containerWidth; self.top = top; self.identifier = identifier
        self.content = content()
    }

    var body: some View {
        let half = bubbleWidth / 2
        let lower = half + 4, upper = max(lower, containerWidth - half - 4)
        let centre = min(max(anchorX, lower), upper)
        ZStack(alignment: .topLeading) {
            content
                .environment(\.layoutDirection, .rightToLeft)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.surface, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bubbleWidth = $0 }
                .offset(x: centre - half, y: top)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }
}
