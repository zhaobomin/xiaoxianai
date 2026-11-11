import SwiftUI

/// 本地列表分页：首屏显示 pageSize 条，滚动接近底部时自动追加 pageSize 条。
/// 数据本身仍在内存中，分页只控制渲染条数，避免长列表一次性铺满页面。
struct ListPaging: Equatable {
    static let defaultPageSize = 20
    let pageSize: Int
    private(set) var limit: Int

    init(pageSize: Int = ListPaging.defaultPageSize) {
        self.pageSize = pageSize
        self.limit = pageSize
    }

    func visibleCount(total: Int) -> Int { min(limit, total) }
    func page<T>(_ items: [T]) -> [T] { Array(items.prefix(limit)) }
    func remaining(total: Int) -> Int { max(0, total - limit) }
    mutating func loadMore() { limit += pageSize }
    mutating func reset() { limit = pageSize }
}

/// 列表底部的自动加载提示。滚动接近底部时由 scrollGeometry 自动追加，不需要点击。
struct AutoLoadMoreRow: View {
    let remaining: Int
    var unit = "条"

    var body: some View {
        if remaining > 0 {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在加载更多…").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityLabel("正在加载更多")
        }
    }
}

private struct AutoPagingModifier: ViewModifier {
    let enabled: Bool
    let threshold: CGFloat
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Bool.self) { geometry in
            guard enabled else { return false }
            let distanceToBottom = geometry.contentSize.height - (geometry.contentOffset.y + geometry.containerSize.height)
            return distanceToBottom <= threshold
        } action: { _, isNearBottom in
            guard isNearBottom, enabled else { return }
            action()
        }
    }
}

extension View {
    /// 滚动接近底部时自动追加下一页。
    func autoPaging(enabled: Bool, threshold: CGFloat = 320, action: @escaping () -> Void) -> some View {
        modifier(AutoPagingModifier(enabled: enabled, threshold: threshold, action: action))
    }
}
