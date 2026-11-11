import SwiftUI
import CryptoKit

@MainActor @Observable
final class LoginModel {
    private let client: any SchoolAuthenticating
    private let credentials: any CredentialStoring
    private(set) var challenge: CaptchaChallenge?
    private(set) var session: SchoolSession?
    private(set) var message: String?
    private(set) var isBusy = false

    init(client: any SchoolAuthenticating, credentials: any CredentialStoring) {
        self.client = client
        self.credentials = credentials
        session = try? credentials.load()
    }

    func loadCaptcha(preservingMessage: Bool = false) async {
        guard !isBusy else { return }
        isBusy = true; defer { isBusy = false }
        do { challenge = try await client.captcha(); if !preservingMessage { message = nil } }
        catch { message = error.localizedDescription }
    }

    func login(username: String, password: String, code: String) async {
        guard !isBusy else { return }
        guard let challenge else { message = "请先获取验证码。"; return }
        isBusy = true; defer { isBusy = false }
        do {
            var value = try await client.login(username: username, password: password, captcha: code, challenge: challenge)
            value.accountScope = SHA256.hash(data: Data(username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8))
                .map { String(format: "%02x", $0) }.joined()
            try credentials.save(value)
            session = value
            message = nil
        } catch {
            message = error.localizedDescription
            if case SchoolAuthError.invalidCaptcha = error {
                do { self.challenge = try await client.captcha() }
                catch { self.challenge = nil; message = "验证码不正确，且暂时无法换图，请点击换一张验证码重试。" }
            }
        }
    }

    func restoreLegacyData() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true; defer { isBusy = false }
        do {
            guard let session = try credentials.load(), let scope = session.accountScope else { return false }
            #if DEBUG
            if IsolatedPreviewEnvironment.isRecovery {
                let restored = try IsolatedPreviewEnvironment.restore()
                message = restored ? "已恢复本机数据" : "没有可恢复的匹配旧数据"
                return restored
            }
            #endif
            let children = try await SchoolPaperClient().children(accessToken: session.accessToken)
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let restored = try AccountDataLocations(base: base).claimLegacy(scope: scope,
                verifiedChildIDs: Set(children.map(\.id)), confirmedByOwner: true)
            message = restored ? "已恢复本机数据" : "没有可恢复的匹配旧数据"
            return restored
        } catch { message = "恢复失败，原数据已保留。请检查网络和可用空间后重试"; return false }
    }

    func logout() {
        AuthenticationRecovery.shared.resolved()
        do { try credentials.clear(); session = nil; message = nil }
        catch { message = "无法清除本机登录凭据：\(error.localizedDescription)" }
    }
}

struct LoginView: View {
    @State var model: LoginModel
    var reauthenticating = false
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var code = ""
    @State private var showingPassword = false
    @State private var registering = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 0) { Text("小闲").font(XiaoXianTheme.heading(.largeTitle)); Text(".").font(.largeTitle.bold()).foregroundStyle(XiaoXianTheme.muted) }
                        Text("把成绩整理清楚，陪孩子从容成长。")
                            .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                    }.padding(.top, 20)
                    VStack(alignment: .leading, spacing: 16) {
                        Text(reauthenticating ? "重新连接学校" : "登录学校账号").font(XiaoXianTheme.heading(.title2))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("家长账号").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                            TextField("输入学校家长账号", text: $username).textContentType(.username)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 44).padding(.horizontal, 12).background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 10))
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("密码").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                            HStack {
                                Group {
                                    if showingPassword { TextField("输入密码", text: $password) }
                                    else { SecureField("输入密码", text: $password) }
                                }.textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                                Button { showingPassword.toggle() } label: { Image(systemName: showingPassword ? "eye.slash" : "eye") }
                                    .accessibilityLabel(showingPassword ? "隐藏密码" : "显示密码").frame(minWidth: 44, minHeight: 44)
                            }.padding(.horizontal, 12).background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 10))
                        }
                        Divider()
                        HStack {
                            if model.isBusy && model.challenge == nil { ProgressView("获取验证码…").font(.caption) }
                            if let challenge = model.challenge, let image = UIImage(data: challenge.image) {
                                Image(uiImage: image).resizable().interpolation(.none).scaledToFit().frame(width: 120, height: 54)
                                    .accessibilityLabel("学校图形验证码")
                            }
                            Spacer()
                            Button("换一张") { code = ""; Task { await model.loadCaptcha() } }.disabled(model.isBusy).frame(minHeight: 44)
                        }
                        TextField("输入图中验证码", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 44).padding(.horizontal, 12).background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 10))
                        if let message = model.message {
                            Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            Task { await model.login(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password, code: code) }
                        } label: {
                            HStack { if model.isBusy { ProgressView().tint(.white) }; Text(model.isBusy ? "正在连接…" : "登录学校账号").font(.headline) }
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }.buttonStyle(XiaoXianPrimaryStyle())
                            .disabled(model.isBusy || username.isEmpty || password.isEmpty || code.isEmpty)
                    }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(XiaoXianTheme.border, lineWidth: 1))
                    HStack {
                        Text("还没有学校账号？").foregroundStyle(XiaoXianTheme.muted)
                        Button("注册并绑定学生") { registering = true }.fontWeight(.semibold)
                    }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                    Label("直接连接学校服务，密码不保存在本机。", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(XiaoXianTheme.muted)
                    Text("成绩、原卷和考试整理保存在这台设备。卸载后暂不支持恢复。")
                        .font(.footnote).foregroundStyle(XiaoXianTheme.muted)
                }.padding(20)
            }.background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink)
                .sheet(isPresented: $registering) { SchoolOnboardingView() }
                .task { if model.session == nil || reauthenticating { await model.loadCaptcha() } }
                .onChange(of: model.challenge?.token) { _, _ in code = "" }
                .onChange(of: model.session) { old, new in if reauthenticating, new != nil, old != new { dismiss() } }
                .toolbar { if reauthenticating { Button("取消") { dismiss() } } }
        }
    }
}
