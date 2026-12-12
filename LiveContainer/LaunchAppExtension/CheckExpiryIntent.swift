//
//  CheckExpiryIntent.swift
//  LaunchAppExtension
//
//  查询 LiveContainer 签名过期时间（中文定制版新增）
//

import AppIntents
import Foundation

struct CheckExpiryIntent: AppIntent {
    static var title: LocalizedStringResource { "查询 LiveContainer 过期时间" }
    static var description: IntentDescription { "读取 LiveContainer 签名文件，返回还有多久过期。续签后自动更新。" }

    /// 宿主 App 包路径：扩展位于 LiveContainer.app/PlugIns/LaunchAppExtension.appex
    private func hostAppURL() -> URL {
        Bundle.main.bundleURL
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // LiveContainer.app
    }

    /// embedded.mobileprovision 是 CMS 签名包裹的 plist，截取 XML 部分解析 ExpirationDate
    private func expirationDate() -> Date? {
        let profileURL = hostAppURL().appendingPathComponent("embedded.mobileprovision")
        guard let data = try? Data(contentsOf: profileURL),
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
        return dict["ExpirationDate"] as? Date
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let expiry = expirationDate() else {
            let message = "读不到签名过期时间，可能是未签名安装或签名文件不存在。"
            return .result(value: message, dialog: IntentDialog(stringLiteral: message))
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let expiryText = formatter.string(from: expiry)

        let remaining = expiry.timeIntervalSinceNow
        let message: String
        if remaining <= 0 {
            message = "LiveContainer 已过期（\(expiryText)），请尽快续签。"
        } else {
            let totalHours = Int(remaining) / 3600
            let days = totalHours / 24
            let hours = totalHours % 24
            if days > 0 {
                message = "还有 \(days) 天 \(hours) 小时过期（\(expiryText)）"
            } else if hours > 0 {
                message = "还有 \(hours) 小时过期（\(expiryText)），记得续签。"
            } else {
                let minutes = max(1, Int(remaining) / 60)
                message = "还有 \(minutes) 分钟过期（\(expiryText)），立刻续签！"
            }
        }
        return .result(value: message, dialog: IntentDialog(stringLiteral: message))
    }
}

struct LiveContainerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckExpiryIntent(),
            phrases: [
                "查询 \(.applicationName) 过期时间",
                "\(.applicationName) 还有多久过期"
            ],
            shortTitle: "查询过期时间",
            systemImageName: "clock.badge.exclamationmark"
        )
        AppShortcut(
            intent: LaunchAppIntent(),
            phrases: [
                "用 \(.applicationName) 启动应用",
                "\(.applicationName) 启动应用"
            ],
            shortTitle: "启动应用",
            systemImageName: "play.circle"
        )
    }
}
