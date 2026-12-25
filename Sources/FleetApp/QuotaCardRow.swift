import SwiftUI

/// Weights span columns of the same grid, including the gaps inside a multi-column card.
/// Error notes can grow the row without leaving the other card backgrounds shorter.
struct QuotaCardRow: Layout {
    var spacing: CGFloat = 10
    var weights: [CGFloat] = []

    private func widths(_ width: CGFloat, count: Int) -> [CGFloat] {
        let values = weights.count == count && weights.allSatisfy { $0 >= 1 && $0.rounded() == $0 } ? weights : Array(repeating: 1, count: count)
        let total = values.reduce(0, +)
        let column = max(0, (width - spacing * (total - 1)) / total)
        return values.map { max(0, column * $0 + spacing * ($0 - 1)) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max()! * CGFloat(subviews.count)
            + spacing * CGFloat(subviews.count - 1)
        let cells = widths(width, count: subviews.count)
        let height = subviews.enumerated().map { index, view in
            view.sizeThatFits(ProposedViewSize(width: cells[index], height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let cells = widths(bounds.width, count: subviews.count)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: x, y: bounds.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(width: cells[index], height: bounds.height))
            x += cells[index] + spacing
        }
    }
}
