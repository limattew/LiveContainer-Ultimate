//
//  LCSettingsView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI
import UserNotifications

enum JITEnablerType : Int, CaseIterable, Identifiable {
    var id: Int { rawValue }
    case SideJITServer = 0
    case StikJIT = 1
    case JITStreamerEBLegacy = 2
    case StikJITLC = 3
    case SideStore = 4
    case StosDebug = 5
    case StosDebugLC = 6
    case StikJITHeadless = 7
    case StikDebugBuiltIn = 8

    static var availableCases: [JITEnablerType] {
        var cases: [JITEnablerType] = []
#if LC_ENABLE_BUILTIN_STIKJIT
        if #available(iOS 17.4, *) {
            cases.append(.StikDebugBuiltIn)
            cases.append(.StikJITHeadless)
        }
#endif
        cases.append(contentsOf: [
            .StikJIT,
            .StikJITLC,
            .StosDebug,
            .StosDebugLC,
            .SideStore,
            .JITStreamerEBLegacy,
            .SideJITServer
        ])
        return cases
    }

    var displayName: String {
        switch self {
        case .StikDebugBuiltIn: "StikDebug (内置 3.2.2 · 自动脚本/协议拦截)"
        case .StikJITHeadless: "StikJIT (内置 · 纯净快速)"
        case .StikJIT: "StikDebug (外置备用)"
        case .StikJITLC: "StikDebug (Another LiveContainer/Multitask)"
        case .StosDebug: "StosDebug"
        case .StosDebugLC: "StosDebug (Another LiveContainer/Multitask)"
        case .SideStore: "SideStore"
        case .JITStreamerEBLegacy: "JitStreamer-EB (Relaunch)"
        case .SideJITServer: "SideJITServer/JITStreamer 2.0"
        }
    }
}

struct LCSettingsView: View {
    @State var errorShow = false
    @State var errorInfo = ""
    @State var successShow = false
    @State var successInfo = ""

    @State private var certificateDataFound = false
    
    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()
    
