//
//  LCRenewalView.swift
//  LiveContainerSwiftUI
//
//  zh8：SideStore 续签功能并进 LC 主界面（中文定制版新增）
//  已签名 App 列表 + 到期剩余、一键续签全部、证书/App ID 状态
//

import Foundation
import SwiftUI

struct LCRenewalView: View {
    @State private var profile: [String: Any]? = nil
    @State private var statusMessage: String? = nil
    @State private var showStatus = false

    private var expiry: Date? { profile?["ExpirationDate"] as? Date }
    private var creation: Date? { profile?["CreationDate"] as? Date }
    private var teamName: String { profile?["TeamName"] as? String ?? "未知" }
    private var appIDName: String { profile?["AppIDName"] as? String ?? "LiveContainer" }
    private var applicationIdentifier: String {
        (profile?["Entitlements"] as? [String: Any])?["application-identifier"] as? String ?? Bundle.main.bundleIdentifier ?? "未知"
    }
    private var teamIdentifier: String {
        (profile?["TeamIdentifier"] as? [String])?.first ?? LCSharedUtils.teamIdentifier() ?? "未知"
    }

    /// 已签名组件：LC 本体 + PlugIns 下的扩展（同一签名、同一到期时间）
    private var signedComponents: [(name: String, bundleId: String)] {
        var result: [(String, String)] = [("LiveContainer 本体", Bundle.main.bundleIdentifier ?? "com.kdt.livecontainer")]
        let plugIns = Bundle.main.bundleURL.appendingPathComponent("PlugIns")
        if let items = try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil) {
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where item.pathExtension == "appex" {
                let name = item.deletingPathExtension().lastPathComponent
                let bid = Bundle(url: item)?.bundleIdentifier ?? ""
                result.append((name, bid))
            }
        }
        return result
    }

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("签名状态")) {
                    if let expiry {
                        HStack {
                            Label("到期时间", systemImage: "calendar.badge.clock")
                            Spacer()
                            Text(formatDate(expiry)).foregroundColor(.secondary)
                        }
                        HStack {
                            Label("剩余", systemImage: "hourglass")
                            Spacer()
                            Text(remainingText(expiry))
                                .foregroundColor(remainingColor(expiry))
                                .fontWeight(.semibold)
                        }
                    } else {
                        Text("读不到签名文件，可能是未签名安装。").foregroundColor(.secondary)
                    }
                    if let creation {
                        HStack {
                            Label("签发时间", systemImage: "calendar")
                            Spacer()
                            Text(formatDate(creation)).foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text("一键续签")) {
                    Button {
                        LCUtils.openSideStoreWithLoopbackCheck(autoRefreshAll: true) { msg in
                            statusMessage = msg
                            showStatus = true
                        }
                    } label: {
                        Label("一键续签全部（Refresh All Apps）", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    }
                    Button {
                        LCUtils.openSideStoreWithLoopbackCheck(autoRefreshAll: false) { msg in
                            statusMessage = msg
                            showStatus = true
                        }
                    } label: {
                        Label("打开内置 SideStore", systemImage: "wrench.and.screwdriver")
                    }
                    Text("续签在 LC 内原地完成：只走小火箭回环通道（10.7.0.1），不跳转 SideStore、不唤起任何 VPN App。检测不到回环时只提示开小火箭。续签后签名重置 7 天。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("已签名 App（共 \(signedComponents.count) 个组件）")) {
                    ForEach(signedComponents, id: \.bundleId) { comp in
                        HStack {
                            Image(systemName: "app.badge.checkmark")
                                .foregroundColor(.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(comp.name)
                                if !comp.bundleId.isEmpty {
                                    Text(comp.bundleId).font(.caption).foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if let expiry {
                                Text(remainingText(expiry))
                                    .font(.caption)
                                    .foregroundColor(remainingColor(expiry))
                            }
                        }
                    }
                    Text("其他真侧载 App 的到期与续签在内置 SideStore 里管理，一键续签全部会一并刷新。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("证书 / App ID")) {
                    row("团队", teamName)
                    row("Team ID", teamIdentifier)
                    row("App ID 名称", appIDName)
                    row("Application ID", applicationIdentifier)
                }
            }
            .navigationTitle("续签")
            .onAppear { profile = loadProfile() }
            .alert("续签", isPresented: $showStatus) {
                Button("好", role: .cancel) {}
            } message: {
                Text(statusMessage ?? "")
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func formatDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    private func remainingText(_ expiry: Date) -> String {
        let remaining = expiry.timeIntervalSinceNow
        if remaining <= 0 { return "已过期" }
        let totalHours = Int(remaining) / 3600
        let days = totalHours / 24
        let hours = totalHours % 24
        if days > 0 { return "还有 \(days) 天 \(hours) 小时" }
        if hours > 0 { return "还有 \(hours) 小时" }
        return "不到 1 小时"
    }

    private func remainingColor(_ expiry: Date) -> Color {
        let remaining = expiry.timeIntervalSinceNow
        if remaining <= 0 { return .red }
        if remaining < 24 * 3600 { return .red }
        if remaining < 2 * 24 * 3600 { return .orange }
        return .green
    }

    /// embedded.mobileprovision 是 CMS 签名包裹的 plist，截取 XML 部分解析
    private func loadProfile() -> [String: Any]? {
        let url = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else {
            return nil
        }
        let plistText = String(text[start.lowerBound..<end.upperBound])
        guard let plistData = plistText.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let dict = plist as? [String: Any] else {
            return nil
        }
        return dict
    }
}
