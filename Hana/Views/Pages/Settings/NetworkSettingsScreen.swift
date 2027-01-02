import AVKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

struct NetworkSettingsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(\.hanaReloadServices) private var reloadServices
    @AppStorage(SettingsKey.siteBaseURL) private var storedSiteBaseURL = SiteBaseURL.defaultValue
    @AppStorage(SettingsKey.networkProxyMode) private var proxyMode = NetworkProxyMode.system.rawValue
    @AppStorage(SettingsKey.networkProxyHost) private var proxyHost = ""
    @AppStorage(SettingsKey.networkProxyPort) private var proxyPort = 7890
    @State private var selectedBaseURL = SiteBaseURL.defaultValue
    @State private var toastMessage: ToastMessage?
    @State private var alertMessage: AlertMessage?
    @State private var latencyResults: [SiteLatencyResult] = []
    @State private var isTestingLatency = false
    @State private var isApplyingNetworkSettings = false

    var body: some View {
        Form {
            Section("站点") {
                LabeledContent {
                    Text(services.httpClient.baseURL.absoluteString)
                } label: {
                    Label("地址", systemImage: "link")
                }
                LabeledContent {
                    Text("\(services.siteSession.lastSyncedCookieCount)")
                } label: {
                    Label("Cookie", systemImage: "doc.badge.gearshape")
                }
                if let date = services.siteSession.lastCookieSyncAt {
                    LabeledContent {
                        Text(date.hanaDateTimeText)
                    } label: {
                        Label("同步时间", systemImage: "clock.arrow.circlepath")
                    }
                }
                LabeledContent {
                    Text(services.siteSession.cloudflareStatusText)
                } label: {
                    Label("Cloudflare", systemImage: "shield.lefthalf.filled")
                }
                if let date = services.siteSession.lastCloudflareVerifiedAt {
                    LabeledContent {
                        Text(date.hanaDateTimeText)
                    } label: {
                        Label("验证时间", systemImage: "checkmark.shield")
                    }
                }
            }

            Section("站点地址") {
                Picker(selection: selectedBaseURLBinding) {
                    ForEach(SiteBaseURL.options, id: \.self) { url in
                        Text(url).tag(url)
                    }
                    if !SiteBaseURL.options.contains(selectedBaseURL) {
                        Text(selectedBaseURL).tag(selectedBaseURL)
                    }
                } label: {
                    Label("当前选择", systemImage: "globe")
                }
            }

            Section("代理") {
                Picker(selection: $proxyMode) {
                    ForEach(NetworkProxyMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                } label: {
                    Label("模式", systemImage: "arrow.triangle.branch")
                }

                if selectedProxyMode.requiresEndpoint {
                    LabeledContent {
                        TextField("主机", text: $proxyHost)
                            .hanaTextInputAutocapitalizationNever()
                            .hanaURLKeyboard()
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("主机", systemImage: "server.rack")
                    }
                    LabeledContent {
                        TextField("端口", value: $proxyPort, format: .number.grouping(.never))
                            .hanaNumberKeyboard()
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("端口", systemImage: "number")
                    }
                }

                Button {
                    Task { await applyNetworkSettings() }
                } label: {
                    if isApplyingNetworkSettings {
                        Label("应用中", systemImage: "hourglass")
                    } else {
                        Label("应用网络设置", systemImage: "checkmark.circle")
                    }
                }
                .disabled(isApplyingNetworkSettings)
            }

            Section("站点测速") {
                Button {
                    Task { await runLatencyTests() }
                } label: {
                    if isTestingLatency {
                        Label("测速中", systemImage: "hourglass")
                    } else {
                        Label("测试内置地址", systemImage: "speedometer")
                    }
                }
                .disabled(isTestingLatency)

                ForEach(latencyResults) { result in
                    LabeledContent {
                        Text(result.summary)
                            .foregroundStyle(result.isReachable ? Color.secondary : Color.red)
                    } label: {
                        Label {
                            Text(result.url.host() ?? result.url.absoluteString)
                        } icon: {
                            Image(systemName: result.isReachable ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(result.isReachable ? Color.green : Color.red)
                        }
                        .accessibilityValue(result.isReachable ? "可访问" : "不可访问")
                    }
                }
            }

            Section("当前网络") {
                LabeledContent {
                    Text(services.networkMonitor.statusTitle)
                } label: {
                    Label("状态", systemImage: "wave.3.right")
                }
                LabeledContent {
                    Text(services.networkMonitor.usesCellular ? "是" : "否")
                } label: {
                    Label("蜂窝网络", systemImage: "antenna.radiowaves.left.and.right")
                }
                LabeledContent {
                    Text(services.networkMonitor.isExpensive ? "是" : "否")
                } label: {
                    Label("按流量计费", systemImage: "gauge.with.dots.needle.67percent")
                }
            }

            // Signing in and out live on 我的; this stays as the reset for a broken
            // Cloudflare or cookie state, which also signs out.
            Section {
                Button(role: .destructive) {
                    Task { await services.logout() }
                } label: {
                    Label("清除站点 Cookie", systemImage: "trash")
                }
            } footer: {
                Text("Cloudflare 验证反复失败时使用。会同时退出登录。")
            }
        }
        .navigationTitle("网络与站点")
        .hanaToast($toastMessage)
        .hanaFeedbackAlert($alertMessage)
        .onAppear {
            selectedBaseURL = services.httpClient.baseURL.absoluteString
        }
    }

    private var selectedBaseURLBinding: Binding<String> {
        Binding(
            get: { selectedBaseURL },
            set: { newValue in
                selectedBaseURL = newValue
                applySiteBaseURL(newValue)
            }
        )
    }

    private var selectedProxyMode: NetworkProxyMode {
        NetworkProxyMode(rawValue: proxyMode) ?? .system
    }

    private func applyNetworkSettings() async {
        guard !services.downloadClient.hasActiveDownloads else {
            alertMessage = .error(String(localized: "有下载进行中，完成或取消后再应用网络设置"))
            return
        }
        guard selectedProxyMode.requiresEndpoint == false || proxyPort > 0 else {
            alertMessage = .error(String(localized: "代理端口无效"))
            return
        }

        isApplyingNetworkSettings = true
        defer { isApplyingNetworkSettings = false }
        await services.siteSession.invalidateCloudflareVerification()
        reloadServices(services.httpClient.baseURL)
        toastMessage = .success(String(localized: "网络设置已应用"))
    }

    private func runLatencyTests() async {
        isTestingLatency = true
        latencyResults = []
        defer { isTestingLatency = false }

        for url in siteCandidates() {
            let result = await measureSiteLatency(url)
            latencyResults.append(result)
        }
    }

    private func siteCandidates() -> [URL] {
        let rawValues = SiteBaseURL.options
        var seen = Set<String>()
        return rawValues.compactMap { value in
            guard let normalized = SiteBaseURL.normalized(value),
                  seen.insert(normalized).inserted,
                  let url = URL(string: normalized) else {
                return nil
            }
            return url
        }
    }

    private func measureSiteLatency(_ url: URL) async -> SiteLatencyResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        configuration.connectionProxyDictionary = NetworkProxySettings.current().connectionProxyDictionary
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue(HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let startedAt = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let milliseconds = Int(Date().timeIntervalSince(startedAt) * 1000)
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            return SiteLatencyResult(
                url: url,
                milliseconds: milliseconds,
                status: statusCode.map { "HTTP \($0)" } ?? String(localized: "响应有效"),
                isReachable: statusCode.map { (200..<500).contains($0) } ?? true
            )
        } catch {
            let milliseconds = Int(Date().timeIntervalSince(startedAt) * 1000)
            return SiteLatencyResult(
                url: url,
                milliseconds: milliseconds,
                status: error.localizedDescription,
                isReachable: false
            )
        }
    }

    private func applySiteBaseURL(_ value: String) {
        guard let normalized = SiteBaseURL.normalized(value),
              let url = URL(string: normalized) else {
            alertMessage = .error(String(localized: "地址无效"))
            return
        }
        if services.httpClient.baseURL.absoluteString == normalized {
            storedSiteBaseURL = normalized
            selectedBaseURL = normalized
            toastMessage = .info(String(localized: "当前正在使用该地址"))
            return
        }
        guard !services.downloadClient.hasActiveDownloads else {
            selectedBaseURL = services.httpClient.baseURL.absoluteString
            alertMessage = .error(String(localized: "有下载进行中，完成或取消后再切换站点"))
            return
        }
        storedSiteBaseURL = normalized
        selectedBaseURL = normalized
        reloadServices(url)
        toastMessage = .success(String(localized: "已切换到 \(url.host() ?? normalized)"))
    }
}

struct SiteLatencyResult: Identifiable, Hashable {
    var id: String { url.absoluteString }

    let url: URL
    let milliseconds: Int
    let status: String
    let isReachable: Bool

    var summary: String {
        "\(milliseconds) ms · \(status)"
    }
}