    @AppStorage(LCKeys.frameShortcutIcons) var frameShortIcon = false
    @AppStorage(LCKeys.switchAppWithoutAsking) var silentSwitchApp = false
    @AppStorage(LCKeys.openWebPageWithoutAsking) var silentOpenWebPage = false
    @AppStorage(LCKeys.dontSignApp, store: LCUtils.appGroupUserDefault) var dontSignApp = false
    @AppStorage(LCKeys.strictHiding, store: LCUtils.appGroupUserDefault) var strictHiding = false
    @AppStorage(LCKeys.dynamicColors, store: LCUtils.appGroupUserDefault) var dynamicColors = true
    @AppStorage(LCKeys.darkModeIcon, store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    
    @AppStorage(LCKeys.sideJITServerAddress, store: LCUtils.appGroupUserDefault) var sideJITServerAddress : String = ""
    @AppStorage(LCKeys.deviceUDID, store: LCUtils.appGroupUserDefault) var deviceUDID: String = ""
    @AppStorage(LCKeys.jITEnablerType, store: LCUtils.appGroupUserDefault) var JITEnabler: JITEnablerType = LCEditionInfo.defaultJITEnabler
    
    @State var store : Store = .Unknown
    
    @AppStorage(LCKeys.loadTweaksToSelf) var injectToLCItelf = false
    @AppStorage(LCBeautify.themeKey) var beautifyTheme = 0
    @AppStorage(LCBeautify.iconRadiusKey) var beautifyIconRadius = 14.0
    @AppStorage(LCBeautify.cardRadiusKey) var beautifyCardRadius = 16.0
    @AppStorage(LCBeautify.gradientKey) var beautifyGradient = true
    @AppStorage(LCBuiltInModulesManager.animeThemeEnabledKey) var builtInAnimeThemeEnabled = true
    @AppStorage(LCBuiltInModulesManager.modHubEnabledKey) var builtInModHubEnabled = true
    @AppStorage(LCKeys.ignoreJITOnLaunch) var ignoreJITOnLaunch = false
    @AppStorage(LCKeys.selected32BitEmulator, store: LCUtils.appGroupUserDefault) var selected32BitEmulator : String = ""
    @AppStorage(LCKeys.keepSelectedWhenQuit) var keepSelectedWhenQuit = false
    @AppStorage(LCKeys.waitForDebugger) var waitForDebugger = false
    @AppStorage(LCKeys.sharePrivateDataWithLiveProcess) var sharePrivateDataWithLiveProcess = false
    @AppStorage(LCKeys.bKNoWatchdogs) var disableLiveProcessWatchdog = false
    
    @EnvironmentObject private var sharedModel : SharedModel
    @EnvironmentObject private var navigation: NavigationModel
    @ObservedObject private var sortManager = LCAppSortManager.shared
    @AppStorage(LCKeys.appLayoutStyle) private var lcAppLayoutStyle = 0
    @State private var customSortPresent = false
    
    @State private var isViewAppeared = false
    @State private var pairingStatus: LCPairingFileStatus? = nil
    
    let storeName = LCUtils.getStoreName()
    
    init() {
        _certificateDataFound = State(initialValue: LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section {
                    NavigationLink {
                        LCLazyNavigationDestination {
                            LCPerformanceJITCenterView()
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("性能与 JIT 中心", systemImage: "gauge.with.dots.needle.67percent")
                                .font(.headline)
                            Text("\(LCEditionInfo.editionName) · 内存权限核对 / 配对与 DDI / 脚本管理")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        LCLazyNavigationDestination {
                            LCLoopbackProxyGuideView()
                        }
                    } label: {
                        Label("本地回环检测与代理共存 / 流量指南", systemImage: "network.badge.shield.half.filled")
                    }

                    NavigationLink {
                        LCLazyNavigationDestination {
                            LCLoopbackFreeProbeView()
                        }
                    } label: {
                        Label("免回环直连探针（62078 / 49152）", systemImage: "antenna.radiowaves.left.and.right")
                    }
                } header: {
                    Text("Ultimate 性能增强")
                }

                Section {
                    // zh19: JIT 设置常驻设置页(App 页工具栏已删)
                    NavigationLink {
                        LCLazyNavigationDestination { LCPerformanceJITCenterView() }
                    } label: {
                        Label("JIT 设置", systemImage: "bolt.fill")
                    }

                    // zh20: 苹果桌面开关已移入插件设置(LCAnimeTheme 全部设置顶部),此处不再单独放
                    // zh11: 应用排列方式常驻入口(应用页漏斗易被工具栏挤掉)
                    Picker(selection: $sortManager.appSortType) {
                        ForEach(AppSortType.allCases, id: \.self) { sortType in
                            Label(sortType.displayName, systemImage: sortType.systemImage)
                                .tag(sortType)
                        }
                    } label: {
                        Label("应用排列方式", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .onChange(of: sortManager.appSortType) { newValue in
                        if newValue == .custom { customSortPresent = true }
                    }
                    if sortManager.appSortType == .custom {
                        Button {
                            customSortPresent = true
                        } label: {
                            Label("管理自定义排序", systemImage: "slider.horizontal.3")
                        }
                    }
                    // zh10: 内置美化，不依赖插件，改完即时生效
                    VStack(alignment: .leading, spacing: 10) {
                        Label("主题色", systemImage: "paintpalette.fill")
                        HStack(spacing: 14) {
                            ForEach(Array(LCBeautify.themes.enumerated()), id: \.offset) { idx, theme in
                                Button {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { // zh27
                                        beautifyTheme = idx
                                    }
                                    LCBeautify.notifyChanged()
                                } label: {
                                    VStack(spacing: 4) {
                                        ZStack {
                                            Circle()
                                                .fill(LinearGradient(colors: [Color(uiColor: theme.start), Color(uiColor: theme.end)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                                .frame(width: 38, height: 38)
                                            if beautifyTheme == idx {
                                                Image(systemName: "checkmark")
                                                    .transition(.scale.combined(with: .opacity)) // zh27
                                                    .font(.system(size: 15, weight: .bold))
                                                    .foregroundColor(.white)
                                            }
                                        }
                                        Text(theme.name).font(.caption2).foregroundColor(.primary)
                                    }
                                }
                                .buttonStyle(LCPressableButtonStyle(pressedScale: 0.88)) // zh27: 色板按压反馈
                            }
                        }
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("图标圆角", systemImage: "app.fill")
                            Spacer()
                            Text("\(Int(beautifyIconRadius))").foregroundColor(.secondary)
                        }
                        Slider(value: $beautifyIconRadius, in: 0...30, step: 1)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("卡片圆角", systemImage: "rectangle.roundedtop.fill")
                            Spacer()
                            Text("\(Int(beautifyCardRadius))").foregroundColor(.secondary)
                        }
                        Slider(value: $beautifyCardRadius, in: 0...28, step: 1)
                    }
                    Toggle(isOn: $beautifyGradient) {
                        Label("背景渐变", systemImage: "sun.horizon.fill")
                    }
                    // 实时预览
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: beautifyIconRadius, style: .continuous)
                            .fill(LinearGradient(colors: [Color(uiColor: LCBeautify.themes[min(max(beautifyTheme,0),LCBeautify.themes.count-1)].start), Color(uiColor: LCBeautify.themes[min(max(beautifyTheme,0),LCBeautify.themes.count-1)].end)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("美化预览").font(.headline)
                            Text("改完立刻生效，去应用页看效果").font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: beautifyCardRadius, style: .continuous)
                            .fill(beautifyGradient
                                  ? AnyShapeStyle(LinearGradient(colors: [Color(uiColor: LCBeautify.themes[min(max(beautifyTheme,0),LCBeautify.themes.count-1)].start).opacity(0.25), Color(uiColor: LCBeautify.themes[min(max(beautifyTheme,0),LCBeautify.themes.count-1)].end).opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                  : AnyShapeStyle(Color.secondary.opacity(0.12)))
                    )
                    if LCBuiltInModulesManager.isAnimeThemeBundled {
                        Toggle(isOn: $builtInAnimeThemeEnabled) {
                            Label("桌面美化主题 LCAnimeTheme（关掉即切回原版）", systemImage: "paintbrush.fill")
                        }
                        .onChange(of: builtInAnimeThemeEnabled) { newVal in
                            LCBuiltInModulesManager.isAnimeThemeEnabled = newVal
                        }
                    }
                        // zh15: LCAnimeTheme 全部设置进 LC 设置页
                        NavigationLink {
                            LCLazyNavigationDestination { LCATAllSettingsView() }
                        } label: {
                            Label("插件设置（App 页布局 / LCAnimeTheme 全部设置）", systemImage: "slider.horizontal.3")
                        }
                    if LCBuiltInModulesManager.isModHubBundled {
                        Toggle(isOn: $builtInModHubEnabled) {
                            Label("启用 Mod 工坊悬浮球（LCModHub）", systemImage: "puzzlepiece.extension.fill")
                        }
                        .onChange(of: builtInModHubEnabled) { newVal in
                            LCBuiltInModulesManager.isModHubEnabled = newVal
                        }
                    }
                } header: {
                    Text("美化") // zh10: 内置美化，始终显示，不依赖插件
                } footer: {
                    Text("主题色、图标/卡片圆角、背景渐变改完即时生效并自动保存，不需要装任何插件。")
                }
                .onChange(of: beautifyIconRadius) { _ in LCBeautify.notifyChanged() }
                .onChange(of: beautifyCardRadius) { _ in LCBeautify.notifyChanged() }
                .onChange(of: beautifyGradient) { _ in LCBeautify.notifyChanged() }

                if sharedModel.multiLCStatus != 2 {
                    Section{
                        if !certificateDataFound {
                            Button {
                                Task{ await importCertificate() }
                            } label: {
                                Text("lc.settings.importCertificate".loc)
                            }
                        } else {
                            Button {
                                Task{ await removeCertificate() }
                            } label: {
                                Text("lc.settings.removeCertificate".loc)
                            }
                        }
                        if store == .AltStore || store == .SideStore {
                            Button {
                                Task{ await importCertificateFromSideStore() }
                            } label: {
                                if certificateDataFound {
                                    Text("lc.settings.refreshCertificateFromStore %@".localizeWithFormat(storeName))
                                } else {
                                    Text("lc.settings.importCertificateFromStore %@".localizeWithFormat(storeName))
                                }
                            }
                        }
                        
                        NavigationLink {
                            LCLazyNavigationDestination {
                                LCJITLessDiagnoseView()
                            }
                        } label: {
                            Text("lc.settings.jitlessDiagnose".loc)
                        }

                    } header: {
                        Text("lc.settings.jitLess".loc)
                    } footer: {
                        Text("lc.settings.jitLessDesc".loc)
                    }
                }
                if (store != .Unknown && store != .ADP) || LCUtils.isAppGroupAltStoreLike() {
                    Section{
                        NavigationLink {
                            LCLazyNavigationDestination {
                                LCMultiLCManagementView()
                            }
                        } label: {
                            if sharedModel.multiLCStatus == 0 {
                                Text("lc.settings.multiLC".loc)
                            } else if sharedModel.multiLCStatus == 2 {
                                Text("lc.settings.multiLCIsSecond".loc)
                            }
                            
                        }
                        .disabled(sharedModel.multiLCStatus == 2)
                        
                        if(sharedModel.multiLCStatus == 2) {
                            NavigationLink {
                                LCLazyNavigationDestination {
                                    LCJITLessDiagnoseView()
                                }
                            } label: {
                                Text("lc.settings.jitlessDiagnose".loc)
                            }
                        }
                    } footer: {
                        Text("lc.settings.multiLCDesc".loc)
                    }
                }
                
                if #available(iOS 16.1, *) {
                    Section {
                        NavigationLink {
                            LCLazyNavigationDestination {
                                LCMultitaskSettingView()
                            }
                        } label: {
                            Text("lc.appBanner.multitask".loc)
                        }
                    } footer: {
                        Text("lc.settings.multitaskDesc".loc)
                    }
                }
                
                Section {
                    if JITEnabler == .SideJITServer || JITEnabler == .JITStreamerEBLegacy {
                        HStack {
                            Text("lc.settings.JitAddress".loc)
                            Spacer()
                            TextField(JITEnabler == .SideJITServer ? "http://x.x.x.x:8080" : "http://[fd00::]:9172", text: $sideJITServerAddress)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if JITEnabler == .SideJITServer {
                        HStack {
                            Text("lc.settings.JitUDID".loc)
                            Spacer()
                            TextField("", text: $deviceUDID)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    Picker(selection: $JITEnabler) {
                        ForEach(JITEnablerType.availableCases) { enablerType in
                            Text(enablerType.displayName).tag(enablerType)
                        }
                    } label: {
                        Text("lc.settings.jitEnabler".loc)
                    }
                    if JITEnabler == .StikJITHeadless || JITEnabler == .StikDebugBuiltIn {
                        HStack {
                            Text("内置 StikJIT / StikDebug 配对状态")
                            Spacer()
                            if let pairingStatus {
                                Text(pairingStatus.summaryText)
                                    .font(.caption)
                                    .foregroundColor(pairingStatus.isReadyForBuiltInStikJIT ? .green : .orange)
                                    .multilineTextAlignment(.trailing)
                            } else {
                                Text("检测中...")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        if UserDefaults.stikDebugExist() {
                            Button {
                                LCUtils.openStikDebug(multitask: true)
                            } label: {
                                Label("打开内置 StikDebug 3.2.2（多任务浮窗）", systemImage: "ladybug.fill")
                            }
                        }
                        NavigationLink {
                            LCLazyNavigationDestination {
                                LCOnDevicePairingView()
                            }
                        } label: {
                            Label("iOS 27 本机无线自配对（免电脑）", systemImage: "iphone.radiowaves.left.and.right")
                        }
                        NavigationLink {
                            LCLazyNavigationDestination {
                                LCPerformanceJITCenterView()
                            }
                        } label: {
                            Text("管理配对文件、DDI、LocalDevVPN 与游戏脚本")
                        }
                    }

                } header: {
                    Text("JIT")
                } footer: {
                    Text("lc.settings.JitDesc".loc)
                }
                
                Section {
                    Picker(selection: $selected32BitEmulator) {
                        ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                            Text("lc.common.none".loc).tag("")
                            Text(app.appInfo.displayName()).tag(app.appInfo.relativeBundlePath!)
                        }
                    } label: {
                        Text("lc.settings.selected32BitEmulator".loc)
                    }
                }
                
                Section{
                    Toggle(isOn: $dynamicColors) {
                        Text("lc.settings.dynamicColors".loc)
                    }
                    if #available(iOS 18.0, *) {
                        Toggle(isOn: $darkModeIcon) {
                            Text("lc.settings.darkModeIcon".loc)
                        }
                    }
                    
                } header: {
                    Text("lc.settings.interface".loc)
                } footer: {
                    Text("lc.settings.dynamicColors.desc".loc)
                }
                Section{
                    Toggle(isOn: $frameShortIcon) {
                        Text("lc.settings.FrameIcon".loc)
                    }
                } header: {
                    Text("lc.common.miscellaneous".loc)
                } footer: {
                    Text("lc.settings.FrameIconDesc".loc)
                }
                
                Section {
                    Toggle(isOn: $silentSwitchApp) {
                        Text("lc.settings.silentSwitchApp".loc)
                    }
                } footer: {
                    Text("lc.settings.silentSwitchAppDesc".loc)
                }
                
                Section {
                    Toggle(isOn: $silentOpenWebPage) {
                        Text("lc.settings.silentOpenWebPage".loc)
                    }
                } footer: {
                    Text("lc.settings.silentOpenWebPageDesc".loc)
                }
                
                if sharedModel.isHiddenAppUnlocked {
                    Section {
                        Toggle(isOn: $strictHiding) {
                            Text("lc.settings.strictHiding".loc)
                        }
                    } footer: {
                        Text("lc.settings.strictHidingDesc".loc)
                    }
                }
                
                Section {
                    Toggle(isOn: $dontSignApp) {
                        Text("lc.settings.dontSign".loc)
                    }
                } footer: {
                    Text("lc.settings.dontSignDesc".loc)
                }

                Section {
                    Button {
                        clearNotifications()
                    } label: {
                        Text("lc.settings.clearNotifications".loc)
                    }
                }

                Section {
                    if sharedModel.multiLCStatus != 2 {
                        NavigationLink {
                            LCLazyNavigationDestination {
                                LCStorageManagementView()
                            }
                        } label: {
                            Text("lc.settings.storageManagement".loc)
                        }
                    }
                    NavigationLink {
                        LCLazyNavigationDestination {
                            LCDataManagementView()
                        }
                    } label: {
                        Text("lc.settings.dataManagement".loc)
                    }
                }
                
                Section {
                    HStack {
                        Image("GitHub")
                        Button("LiveContainer/LiveContainer") {
                            openGitHub()
                        }
                    }
                    HStack {
                        Image("Twitter")
                        Button("khanhduytran0") {
                            openTwitter()
                        }
                    }
                    HStack {
                        Image("GitHub")
                        Button("Huge_Black") {
                            openGitHub2()
                        }
                    }
                } header: {
                    Text("lc.settings.about".loc)
                } footer: {
                    Text("lc.settings.warning".loc)
                }
                
                VStack{
                    Text(LCUtils.getVersionInfo())
                        .foregroundStyle(.gray)
                        .onTapGesture(count: 5) {
                            sharedModel.developerMode = true
                        }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .background(Color(UIColor.systemGroupedBackground))
                    .listRowInsets(EdgeInsets())
                
                if sharedModel.developerMode {
                    Section {
                        Toggle(isOn: $injectToLCItelf) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("lc.settings.injectLCItself".loc)
                                Text("LC 本体也加载全局模块里的 dylib，宿主插件（悬浮菜单、更新管理）靠它生效；坏插件可能导致 LC 打不开，删掉出事的 dylib 即可恢复。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Toggle(isOn: $ignoreJITOnLaunch) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启动 App 时忽略 JIT")
                                Text("客体 App 启动时不启用 JIT；模拟器等需要 JIT 的 App 不要开。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Toggle(isOn: $keepSelectedWhenQuit) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("退出时保留选中的 App")
                                Text("退出 LC 后仍保留选中客体 App 的进程，后台常驻但更费电。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Toggle(isOn: $waitForDebugger) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("等待调试器")
                                Text("客体 App 启动时暂停，等调试器连接；开发调试用，平时关。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Toggle(isOn: $sharePrivateDataWithLiveProcess) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("允许 LiveProcess 访问私有数据")
                                Text("允许 LiveProcess 扩展访问私有 App 的数据；某些快捷指令或扩展功能需要时才开。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Toggle(isOn: $disableLiveProcessWatchdog) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("禁用 LiveProcess 看门狗终止")
                                Text("防止系统看门狗杀掉 LiveProcess；刷新总被中途杀掉时才开。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Button {
                            export()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("导出证书")
                                Text("导出当前签名证书（p12）备份或迁移；证书文件敏感，不要外发。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Button {
                            exportDyld()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("导出 Dyld")
                                Text("导出动态链接器文件，供开发者分析调试。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Button {
                            Task { await nukeSideStore() }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("重置 SideStore")
                                Text("清空内置 SideStore 数据并重置，需重新登录配对，非必要别点。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Button {
                            exportMainBundle()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("导出主程序包")
                                Text("导出 LC 主程序 .app，供备份或重新打包。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Button {
                            resetSymbolOffsets()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("重置符号偏移")
                                Text("重置插件注入的符号偏移缓存；iOS 升级后插件失效时用。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        Button {
                            presentFLEXOverlay()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("显示 FLEX 浮层")
                                Text("打开 FLEX 界面调试工具；未装 FLEX 时不可用。")
                                    .font(.caption)
                                    .foregroundStyle(Color.gray)
                            }
                        }
                        .disabled(NSClassFromString("FLEXManager") == nil)
                    } header: {
                        Text("开发者设置")
                    } footer: {
                        Text("lc.settings.injectLCItselfDesc".loc)
                    }
                }
            }
            .navigationBarTitle("lc.tabView.settings".loc)
            .sheet(isPresented: $customSortPresent) {
                LCCustomSortView()
            }
            .alert("lc.common.error".loc, isPresented: $errorShow){
            } message: {
                Text(errorInfo)
            }
            .alert("lc.common.success".loc, isPresented: $successShow){
            } message: {
                Text(successInfo)
            }
            .alert("lc.settings.importCertificate".loc, isPresented: $certificateImportAlert.show) {
                Button {
                    certificateImportAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertificateDesc".loc)
            }
            .alert("lc.settings.removeCertificate".loc, isPresented: $certificateRemoveAlert.show) {
                Button(role: .destructive) {
                    certificateRemoveAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateRemoveAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.removeCertificateDesc".loc)
            }
            .alert("lc.settings.importCertFromBuiltinSideStore".loc, isPresented: $certificateImportFromBuiltInSideStoreAlert.show) {
                Button {
                    certificateImportFromBuiltInSideStoreAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }
                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportFromBuiltInSideStoreAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertFromBuiltinSideStoreDesc".loc)
            }
            .betterFileImporter(isPresented: $certificateImportFileAlert.show, types: [.p12], multiple: false, callback: { fileUrls in
                certificateImportFileAlert.close(result: fileUrls[0])
            }, onDismiss: {
                certificateImportFileAlert.close(result: nil)
            })
            .textFieldAlert(
                isPresented: $certificateImportPasswordAlert.show,
                title: "lc.settings.importCertificateInputPassword".loc,
                text: $certificateImportPasswordAlert.initVal,
                placeholder: "",
                action: { newText in
                    certificateImportPasswordAlert.close(result: newText)
                },
                actionCancel: {_ in
                    certificateImportPasswordAlert.close(result: nil)
                    certificateImportPasswordAlert.show = false
                }
            )
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear() {
            refreshPairingStatusAsync()
            if !isViewAppeared {
                guard navigation.selectedTab == .settings, let link = navigation.deepLink else { return }
                navigation.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: navigation.selectedTab) { newTab in
            if newTab == .settings {
                refreshPairingStatusAsync()
            }
        }
        .onChange(of: JITEnabler) { _ in
            refreshPairingStatusAsync()
        }
        .onChange(of: navigation.deepLink) { link in
            guard navigation.selectedTab == .settings, let link else { return }
            navigation.deepLink = nil
            handleURL(url: link)
        }
    }

    private func refreshPairingStatusAsync() {
        guard JITEnabler == .StikJITHeadless || JITEnabler == .StikDebugBuiltIn else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let status = LCPairingFileManager.inspectStatus()
            DispatchQueue.main.async {
                self.pairingStatus = status
            }
        }
    }
    
    func openGitHub() {
        UIApplication.shared.open(URL(string: "https://github.com/LiveContainer/LiveContainer")!)
    }
    
    func openGitHub2() {
        UIApplication.shared.open(URL(string: "https://github.com/hugeBlack")!)
    }
    
    func openTwitter() {
        UIApplication.shared.open(URL(string: "https://twitter.com/khanhduytran0")!)
    }

    func clearNotifications() {
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.removeAllDeliveredNotifications()
        notificationCenter.removeAllPendingNotificationRequests()
        if #available(iOS 16.0, *) {
            notificationCenter.setBadgeCount(0)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
    }

    func export() {
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        
        // 1. Copy embedded.mobileprovision from the main bundle to Documents
        if let embeddedURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            let destinationURL = documentsURL.appendingPathComponent("embedded.mobileprovision")
            do {
                try fileManager.copyItem(at: embeddedURL, to: destinationURL)
                print("Successfully copied embedded.mobileprovision to Documents.")
            } catch {
                print("Error copying embedded.mobileprovision: \(error)")
            }
        } else {
            print("embedded.mobileprovision not found in the main bundle.")
        }
        
        // 2. Read "certData" from UserDefaults and save to cert.p12 in Documents
        if let certData = LCUtils.certificateData() {
            let certFileURL = documentsURL.appendingPathComponent("cert.p12")
            do {
                try certData.write(to: certFileURL)
                print("Successfully wrote certData to cert.p12 in Documents.")
            } catch {
                print("Error writing certData to cert.p12: \(error)")
            }
        } else {
            print("certData not found in UserDefaults.")
        }
        
        // 3. Read "certPassword" from UserDefaults and save to pass.txt in Documents
        if let certPassword = LCSharedUtils.certificatePassword() {
            let passwordFileURL = documentsURL.appendingPathComponent("pass.txt")
            do {
                try certPassword.write(to: passwordFileURL, atomically: true, encoding: .utf8)
                print("Successfully wrote certPassword to pass.txt in Documents.")
            } catch {
                print("Error writing certPassword to pass.txt: \(error)")
            }
        } else {
            print("certPassword not found in UserDefaults.")
        }
    }
    
    func exportMainBundle() {
        let url = Bundle.main.bundleURL
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let destinationURL = documentsURL.appendingPathComponent(url.lastPathComponent)
            try fileManager.copyItem(at: url, to: destinationURL)
            print("Successfully copied main bundle to Documents.")
        } catch {
            print("Error copying main bundle \(error)")
        }
    }
    
    func resetSymbolOffsets() {
        LCUtils.appGroupUserDefault.removeObject(forKey: LCKeys.symbolOffsetCache)
    }
    
    func presentFLEXOverlay() {
        let manager = (NSClassFromString("FLEXManager") as? NSObject.Type)?.perform(NSSelectorFromString("sharedManager"))
            .takeUnretainedValue() as? NSObject
        manager?.perform(NSSelectorFromString("showExplorer"))
    }
    
    func importCertificate() async {
        guard let doImport = await certificateImportAlert.open(), doImport else {
            return
        }
        guard let certificateURL = await certificateImportFileAlert.open() else {
            return
        }
        guard let certificatePassword = await certificateImportPasswordAlert.open() else {
            return
        }
        let certificateData : Data
        do {
            certificateData = try Data(contentsOf: certificateURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        
        guard let certTeamId = LCUtils.getCertTeamId(withKeyData: certificateData, password: certificatePassword),
              certTeamId == LCSharedUtils.teamIdentifier() else {
            errorInfo = "lc.settings.invalidCertError".loc
            errorShow = true
            return
        }

        LCUtils.appGroupUserDefault.set(certificateData, forKey: LCKeys.certificateData)
        LCUtils.appGroupUserDefault.set(certificatePassword, forKey: LCKeys.certificatePassword)
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: LCKeys.certificateUpdateDate)
        certificateDataFound = true

        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: LCKeys.appGroupID)
    }
    
    func importCertificateFromSideStore() async {
        if UserDefaults.sideStoreExist() {
            if let ans = await certificateImportFromBuiltInSideStoreAlert.open(), ans {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificate",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                
                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                
                guard status == errSecSuccess else {
                    if status == errSecItemNotFound {
                        errorInfo = "lc.settings.importCertFromBuiltinSideStore.certNotFounndErr".loc
                        errorShow = true
                    } else {
                        errorInfo = "Keychain read error: \(status)"
                        errorShow = true
                    }
                    return
                }
                
                guard let data = item as? Data else {
                    errorInfo = "Failed to decode certificate data"
                    errorShow = true
                    return
                }
                
                let passwordQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificatePassword",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                
                var passwordItem: CFTypeRef?
                let passwordStatus = SecItemCopyMatching(passwordQuery as CFDictionary, &passwordItem)
                var password = ""
                if passwordStatus == errSecSuccess,
                   let passwordData = passwordItem as? Data,
                   let pwd = String(data: passwordData, encoding: .utf8) {
                    password = pwd
                }
                
                onSideStoreCertificateCallback(certificateData: data, password: password)
                
                return
            }
        }
        
        let storeScheme : String
        if store == .AltStore {
            storeScheme = "altstore-classic"
        } else {
            storeScheme = "sidestore"
        }
        
        guard let url = URL(string: "\(storeScheme.lowercased())://certificate?callback_template=livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29") else {
            errorInfo = "Failed to initialize certificate import URL."
            errorShow = true
            return
        }
        await UIApplication.shared.open(url)
    }
    func onSideStoreCertificateCallback(certificateData: Data, password: String) {
        LCUtils.appGroupUserDefault.set(certificateData, forKey: LCKeys.certificateData)
        LCUtils.appGroupUserDefault.set(password, forKey: LCKeys.certificatePassword)
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: LCKeys.certificateUpdateDate)
        certificateDataFound = true
    }
    
    func removeCertificate() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }

        LCUtils.appGroupUserDefault.set(nil, forKey: LCKeys.certificateData)
        LCUtils.appGroupUserDefault.set(nil, forKey: LCKeys.certificatePassword)
        LCUtils.appGroupUserDefault.set(nil, forKey: LCKeys.certificateUpdateDate)
        certificateDataFound = false

        UserDefaults.standard.set(nil, forKey: LCKeys.appGroupID)
    }
    
    func nukeSideStore() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }
        do {
            let fm = FileManager.default
            let sidestoreAppGroupURL = LCPath.lcGroupDocPath.deletingLastPathComponent()
            try fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Database"))
            try fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Apps"))
        } catch {
            print("wtf \(error)")
        }
    }
    
    func exportDyld() {
        let url = URL(fileURLWithPath: "/usr/lib/dyld")
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let destinationURL = documentsURL.appendingPathComponent(url.lastPathComponent)
            try fileManager.copyItem(at: url, to: destinationURL)
            print("Successfully copied dyld to Documents.")
        } catch {
            print("Error copying dyld \(error)")
        }
    }
    
    func handleURL(url: URL) {
        if url.host == "certificate" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
                guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                      let password = queryItems["password"],
                      let certData = Data(base64Encoded: encodedCert)
                else { return }
                
                onSideStoreCertificateCallback(certificateData: certData, password: password)
                
            }
        }
    }
}


// MARK: - zh15 LCAnimeTheme 全部设置进 LC 设置页
// 通过运行时反射直连插件 LCATSettingsStore 改值 + saveAndNotify，即时生效并落盘 settings.json
import UniformTypeIdentifiers

final class LCATSettingsBridge: ObservableObject {
    @Published var tick = 0
    var store: NSObject? {
        _ = LCBuiltInModulesManager.loadAnimeThemeIfNeeded()
        guard let cls = NSClassFromString("LCATSettingsStore") as? NSObject.Type,
              cls.responds(to: Selector(("shared"))) else { return nil }
        return cls.perform(Selector(("shared")))?.takeUnretainedValue() as? NSObject
    }
    var available: Bool { store != nil }
    func bool(_ k: String, _ d: Bool = false) -> Bool { (store?.value(forKey: k) as? NSNumber)?.boolValue ?? d }
    func int(_ k: String, _ d: Int = 0) -> Int { (store?.value(forKey: k) as? NSNumber)?.intValue ?? d }
    func double(_ k: String, _ d: Double = 0) -> Double { (store?.value(forKey: k) as? NSNumber)?.doubleValue ?? d }
    func string(_ k: String) -> String { (store?.value(forKey: k) as? String) ?? "" }
    func array(_ k: String) -> [String] { (store?.value(forKey: k) as? [String]) ?? [] }
    func set(_ k: String, _ v: Any?) {
        guard let s = store else { return }
        s.setValue(v, forKey: k)
        if s.responds(to: Selector(("saveAndNotify"))) { _ = s.perform(Selector(("saveAndNotify"))) }
        tick += 1
    }
    func call(_ sel: String) {
        guard let s = store, s.responds(to: Selector((sel))) else { return }
        _ = s.perform(Selector((sel))); tick += 1
    }
    func applyPreset(_ id: String) {
        guard let s = store, s.responds(to: Selector(("applyPresetWithId:"))) else { return }
        _ = s.perform(Selector(("applyPresetWithId:")), with: id); tick += 1
    }
    // 媒体导入：拷进 ApplicationSupport/LCAnimeTheme/<subdir>/ 并写相对路径
    func importMedia(url: URL, subdir: String, key: String?, appendKey: String?) {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let dir = base.appendingPathComponent("LCAnimeTheme/\(subdir)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(Int(Date().timeIntervalSince1970))_\(url.lastPathComponent)"
        let dest = dir.appendingPathComponent(name)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try? fm.removeItem(at: dest)
        guard (try? fm.copyItem(at: url, to: dest)) != nil else { return }
        let rel = "\(subdir)/\(name)"
        if let key { set(key, rel) }
        if let appendKey { set(appendKey, array(appendKey) + [rel]) }
    }
}

struct LCATAllSettingsView: View {
    @AppStorage(LCKeys.appLayoutStyle) private var lcAppLayoutStyle = 0 // zh20: 苹果桌面开关放插件设置里
    @StateObject private var b = LCATSettingsBridge()
    @State private var importTarget: (subdir: String, key: String?, appendKey: String?)? = nil
    @State private var showImporter = false
    @State private var confirmReset = false

    private func toggle(_ label: String, _ key: String, _ def: Bool = false) -> some View {
        Toggle(label, isOn: Binding(get: { b.bool(key, def) }, set: { b.set(key, NSNumber(value: $0)) }))
    }
    private func slider(_ label: String, _ key: String, _ range: ClosedRange<Double>, _ def: Double, _ fmt: String = "%.2f") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label); Spacer(); Text(String(format: fmt, b.double(key, def))).foregroundColor(.secondary) }
            Slider(value: Binding(get: { b.double(key, def) }, set: { b.set(key, NSNumber(value: $0)) }), in: range)
        }
    }
    private func intSlider(_ label: String, _ key: String, _ range: ClosedRange<Double>, _ def: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label); Spacer(); Text("\(b.int(key, def))").foregroundColor(.secondary) }
            Slider(value: Binding(get: { Double(b.int(key, def)) }, set: { b.set(key, NSNumber(value: Int($0.rounded()))) }), in: range, step: 1)
        }
    }
    private func picker(_ label: String, _ key: String, _ def: Int, _ options: [(Int, String)]) -> some View {
        Picker(label, selection: Binding(get: { b.int(key, def) }, set: { b.set(key, NSNumber(value: $0)) })) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        }
    }
    private func hexField(_ label: String, _ key: String) -> some View {
        HStack {
            Text(label); Spacer()
            TextField("跟随预设 #RRGGBB", text: Binding(
                get: { b.string(key) },
                set: { b.set(key, $0.isEmpty ? nil : $0) }))
                .multilineTextAlignment(.trailing).autocorrectionDisabled()
        }
    }
    private func importButton(_ label: String, subdir: String, key: String? = nil, appendKey: String? = nil) -> some View {
        Button(label) { importTarget = (subdir, key, appendKey); showImporter = true }
    }

    var body: some View {
        Form {
            // zh25: 苹果桌面独立开关已删,合并进③的 App 页布局选择器(第 7 项)
            if !b.available {
                Section { Text("LCAnimeTheme 未加载：先在设置「美化」区打开桌面美化主题开关，再回来调。").foregroundColor(.secondary) }
            }
            Section("① 内置主题") {
                Picker("切换主题", selection: Binding(get: { b.string("activePresetId") }, set: { b.applyPreset($0) })) {
                    Text("乐奈·抹茶").tag("rana_matcha"); Text("樱梦").tag("sakura_dream")
                    Text("星海").tag("star_sea"); Text("月辉").tag("moon_glow")
                    Text("冰璃").tag("ice_crystal"); Text("绯夜").tag("crimson_night")
                    Text("翡翠").tag("emerald_forest"); Text("晨曦").tag("morning_dawn")
                    Text("幻蝶").tag("phantom_butterfly")
                }
                hexField("全局主题主色", "customPrimaryColorHex")
                hexField("文字颜色", "customTextColorHex")
                hexField("卡片边框颜色", "customCardBorderColorHex")
                toggle("要乐奈元素装饰", "ranaDecorationsEnabled")
            }
            Section("② 背景与视差") {
                importButton("导入竖屏背景图/GIF/MP4", subdir: "Backgrounds", key: "portraitBackgroundPath")
                importButton("导入横屏独立背景", subdir: "Backgrounds", key: "landscapeBackgroundPath")
                slider("背景模糊", "backgroundBlur", 0...1, 0)
                slider("背景亮度", "backgroundBrightness", -0.5...0.5, 0)
                slider("背景透明度", "backgroundOpacity", 0...1, 0.88)
                slider("背景缩放", "backgroundScale", 1...2.5, 1)
                slider("水平偏移", "backgroundOffsetX", -0.5...0.5, 0)
                slider("垂直偏移", "backgroundOffsetY", -0.5...0.5, 0)
                picker("裁剪模式", "backgroundCropMode", 0, [(0, "铺满裁剪"), (1, "完整适应"), (2, "自由偏移")])
                toggle("视差+陀螺仪", "parallaxEnabled")
                Button("清除自定义背景", role: .destructive) {
                    b.set("portraitBackgroundPath", nil); b.set("landscapeBackgroundPath", nil)
                }
            }
            Section("③ 布局、图标与字体") {
                // zh25: 布局模式与苹果桌面合并为一个选择器。0-5=插件 layoutMode,6=苹果桌面(lcAppLayoutStyle=1)。
                // 底层两个键都不变:旧用户装 zh25 后,原来开苹果桌面的显示选中「苹果桌面」,
                // 原来用插件布局的显示选中原 layoutMode,自动迁移不变样。
                Picker("App 页布局", selection: Binding(
                    get: { lcAppLayoutStyle == 1 ? 6 : b.int("layoutMode", 1) },
                    set: { v in
                        if v == 6 { lcAppLayoutStyle = 1 }
                        else { lcAppLayoutStyle = 0; b.set("layoutMode", NSNumber(value: v)) }
                    })) {
                    Text("原版列表").tag(0)
                    Text("iOS 桌面网格").tag(1)
                    Text("二次元卡片").tag(2)
                    Text("横向封面").tag(3)
                    Text("大型海报").tag(4)
                    Text("极简图标").tag(5)
                    Text("苹果桌面").tag(6)
                }
                Text("苹果桌面 = 苹果主屏幕式网格;其余为插件布局模式。改完回 App 页即生效。")
                    .font(.caption).foregroundColor(.secondary)
                intSlider("每行列数", "columnsPerRow", 2...6, 4)
                slider("图标大小 pt", "iconSize", 40...96, 58, "%.0f")
                slider("图标间距 pt", "itemSpacing", 4...28, 14, "%.0f")
                slider("图标圆角（0=自动）", "iconCornerRadius", 0...48, 0, "%.0f")
                toggle("图标描边", "iconBorderEnabled")
                toggle("图标发光", "iconGlowEnabled")
                slider("卡片透明度", "cardOpacity", 0.12...1, 0.78)
                toggle("显示应用名称", "showAppNames", true)
                Picker("字体", selection: Binding(get: { b.string("fontStyleKey") }, set: { b.set("fontStyleKey", $0) })) {
                    Text("圆体 Rounded").tag("rounded"); Text("系统").tag("system")
                    Text("衬线").tag("serif"); Text("自定义导入").tag("custom")
                }
                importButton("导入字体 TTF/OTF", subdir: "Fonts", key: "customFontPath")
                slider("字号 pt", "fontSize", 10...20, 13, "%.0f")
                toggle("JIT 状态标记", "showJITBadge", true)
                toggle("选中游戏自动换背景与主题色", "autoSwitchThemePerGame")
                toggle("横屏自动主机模式", "autoLandscapeConsoleMode", true)
                picker("排序方式", "sortMode", 0, [(0, "自定义"), (1, "最近游玩"), (2, "游玩最多"), (3, "名称")])
                toggle("分类筛选栏", "showCategoryBar", true)
                toggle("图标封面自动取色", "autoGameAccentColor")
                toggle("轻点先开详情页", "openDetailOnTap")
            }
            Section("④ 液态玻璃与样式") {
                toggle("液态玻璃", "liquidGlassEnabled")
                toggle("优先 iOS 26/27 原生玻璃", "preferNativeLiquidGlass")
                slider("玻璃强度", "glassIntensity", 0.1...1, 0.35)
                picker("导航栏样式", "navBarStyle", 1, [(0, "玻璃"), (1, "悬浮胶囊"), (2, "紧凑"), (3, "标准")])
                picker("按钮样式", "buttonStyle", 3, [(0, "液态胶囊"), (1, "二次元描边"), (2, "柔和粉彩"), (3, "极简无框")])
                picker("弹窗样式", "popupStyle", 2, [(0, "液态玻璃"), (1, "深色磨砂"), (2, "浅色清透"), (3, "二次元边框")])
                toggle("全局导航/标签栏美化", "applyGlobalBarTheming", true)
                toggle("美化其他页面（源/模块/设置）", "beautifyOtherPages", true)
                toggle("底部状态小胶囊（存储/证书）", "showStatusPill")
            }
            Section("⑤ 粒子、动画与触觉") {
                toggle("粒子特效", "particlesEnabled")
                picker("粒子类型", "particleType", 0, [(0, "关闭"), (1, "抹茶猫爪"), (2, "樱花"), (3, "星光"), (4, "月辉"), (5, "雪花"), (6, "彼岸花"), (7, "翡翠光点"), (8, "晨曦暖光"), (9, "幻蝶")])
                intSlider("粒子数量", "particleDensity", 4...80, 14)
                slider("粒子速度", "particleSpeed", 0.3...2, 0.75)
                toggle("动画总开关", "animationsEnabled", true)
                slider("动画速度", "animationSpeed", 0.5...2, 1)
                toggle("卡片选中放大", "animCardScaleEnabled")
                toggle("图标弹性反馈", "animIconBounceEnabled")
                toggle("背景交叉淡入", "animBgCrossfadeEnabled")
                toggle("启动过渡光效", "animLaunchFlashEnabled")
                toggle("菜单玻璃", "animMenuGlassEnabled")
                toggle("按钮光效", "animButtonGlowEnabled")
                slider("触觉强度", "hapticStrength", 0...1, 0.55)
            }
            Section("⑥ 看板娘") {
                toggle("启用看板娘", "mascotEnabled")
                importButton("导入透明 PNG 立绘", subdir: "Mascot", key: "mascotImagePath")
                slider("位置 X", "mascotPosX", 0...1, 0.82)
                slider("位置 Y", "mascotPosY", 0...1, 0.76)
                slider("缩放", "mascotScale", 0.35...1.8, 0.9)
                slider("透明度", "mascotOpacity", 0.1...1, 0.95)
                toggle("显示在图标上层", "mascotAboveApps")
                toggle("呼吸动画", "mascotBreathingEnabled")
                importButton("导入语音", subdir: "Mascot/Voices", appendKey: "mascotVoiceFiles")
                Text("语音 \(b.array("mascotVoiceFiles").count) 条 · 台词 \(b.array("mascotDialogues").count) 条（台词/分时段问候在插件原设置页编辑）")
                    .font(.caption).foregroundColor(.secondary)
                importButton("导入 Live2D HTML（实验性）", subdir: "Mascot", key: "mascotLive2DHTMLPath")
            }
            Section("⑦ 背景音乐") {
                toggle("启用 BGM", "bgmEnabled")
                importButton("导入音乐 MP3/AAC/WAV/M4A", subdir: "BGM", appendKey: "bgmTrackFiles")
                Text("歌单 \(b.array("bgmTrackFiles").count) 首").font(.caption).foregroundColor(.secondary)
                slider("音量", "bgmVolume", 0...1, 0.45)
                toggle("单曲循环", "bgmSingleLoop", true)
                toggle("随机播放", "bgmShuffle")
                toggle("淡入淡出", "bgmFadeEnabled", true)
                toggle("悬浮迷你控制器", "showMiniBGMController")
                Button("清空歌单", role: .destructive) { b.set("bgmTrackFiles", [String]()) }
            }
            Section("⑧ 主题包与备份") {
                Text("导入/导出 .lctheme 主题包与 .lcbackup 游戏外观备份在插件原设置页操作（主题主界面「主题美化」按钮）；其余全部设置都在本页。")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("⑨ 性能与维护") {
                toggle("低功耗模式", "lowPowerMode")
                toggle("极简零动画", "ultraMinimalMode")
                toggle("蓝牙手柄操控", "gameControllerEnabled", true)
                Button("恢复默认设置（保留自定义排序）", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("LCAnimeTheme 全部设置")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result, let t = importTarget {
                b.importMedia(url: url, subdir: t.subdir, key: t.key, appendKey: t.appendKey)
            }
        }
        .alert("恢复默认设置？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("恢复", role: .destructive) { b.call("resetToDefaults") }
        }
    }
}
