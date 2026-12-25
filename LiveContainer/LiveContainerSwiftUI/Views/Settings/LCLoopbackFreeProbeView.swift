//
//  LCLoopbackFreeProbeView.swift
//  LiveContainerSwiftUI
//
//  免回环直连真机探针页（View + ViewModel；拨号逻辑在
//  Utilities/LCLoopbackFreeProbe.swift，原理出处 zhosix/ldprobe，AGPL-3.0）。
//  纯诊断：不读配对文件，不碰签名/续签/minimuxer 现有链路。
//

import SwiftUI
import UIKit

@MainActor
final class LCLoopbackFreeProbeViewModel: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var reportText: String?
    @Published private(set) var copied = false

    func run() {
        guard !isRunning else { return }
        isRunning = true
        copied = false
        let iosVersion = UIDevice.current.systemVersion
        Task.detached(priority: .userInitiated) {
            let report = LCLoopbackFreeProbeService.run()
            let text = report.fullText(iosVersion: iosVersion)
            await MainActor.run { [weak self] in
                self?.reportText = text
                self?.isRunning = false
            }
        }
    }

    func copyReport() {
        guard let reportText else { return }
        UIPasteboard.general.string = reportText
        copied = true
    }
}

struct LCLoopbackFreeProbeView: View {
    @StateObject private var viewModel = LCLoopbackFreeProbeViewModel()

    var body: some View {
        Form {
            Section {
                Text("不用开回环 VPN，直接拨本机 lockdownd（62078）和 "
                    + "RemotePairing（49152），验证免回环直连签名能不能整合进 LC。"
                    + "纯蜂窝时需开个人热点，或连 Wi-Fi；小火箭先关掉再测。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Button {
                    viewModel.run()
                } label: {
                    HStack {
                        if viewModel.isRunning {
                            ProgressView()
                        }
                        Text(viewModel.isRunning ? "拨号中…" : "开始探针")
                    }
                }
                .disabled(viewModel.isRunning)
                if viewModel.reportText != nil {
                    Button {
                        viewModel.copyReport()
                    } label: {
                        Label(viewModel.copied ? "已复制" : "复制结果",
                              systemImage: viewModel.copied ? "checkmark" : "doc.on.doc")
                    }
                }
            } header: {
                Text("免回环直连探针")
            } footer: {
                Text("结果截图或复制发回即可。探针不读配对文件，不影响现有续签。")
            }

            Section {
                Text(UserDefaults.standard.string(forKey: "DirectLocalStatusZh41")
                    ?? "直连状态：暂无记录（在 SideStore 连接配置页看「免回环直连诊断」）")
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
            } header: {
                Text("直连状态（minimuxer）")
            } footer: {
                Text("显示直连是否激活、接口、上游端口与最近失败原因，截图发回即可定位。")
            }

            if let reportText = viewModel.reportText {
                Section {
                    Text(reportText)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                } header: {
                    Text("结果")
                }
            }
        }
        .navigationTitle("免回环探针")
        .navigationBarTitleDisplayMode(.inline)
    }
}
