import SwiftUI
import WebKit

/// Official onboarding is embedded so school validation and terms remain authoritative.
struct SchoolOnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    var completed: (() async -> Void)? = nil
    var body: some View {
        NavigationStack {
            SchoolOnboardingWeb()
                .navigationTitle("注册与绑定学生").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("已完成") { Task { await completed?(); dismiss() } } }
                }
                .safeAreaInset(edge: .bottom) {
                    Text("由学校官方页面完成身份校验。完成后点击“已完成”，返回 App 登录或刷新学生列表。")
                        .font(.caption).foregroundStyle(XiaoXianTheme.muted).padding(12).background(XiaoXianTheme.background)
                }
        }
    }
}
@MainActor @Observable
private final class OnboardingLoadingState {
    var loading = true
    var error: String?
    var attempt = 0
}
private struct SchoolOnboardingWeb: View {
    @State private var state = OnboardingLoadingState()
    var body: some View {
        ZStack {
            OnboardingWebContainer(state: state).id(state.attempt)
            if state.loading || state.error != nil {
                VStack(spacing: 16) {
                    if state.error == nil {
                        ProgressView().controlSize(.large).tint(XiaoXianTheme.ink)
                        Text("正在连接学校服务").font(XiaoXianTheme.heading(.headline))
                        Text("首次打开可能需要一些时间，请稍候。")
                            .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                    } else {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(XiaoXianTheme.muted)
                        Text("学校页面暂未加载成功").font(XiaoXianTheme.heading(.headline))
                        Text(state.error ?? "请检查网络后重试。")
                            .font(.subheadline).foregroundStyle(XiaoXianTheme.muted).multilineTextAlignment(.center)
                        Button("重新加载") { state.error = nil; state.loading = true; state.attempt += 1 }
                            .buttonStyle(XiaoXianPrimaryStyle()).frame(maxWidth: 220)
                    }
                }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(XiaoXianTheme.background)
                    .accessibilityElement(children: .contain)
            }
        }
    }
}
private struct OnboardingWebContainer: UIViewRepresentable {
    let state: OnboardingLoadingState
    func makeCoordinator() -> Coordinator { Coordinator(state: state) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = UIColor(XiaoXianTheme.background)
        var request = URLRequest(url: URL(string: "https://mjz.xiaoxianai.cn/bindStudent")!)
        request.timeoutInterval = 45
        view.load(request)
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let state: OnboardingLoadingState
        init(state: OnboardingLoadingState) { self.state = state }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            state.loading = true; state.error = nil
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { state.loading = false }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            state.loading = false; state.error = "页面已中断，请重新加载。"
        }
        private func failed(_ error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            state.loading = false
            state.error = "连接失败，请检查网络后重试。"
        }
    }
}

struct StudentManagementView: View {
    @State var papers: PaperPreviewModel
    @State private var binding = false
    @State private var switching = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("已绑定学生").font(XiaoXianTheme.heading(.headline))
                CompactGroup {
                    ForEach(Array(papers.children.enumerated()), id: \.element.id) { index, child in
                        if index > 0 { CompactDivider() }
                        Button {
                            guard !switching else { return }
                            switching = true
                            Task { await papers.choose(child); switching = false }
                        } label: {
                            HStack(spacing: 12) {
                                Text(String(child.name.suffix(1))).font(.headline).frame(width: 38, height: 38).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 11))
                                Text(child.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                if child.id == papers.selectedChild?.id { Image(systemName: "checkmark.circle.fill") }
                            }.padding(14).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(switching)
                    }
                }
                if switching { ProgressView("正在切换学生…").font(.caption) }
                Button { binding = true } label: { Label("绑定新学生", systemImage: "person.badge.plus") }.buttonStyle(XiaoXianPrimaryStyle())
                Text("可绑定多个学生。成绩、考试整理、错题和笔记按学生分别保存，切换不会合并数据。").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                if papers.children.isEmpty { Text("若刚完成绑定，请点击右上角刷新。").font(.caption).foregroundStyle(XiaoXianTheme.muted) }
            }.padding(20)
        }.background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink)
            .navigationTitle("学生管理").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("刷新") { Task { await papers.start() } } }
            .sheet(isPresented: $binding) { SchoolOnboardingView { await papers.start() } }
    }
}
