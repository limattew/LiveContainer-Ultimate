// MVVM 分层止血: 自 LCAppListView.swift 纯搬移, 签名与行为不变。
import SwiftUI

// zh36: 苹果桌面渐变色抽成共用来源。原来渐变只画在网格 ZStack 里,
// 网格在宿主标题/搜索框下方,ignoresSafeArea 也只能撑满网格自身区域,
// 顶部导航+大标题+搜索一带露宿主黑底、与下面渐变有分界(真机截图)。
// 现在整页(标题/搜索/网格)共用同一层渐变背景,顶部与下面同色。
enum LCThemeGradient {
    // zh26: 苹果桌面背景渐变跟随插件主题,不再写死紫色/粉色。
    // 颜色来源与插件设置同一处:LCATSettingsStore.shared.activePreset
    // (LCATThemePreset 的 canvasTopColor/canvasBottomColor),中间色用
    // store.resolvedPrimaryColor(含用户自定义主色)。底栏为超薄毛玻璃,
    // 渐变透过底栏显示,故底栏颜色随之一起变。插件未加载时回退旧渐变。
    static var colors: [Color] {
        let fallback = [Color(red:0.13,green:0.16,blue:0.38), Color(red:0.45,green:0.20,blue:0.55), Color(red:0.85,green:0.35,blue:0.45)]
        _ = LCBuiltInModulesManager.loadAnimeThemeIfNeeded()
        guard let cls = NSClassFromString("LCATSettingsStore") as? NSObject.Type,
              cls.responds(to: Selector(("shared"))),
              let store = cls.perform(Selector(("shared")))?.takeUnretainedValue() as? NSObject,
              store.responds(to: NSSelectorFromString("activePreset")),
              let preset = store.value(forKey: "activePreset") as? NSObject else { return fallback }
        func color(_ obj: NSObject, _ key: String) -> Color? {
            guard obj.responds(to: NSSelectorFromString(key)),
                  let ui = obj.value(forKey: key) as? UIColor else { return nil }
            return Color(uiColor: ui)
        }
        guard let top = color(preset, "canvasTopColor"),
              let bottom = color(preset, "canvasBottomColor") else { return fallback }
        let mid = color(store, "resolvedPrimaryColor") ?? color(preset, "primaryColor") ?? top
        return [top, mid, bottom]
    }
}

// zh36: 苹果桌面时隐藏导航栏自身背景,让整页渐变透到状态栏/标题区,
// 不再露黑色导航底。只在该布局启用,不影响其他页面。
struct LCHiddenNavBarBackground: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled, #available(iOS 16.0, *) {
            content.toolbarBackground(.hidden, for: .navigationBar)
        } else {
            content
        }
    }
}

// zh17: 苹果主屏幕式布局：4列 squircle 图标+名称、壁纸渐变、页码点、Dock
struct LCAppleHomeGridView: View {
    let apps: [LCAppModel]
    var animationsEnabled: Bool = true // zh28: 搜索期间关动画防卡
    var showsBackground: Bool = true // zh36: 整页背景已由父层铺时关掉内层,避免双层渐变相位差出分界
    let darkModeIcon: Bool
    let onTap: (LCAppModel) -> Void
    @State private var page = 0
    @State private var themeRevision = 0
    private let perPage = 24
    private var pages: [[LCAppModel]] {
        stride(from: 0, to: max(apps.count,1), by: perPage).map { Array(apps[$0..<min($0+perPage, apps.count)]) }
    }
    private var themeGradientColors: [Color] {
        _ = themeRevision
        return LCThemeGradient.colors
    }
    var body: some View {
        ZStack {
            if showsBackground {
                LinearGradient(colors: themeGradientColors, startPoint:.topLeading, endPoint:.bottomTrailing)
                    .ignoresSafeArea()
                    .animation(animationsEnabled ? LCAnim.fade : nil, value: themeRevision) // zh27 渐变过渡;zh28 搜索时关
            }
            VStack(spacing: 10) {
                TabView(selection: $page) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { idx, pageApps in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 4), spacing: 22) {
                            ForEach(pageApps, id: \.self) { app in
                                Button { onTap(app) } label: {
                                    VStack(spacing: 5) {
                                        IconImageView(icon: app.appInfo.iconIsDarkIcon(darkModeIcon) ?? UIImage())
                                            .frame(width: 60, height: 60)
                                            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                                        Text(app.displayName)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.white)
                                            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(LCPressableButtonStyle()) // zh27: 图标按压缩放反馈
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.top, 16)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                if pages.count > 1 {
                    HStack(spacing: 7) {
                        ForEach(0..<pages.count, id: \.self) { i in
                            Capsule().fill(.white.opacity(i == page ? 0.95 : 0.4))
                                .frame(width: i == page ? 18 : 7, height: 7) // zh27: 页码点弹性伸缩
                        }
                    }
                    .animation(animationsEnabled ? LCAnim.spring : nil, value: page) // zh28 搜索时关
                }
            }
        }
        // zh26: 插件换主题/改主色时同步刷新渐变
        .onReceive(NotificationCenter.default.publisher(for: LCNotificationNames.animeThemeSettingsDidChangeLegacy)) { _ in
            themeRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: LCNotificationNames.animeThemeSettingsDidChange)) { _ in
            themeRevision += 1
        }
    }
}
