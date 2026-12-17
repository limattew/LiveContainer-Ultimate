//
//  ContentView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Combine
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

class SearchContext: ObservableObject {
    @Published var query: String = ""
    @Published var debouncedQuery: String = ""
    @Published var isTyping: Bool = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        // zh28: 输入一变化就进入「搜索中」并保持到结果更新后,
        // 避免搜索聚焦/输入/结果刷新时列表 spring 动画叠加卡顿
        $query
            .sink { [weak self] _ in if self?.isTyping == false { self?.isTyping = true } } // zh29: 避免重复发布触发整页重绘
            .store(in: &cancellables)
        $query
            .debounce(for: .seconds(0.2), scheduler: DispatchQueue.main)
            .sink { [weak self] value in
                if self?.isTyping == false { self?.isTyping = true }
                if self?.debouncedQuery != value { self?.debouncedQuery = value }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if self?.isTyping == true { self?.isTyping = false }
                }
            }
            .store(in: &cancellables)
    }
}

// zh27: 全局动画优化——统一原生 spring 曲线与克制时长,尊重「减少动态效果」
enum LCAnim {
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.86)
    static let quick = Animation.spring(response: 0.24, dampingFraction: 0.9)
    static let fade = Animation.easeInOut(duration: 0.28)
}

struct LCPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : LCAnim.quick, value: configuration.isPressed)
    }
}

struct AppReplaceOption : Hashable {
    var isReplace: Bool
    var nameOfFolderToInstall: String
    var appToReplace: LCAppModel?
}

private struct LCBuiltInAnimeLauncherView: UIViewControllerRepresentable {
    @Environment(\.isSearching) private var isSearching

    final class Coordinator {
        var lastIsSearching = false
        var lastToolbarSweep = Date.distantPast // zh29: 全树清扫节流
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        context.coordinator.lastIsSearching = isSearching
        if let cls = NSClassFromString("LCATLauncherViewController") as? UIViewController.Type {
            Self.neutralizePluginToolbarLayout(cls)
            let vc = cls.init()
            Self.scheduleRemovePluginToolbar(in: vc)
            return vc
        }
        return UIViewController()
    }

    // zh21: zh20 只 removeFromSuperview 不够——插件在 layout 时(layoutHeaderButtons)
    // 会把 headerGlassBar 重新 addSubview 回来,所以工具栏还在。
    // 先把插件重排工具栏的两个方法换成空实现,再按属性名直接移除 headerGlassBar。
    private static var toolbarLayoutNeutralized = false
    private static var isFixingPluginLayout = false
    // zh30: 点搜索时「中间卡一下再上去」——键盘弹出动画期间插件重排把头部
    // 重置到顶部,我们的纠正瞬间跳变回去,与键盘动画曲线打架,看起来先停顿
    // 再上移。记录键盘动画时长/曲线,动画窗口内的纠正改用同一曲线平滑过渡。
    private static var keyboardAnimEnd = Date.distantPast
    private static var keyboardAnimDuration: TimeInterval = 0.25
    private static var keyboardAnimCurve: UIView.AnimationCurve = .easeInOut
    private static var keyboardObserverInstalled = false
    static func installKeyboardObserver() {
        guard !keyboardObserverInstalled else { return }
        keyboardObserverInstalled = true
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let info = note.userInfo
                let duration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
                let curveRaw = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue ?? 7
                Self.keyboardAnimDuration = max(duration, 0.1)
                Self.keyboardAnimCurve = UIView.AnimationCurve(rawValue: curveRaw) ?? .easeInOut
                Self.keyboardAnimEnd = Date().addingTimeInterval(duration + 0.05)
            }
        }
    }
    // zh31: zh30 每帧 layout 都新开一个 UIView.animate 纠正,动画互相叠加
    // 打断,反而两段感;且网格 contentInset 每帧改会触发 collectionView
    // 全部 cell 重新 layout + 玻璃头部 backdrop 实时模糊重绘,展开/收回都卡。
    // 改为:键盘动画期间头部同步纠正(只改 frame,不开动画,成本低);
    // 网格完全冻结(inset/offset 不动),动画结束后一次性纠正。
    static var isKeyboardAnimating: Bool { keyboardAnimEnd.timeIntervalSinceNow > 0.03 }
    private static var gridFixScheduled = false
    static func scheduleGridFixAfterKeyboard(in vc: UIViewController, root: UIView) {
        guard !gridFixScheduled else { return }
        gridFixScheduled = true
        let delay = max(keyboardAnimEnd.timeIntervalSinceNow, 0.05) + 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak vc, weak root] in
            gridFixScheduled = false
            guard let vc, let root, root.window != nil else { return }
            fixHeaderPosition(in: vc, root: root)
            fixGridPosition(in: vc, root: root)
        }
    }
    static func neutralizePluginToolbarLayout(_ cls: AnyClass) {
        guard !toolbarLayoutNeutralized else { return }
        toolbarLayoutNeutralized = true
        installKeyboardObserver()
        for name in ["layoutHeaderButtons", "updateHeaderEditingButtonsVisibility"] {
            let sel = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(cls, sel) else { continue }
            let block: @convention(block) (AnyObject) -> Void = { _ in }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        // zh24: zh23 只靠定时循环(0~8 秒)下移头部,但插件自己有
        // viewDidLayoutSubviews + syncWithHostNavigationGeometry,每次 layout
        // 都按宿主顶栏几何把标题/搜索框 frame 改回去(顶栏已隐藏 => 顶到
        // 状态栏),定时纠正被覆盖,真机截图搜索框仍压时钟/灵动岛。
        // 改为包装插件的 viewDidLayoutSubviews:原布局跑完后立刻纠正头部
        // 与网格位置,之后每次重排都会再纠正,不再被覆盖。
        let layoutSel = NSSelectorFromString("viewDidLayoutSubviews")
        if let method = class_getInstanceMethod(cls, layoutSel) {
            let originalIMP = method_getImplementation(method)
            typealias LayoutFunc = @convention(c) (AnyObject, Selector) -> Void
            let original = unsafeBitCast(originalIMP, to: LayoutFunc.self)
            let block: @convention(block) (AnyObject) -> Void = { obj in
                original(obj, layoutSel)
                guard !Self.isFixingPluginLayout,
                      let vc = obj as? UIViewController,
                      let root = vc.viewIfLoaded else { return }
                Self.isFixingPluginLayout = true
                defer { Self.isFixingPluginLayout = false }
                Self.fixHeaderPosition(in: vc, root: root)
                Self.fixGridPosition(in: vc, root: root)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }

    // zh21: 真删除插件 App 页工具栏行(布局/JIT/主题)
    static func scheduleRemovePluginToolbar(in vc: UIViewController) {
        for delay in [0.0, 0.5, 2.0] { // zh29: 7 次全树清扫减到 3 次
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak vc] in
                guard let vc, let root = vc.viewIfLoaded else { return }
                // 按插件属性名直接拿工具栏视图移除,并置空引用防复活
                if vc.responds(to: NSSelectorFromString("headerGlassBar")),
                   let bar = vc.value(forKey: "headerGlassBar") as? UIView {
                    bar.removeFromSuperview()
                    vc.setValue(nil, forKey: "headerGlassBar")
                }
                removePluginToolbar(in: root, rootWidth: root.bounds.width)
                fixHeaderPosition(in: vc, root: root)
                fixGridPosition(in: vc, root: root)
            }
        }
    }

    // zh23: zh22 隐藏宿主顶栏后,插件标题/搜索框顶进状态栏与灵动岛重叠
    // (真机截图:搜索框压在时钟上、标题被盖)。把插件头部整体下移到安全区下方;
    // 只在仍重叠时下移,插件重排后本循环会再纠正,不会累积下移。
    // zh29: layout 钩子在键盘动画期间每帧触发,KVC 查属性很贵。
    // 用关联对象缓存头部/网格视图弱引用,失效(superview 为空)才重查。
    private final class WeakViewBox { weak var view: UIView?; init(_ v: UIView) { view = v } }
    private static var headerCacheKey: UInt8 = 0
    private static var gridCacheKey: UInt8 = 0
    static func cachedHeaderViews(in vc: UIViewController) -> [UIView] {
        if let boxes = objc_getAssociatedObject(vc, &headerCacheKey) as? [WeakViewBox] {
            let views = boxes.compactMap { $0.view }.filter { $0.superview != nil }
            if views.count == boxes.count, !views.isEmpty { return views }
        }
        var views: [UIView] = []
        for name in ["consoleTitleLabel", "searchGlassWrap", "categoryScrollView"] {
            guard vc.responds(to: NSSelectorFromString(name)),
                  let v = vc.value(forKey: name) as? UIView, v.superview != nil else { continue }
            views.append(v)
        }
        objc_setAssociatedObject(vc, &headerCacheKey, views.map(WeakViewBox.init), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return views
    }

    // zh32: 搜索过渡期由我们隐藏插件头部,避免与系统 searchable 栏双框
    private static var pluginHeaderHiddenForSearch = false
    static func applySearchTransition(in vc: UIViewController, searching: Bool) {
        guard let root = vc.viewIfLoaded else { return }
        let headerViews = cachedHeaderViews(in: vc)
        if searching {
            pluginHeaderHiddenForSearch = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for v in headerViews { v.alpha = 0 }
            CATransaction.commit()
        } else {
            // 收回:等键盘动画结束再恢复头部,过渡期只留系统栏渐隐
            let delay = max(keyboardAnimEnd.timeIntervalSinceNow, 0.05)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak vc] in
                pluginHeaderHiddenForSearch = false
                guard let vc, let root = vc.viewIfLoaded else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for v in cachedHeaderViews(in: vc) { v.alpha = 1 }
                CATransaction.commit()
                fixHeaderPosition(in: vc, root: root)
                fixGridPosition(in: vc, root: root)
            }
        }
        // 网格 inset 单次平滑过渡(跟随键盘曲线),不再冻结后一次性跳变
        guard vc.responds(to: NSSelectorFromString("collectionView")),
              let collection = vc.value(forKey: "collectionView") as? UIScrollView,
              collection.superview != nil else { return }
        let collectionTop = collection.convert(collection.bounds, to: root).minY
        let targetBottom: CGFloat
        if searching {
            // 系统搜索栏底部:安全区 + 8 + 栏高约 44
            targetBottom = root.safeAreaInsets.top + 8 + 44
        } else {
            var hb: CGFloat = 0
            for v in headerViews where v.bounds.height > 0 {
                hb = max(hb, v.convert(v.bounds, to: root).maxY)
            }
            guard hb > 0 else { return }
            targetBottom = hb
        }
        let desiredInset = max(0, targetBottom + 12 - collectionTop)
        let oldInset = collection.contentInset.top
        guard abs(desiredInset - oldInset) > 1 else { return }
        let wasAtTop = collection.contentOffset.y <= -oldInset + 1
        let duration = max(keyboardAnimEnd.timeIntervalSinceNow, 0.2)
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            collection.contentInset.top = desiredInset
            collection.verticalScrollIndicatorInsets.top = desiredInset
            if wasAtTop { collection.contentOffset.y = -desiredInset }
        }
    }

    static func fixHeaderPosition(in vc: UIViewController, root: UIView) {
        let safeTop = root.safeAreaInsets.top
        guard safeTop > 0, !pluginHeaderHiddenForSearch else { return }
        let headerViews = cachedHeaderViews(in: vc).filter { !$0.isHidden && $0.alpha > 0.01 && $0.bounds.height > 0 }
        guard !headerViews.isEmpty else { return }
        let headerTop = headerViews.map { $0.convert($0.bounds, to: root).minY }.min() ?? 0
        // zh26: 用户要求第二个布局(插件布局)整体下移约 28pt:搜索框/分类行
        // 一起下移,网格由 fixGridPosition 跟随头部底部;底栏不动。
        // desiredTop 只是下限,插件每次重排后按差值纠正,不会累积下移。
        let desiredTop = safeTop + 8 + 28
        guard headerTop < desiredTop - 1 else { return }
        let delta = desiredTop - headerTop
        // zh31: 同步纠正不开动画——插件每帧重置、我们每帧拉回,视觉上静止;
        // 开动画反而每帧叠加新动画造成两段感。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for v in headerViews {
            let dyInParent = v.superview.map { $0.convert(CGPoint(x: 0, y: delta), from: root).y - $0.convert(CGPoint.zero, from: root).y } ?? delta
            v.frame.origin.y += dyInParent
        }
        CATransaction.commit()
    }

    // zh22: zh21 空实现 layoutHeaderButtons 后,插件不再给 collectionView 设置
    // 顶部 inset,App 网格顶到标题/搜索框下面重叠。手动把网格下移到搜索框下方。
    static func fixGridPosition(in vc: UIViewController, root: UIView) {
        // zh31: 键盘动画期间冻结网格——改 contentInset 会让全部 cell 每帧
        // 重新 layout,玻璃背景 backdrop 模糊也每帧重绘。延到动画结束一次纠正。
        if isKeyboardAnimating {
            scheduleGridFixAfterKeyboard(in: vc, root: root)
            return
        }
        let collection: UIScrollView
        if let box = objc_getAssociatedObject(vc, &gridCacheKey) as? WeakViewBox,
           let cached = box.view as? UIScrollView, cached.superview != nil {
            collection = cached
        } else {
            guard vc.responds(to: NSSelectorFromString("collectionView")),
                  let found = vc.value(forKey: "collectionView") as? UIScrollView,
                  found.superview != nil else { return }
            objc_setAssociatedObject(vc, &gridCacheKey, WeakViewBox(found), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            collection = found
        }
        var headerBottom: CGFloat = 0
        for v in cachedHeaderViews(in: vc) where !v.isHidden && v.alpha > 0.01 && v.bounds.height > 0 { // zh32: 搜索期隐藏的头部不参与 inset
            headerBottom = max(headerBottom, v.convert(v.bounds, to: root).maxY)
        }
        guard headerBottom > 0 else { return }
        let collectionTop = collection.convert(collection.bounds, to: root).minY
        let desiredInset = max(0, headerBottom + 12 - collectionTop)
        let oldInset = collection.contentInset.top
        guard abs(desiredInset - oldInset) > 1 else { return }
        let wasAtTop = collection.contentOffset.y <= -oldInset + 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        collection.contentInset.top = desiredInset
        collection.verticalScrollIndicatorInsets.top = desiredInset
        if wasAtTop {
            collection.contentOffset.y = -desiredInset
        }
        CATransaction.commit()
    }

    static func allTexts(in view: UIView) -> [String] {
        var out: [String] = []
        if let btn = view as? UIButton, let t = btn.currentTitle ?? btn.titleLabel?.text { out.append(t) }
        if let lbl = view as? UILabel, let t = lbl.text { out.append(t) }
        if let l = view.accessibilityLabel { out.append(l) }
        for sub in view.subviews { out += allTexts(in: sub) }
        return out
    }

    static func removePluginToolbar(in view: UIView, rootWidth: CGFloat) {
        for sub in view.subviews {
            let h = sub.bounds.height, w = sub.bounds.width
            if h >= 24, h <= 140, w >= rootWidth * 0.55 {
                let texts = allTexts(in: sub).joined(separator: " ")
                let hits = ["布局", "JIT", "主题"].filter { texts.contains($0) }.count
                if hits >= 2 {
                    // zh21: 从视图层级彻底移除,不留隐藏视图/空行
                    sub.removeFromSuperview()
                    continue
                }
            }
            removePluginToolbar(in: sub, rootWidth: rootWidth)
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // zh29: 原来每次 SwiftUI 更新(搜索每敲一字/键盘动画)都排 7 个定时器
        // 全树递归找工具栏,是搜索卡顿主因。工具栏删除方法已被中和、不会复活,
        // 清扫节流到 4 秒一次足够兜底。
        if !isSearching, Date().timeIntervalSince(context.coordinator.lastToolbarSweep) > 4 { // zh31: 搜索期间不清扫
            context.coordinator.lastToolbarSweep = Date()
            Self.scheduleRemovePluginToolbar(in: uiViewController)
        }
        if context.coordinator.lastIsSearching != isSearching {
            context.coordinator.lastIsSearching = isSearching
            // zh32: 真机视频确认——点搜索时系统 searchable 栏升到顶部,
            // 插件头部(App 标题+插件搜索框)隐藏太晚,过渡期两个搜索框
            // 叠在一起;网格 inset 被冻结后一次性纠正,跳一下才稳。
            // 聚焦瞬间同步隐藏插件头部(只留系统栏),收回时等键盘动画
            // 结束再恢复,避免双框;网格 inset 用键盘曲线单次平滑过渡,
            // 不再冻结后跳变。
            Self.applySearchTransition(in: uiViewController, searching: isSearching)
            let settleSel = NSSelectorFromString("scheduleNavigationGeometrySettlePass")
            if uiViewController.responds(to: settleSel) {
                uiViewController.perform(settleSel)
            } else {
                let syncSel = NSSelectorFromString("syncWithHostNavigationGeometry")
                if uiViewController.responds(to: syncSel) {
                    uiViewController.perform(syncSel)
                }
            }
        }
    }

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: ()) {
        let suspendSel = NSSelectorFromString("suspendForBackgroundOrMultitask:")
        if uiViewController.responds(to: suspendSel) {
            let imp = uiViewController.method(for: suspendSel)
            typealias SuspendFunc = @convention(c) (AnyObject, Selector, Bool) -> Void
            let fn = unsafeBitCast(imp, to: SuspendFunc.self)
            fn(uiViewController, suspendSel, false)
        }
        let restoreSel = NSSelectorFromString("restoreHostBarsIfNeeded")
        if uiViewController.responds(to: restoreSel) {
            uiViewController.perform(restoreSel)
        }
    }
}

// zh17: 苹果主屏幕式布局：4列 squircle 图标+名称、壁纸渐变、页码点、Dock
private struct LCAppleHomeGridView: View {
    let apps: [LCAppModel]
    var animationsEnabled: Bool = true // zh28: 搜索期间关动画防卡
    let darkModeIcon: Bool
    let onTap: (LCAppModel) -> Void
    @State private var page = 0
    @State private var themeRevision = 0
    private let perPage = 24
    private var pages: [[LCAppModel]] {
        stride(from: 0, to: max(apps.count,1), by: perPage).map { Array(apps[$0..<min($0+perPage, apps.count)]) }
    }
    // zh26: 苹果桌面背景渐变跟随插件主题,不再写死紫色/粉色。
    // 颜色来源与插件设置同一处:LCATSettingsStore.shared.activePreset
    // (LCATThemePreset 的 canvasTopColor/canvasBottomColor),中间色用
    // store.resolvedPrimaryColor(含用户自定义主色)。底栏为超薄毛玻璃,
    // 渐变透过底栏显示,故底栏颜色随之一起变。插件未加载时回退旧渐变。
    private var themeGradientColors: [Color] {
        _ = themeRevision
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
    var body: some View {
        ZStack {
            LinearGradient(colors: themeGradientColors, startPoint:.topLeading, endPoint:.bottomTrailing)
                .ignoresSafeArea()
                .animation(animationsEnabled ? LCAnim.fade : nil, value: themeRevision) // zh27 渐变过渡;zh28 搜索时关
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
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("LCATSettingsDidChangeNotification"))) { _ in
            themeRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("com.lcanimetheme.settingsDidChange"))) { _ in
            themeRevision += 1
        }
    }
}

struct LCAppListView : View, LCAppBannerDelegate, LCAppModelDelegate {
    @State var didAppear = false
    @AppStorage("lcAppLayoutStyle") private var lcAppLayoutStyle = 0 // zh18: 0=插件原布局 1=苹果桌面
    // ipa choosing stuff
    @State var choosingIPA = false
    @State var errorShow = false
    @State var errorInfo = ""
    
    // ipa installing stuff
    @State var installprogressVisible = false
    // zh20: 一键全部更新队列(逐个装,自动覆盖同 bundle)
    @State private var pendingInstallURLs: [URL] = []
    @State private var processingInstallQueue = false
    @State private var autoReplaceInstall = false
    @State var installProgressPercentage : Float = 0.0
    @State var installObserver : NSKeyValueObservation?
    
    @State var installOptions: [AppReplaceOption]
    @StateObject var installReplaceAlert = AlertHelper<AppReplaceOption>()
    
    @State var webViewOpened = false
    @State var webViewURL : URL = URL(string: "about:blank")!
    @StateObject private var webViewUrlInput = InputHelper()
    
    @EnvironmentObject var downloadHelper: DownloadHelper
    @StateObject private var installUrlInput = InputHelper()
    
    @State private var jitLog = ""
    @StateObject private var jitAlert = YesNoHelper()
    
    @StateObject private var runWhenMultitaskAlert = YesNoHelper()
    
    @StateObject private var generatedIconStyleSelector = AlertHelper<GeneratedIconStyle>()
    
    @State var safariViewOpened = false
    @State var safariViewURL = URL(string: "https://google.com")!
    
    @State private var navigateTo : AnyView?
    @State private var isNavigationActive = false
    
    @State private var helpPresent = false
    
    @State private var customSortViewPresent = false
    
    @EnvironmentObject private var sharedModel : SharedModel
    @EnvironmentObject private var sharedAppSortManager : LCAppSortManager
    
    @AppStorage("LCMultitaskMode", store: LCUtils.appGroupUserDefault) var multitaskMode: MultitaskMode = .virtualWindow
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false
    @AppStorage(LCBuiltInModulesManager.animeThemeEnabledKey) private var builtInAnimeThemeEnabled = true
    @AppStorage(LCBeautify.themeKey) private var beautifyTheme = 0
    @AppStorage(LCBeautify.gradientKey) private var beautifyGradient = true
    @State private var builtInThemeRevision = 0

    private var shouldRenderBuiltInAnimeTheme: Bool {
        _ = builtInThemeRevision
        return LCBuiltInModulesManager.isAnimeThemeBundled && builtInAnimeThemeEnabled && LCBuiltInModulesManager.isAnimeThemeLoaded
    }
    
    @State private var isViewAppeared = false
    
    @ObservedObject var searchContext: SearchContext = SearchContext()
    @Environment(\.isSearching) private var isSearching
    // zh28: 搜索聚焦(键盘弹出)/输入/有查询词期间一律不播 spring/淡入动画,
    // 只保留系统搜索框自身最短过渡,避免与键盘/重排/毛玻璃叠加卡顿
    private var searchActive: Bool { isSearching || !searchContext.query.isEmpty || searchContext.isTyping } // zh31: 去掉 keyboardVisible 状态,键盘通知不再触发整页 body 重算
    private var listAnimation: Animation? { searchActive ? nil : LCAnim.spring }
    var sortedApps: [LCAppModel] {
        return sharedAppSortManager.sortedApps
    }
    
    var sortedHiddenApps: [LCAppModel] {
        return sharedAppSortManager.sortedHiddenApps
    }
    
    // zh29: body 一次求值会多次读 filteredApps(网格/列表/计数),原来每次全量过滤。
    // 按 (查询词, 应用数) 缓存结果,同帧/同查询直接复用。
    private static var filterCache: (query: String, count: Int, result: [LCAppModel])?
    var filteredApps: [LCAppModel] {
        let apps = sortedApps
        let q = searchContext.debouncedQuery
        if q.isEmpty { return apps }
        if let c = Self.filterCache, c.query == q, c.count == apps.count { return c.result }
        let result = apps.filter { app in
            app.appInfo.displayName().localizedCaseInsensitiveContains(q) ||
            app.appInfo.bundleIdentifier()!.localizedCaseInsensitiveContains(q)
        }
        Self.filterCache = (q, apps.count, result)
        return result
    }
    
    var filteredHiddenApps: [LCAppModel] {
        let apps = sortedHiddenApps
        if searchContext.debouncedQuery.isEmpty || !sharedModel.isHiddenAppUnlocked {
            return apps
        } else {
            return apps.filter { app in
                app.appInfo.displayName().localizedCaseInsensitiveContains(searchContext.debouncedQuery) ||
                app.appInfo.bundleIdentifier()!.localizedCaseInsensitiveContains(searchContext.debouncedQuery)
            }
        }
    }
    
    init() {
        _installOptions = State(initialValue: [])
    }
    
    var body: some View {
        NavigationView {
            Group {
                if shouldRenderBuiltInAnimeTheme {
                    ZStack {
                        NavigationLink(
                            destination: navigateTo,
                            isActive: $isNavigationActive,
                            label: {
                                EmptyView()
                        })
                        .hidden()

                        // zh18: 插件原布局恢复，苹果桌面作可切换选项(设置页美化区切换)
                        // zh27: 切换布局模式平滑交叉过渡(位置逻辑不变)
                        if lcAppLayoutStyle == 1 {
                            LCAppleHomeGridView(apps: filteredApps, animationsEnabled: !searchActive, darkModeIcon: darkModeIcon) { app in
                                Task { try? await app.runApp() }
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        } else {
                            LCBuiltInAnimeLauncherView()
                                .ignoresSafeArea()
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                    }
                    .animation(searchActive ? nil : LCAnim.spring, value: lcAppLayoutStyle)
                    .animation(searchActive ? nil : LCAnim.fade, value: builtInThemeRevision)
                } else {
                    ScrollView {
                        NavigationLink(
                            destination: navigateTo,
                            isActive: $isNavigationActive,
                            label: {
                                EmptyView()
                        })
                        .hidden()
                        
                        LazyVStack(spacing: 12) { // zh9 美化：卡片间距
                            ForEach(filteredApps, id: \.self) { app in
                                LCAppBanner(appModel: app, delegate: self)
                            }
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                        }
                        .padding()
                        .animation(listAnimation, value: filteredApps)

                        VStack {
                            if LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
                                if sharedModel.isHiddenAppUnlocked {
                                    LazyVStack {
                                        HStack {
                                            Text("lc.appList.hiddenApps".loc)
                                                .font(.system(.title2).bold())
                                            Spacer()
                                        }
                                        
                                        ForEach(filteredHiddenApps, id: \.self) { app in
                                            LCAppBanner(appModel: app, delegate: self)
                                        }
                                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                                        
                                    }
                                    .padding()
                                    .transition(.opacity)
                                    .animation(listAnimation, value: filteredHiddenApps)
                                    
                                    if sharedModel.hiddenApps.count == 0 {
                                        Text("lc.appList.hideAppTip".loc)
                                            .foregroundStyle(.gray)
                                    }
                                }
                            } else if sharedModel.hiddenApps.count > 0 {
                                LazyVStack {
                                    HStack {
                                        Text("lc.appList.hiddenApps".loc)
                                            .font(.system(.title2).bold())
                                        Spacer()
                                    }
                                    ForEach(filteredHiddenApps, id: \.self) { app in
                                        if sharedModel.isHiddenAppUnlocked {
                                            LCAppBanner(appModel: app, delegate: self)
                                        } else {
                                            LCAppSkeletonBanner()
                                        }
                                    }
                                    .animation(listAnimation, value: sharedModel.isHiddenAppUnlocked)
                                    .onTapGesture {
                                        Task { await authenticateUser() }
                                    }
                                }
                                .padding()
                                .animation(listAnimation, value: filteredHiddenApps)
                            }

                            let appCount = sharedModel.isHiddenAppUnlocked ? filteredApps.count + filteredHiddenApps.count : filteredApps.count
                            Text(appCount > 0 || searchContext.debouncedQuery != "" ? "lc.appList.appCounter %lld".localizeWithFormat(appCount) : (sharedModel.multiLCStatus == 2 ? "lc.appList.convertToSharedToShowInLC2".loc : "lc.appList.installTip".loc))
                                .padding(.horizontal)
                                .foregroundStyle(.gray)
                                .animation(listAnimation, value: appCount)
                                .onTapGesture(count: 3) {
                                    Task { await authenticateUser() }
                                }
                        }.animation(listAnimation, value: LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding"))

                        if sharedModel.multiLCStatus == 2 {
                            Text("lc.appList.manageInPrimaryTip".loc).foregroundStyle(.gray).padding()
                        }

                    }
                    .coordinateSpace(name: "scroll")
                    .background {
                        if beautifyGradient {
                            LinearGradient(colors: [Color(uiColor: LCBeautify.themes[min(max(beautifyTheme,0),LCBeautify.themes.count-1)].start).opacity(0.18), Color(uiColor: LCBeautify.themes[min(max(beautifyTheme,0),LCBeautify.themes.count-1)].end).opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                .ignoresSafeArea()
                                .animation(searchActive ? nil : LCAnim.fade, value: beautifyTheme) // zh27 主题过渡;zh28 搜索时关
                                .transition(.opacity)
                        }
                    }
                    .onAppear {
                        onAppear()
                        if sharedAppSortManager.sortedApps.isEmpty && !sharedModel.apps.isEmpty {
                            sharedAppSortManager.sortedApps = sharedAppSortManager.getSortedApps(
                                sharedModel.apps,
                                sortType: sharedAppSortManager.appSortType,
                                customSortOrder: sharedAppSortManager.customSortOrder
                            )
                        }
                    }
                }
            }
            .navigationBarProgressBar(show:$installprogressVisible, progress: $installProgressPercentage)
            .onAppear {
                if !didAppear {
                    onAppear()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: LCBuiltInModulesManager.themeModeDidChangeNotification)) { _ in
                builtInAnimeThemeEnabled = LCBuiltInModulesManager.isAnimeThemeEnabled
                builtInThemeRevision += 1
            }
            
            .navigationTitle("lc.appList.myApps".loc)
            // zh22: 插件布局时隐藏宿主顶栏(+/StikDebug/链接),App 页只留插件自己的标题+搜索
            .navigationBarHidden(shouldRenderBuiltInAnimeTheme && lcAppLayoutStyle == 0)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if sharedModel.multiLCStatus != 2 {
                        if !installprogressVisible {
                            Menu {
                                
                                Button("lc.appList.installFromIpa".loc, systemImage: "doc.badge.plus", action: {
                                    choosingIPA = true
                                })
                                Button("lc.appList.installFromUrl".loc, systemImage: "link.badge.plus", action: {
                                    Task{ await startInstallFromUrl() }
                                })
                            } label: {
                                Label("add", systemImage: "plus")
                            }
                            
                        } else {
                            ProgressView().progressViewStyle(.circular).padding(.horizontal, 8)
                        }
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    // zh9: SideStore 已并入底部「续签」分页，应用页不再显示其图标（与 StikDebug 同为内置模块，仅保留 StikDebug 入口）
                    if UserDefaults.stikDebugExist() {
                        HStack(spacing: 12) {
                            if false && UserDefaults.sideStoreExist() {
                                Button {
                                    if LCLoopbackPolicy.isSideStoreAutoCheckEnabled {
                                        LCUtils.openSideStoreWithLoopbackCheck(delegate: self, autoRefreshAll: false)
                                    } else {
                                        LCUtils.openSideStore(delegate: self)
                                    }
                                } label: {
                                    IconImageView(icon: BuiltInSideStoreAppInfo.shared.iconIsDarkIcon(darkModeIcon))
                                        .frame(width: UIFont.preferredFont(forTextStyle: .body).lineHeight, height: UIFont.preferredFont(forTextStyle: .body).lineHeight)
                                }
                                .contextMenu {
                                    Button {
                                        LCUtils.openSideStoreWithLoopbackCheck(delegate: self, autoRefreshAll: true)
                                    } label: {
                                        Label("一键检测回环并刷新全部应用", systemImage: "arrow.triangle.2.circlepath")
                                    }
                                    Button {
                                        LCUtils.openSideStore(delegate: self)
                                    } label: {
                                        Label("直接打开内置 SideStore（跳过检测）", systemImage: "arrow.up.forward.app")
                                    }
                                }
                            }
                            if UserDefaults.stikDebugExist() {
                                Button {
                                    LCUtils.openStikDebug(delegate: self, multitask: false)
                                } label: {
                                    IconImageView(icon: BuiltInStikDebugAppInfo.shared.iconIsDarkIcon(darkModeIcon))
                                        .frame(width: UIFont.preferredFont(forTextStyle: .body).lineHeight, height: UIFont.preferredFont(forTextStyle: .body).lineHeight)
                                }
                                .contextMenu {
                                    Button {
                                        LCUtils.openStikDebug(delegate: self, multitask: false)
                                    } label: {
                                        Label("前台完整模式（支持 SideStore 安装的应用）", systemImage: "arrow.up.forward.app")
                                    }
                                    Button {
                                        LCUtils.openStikDebug(delegate: self, multitask: true)
                                    } label: {
                                        Label("多任务浮窗模式", systemImage: "macwindow")
                                    }
                                }
                            }
                        }
                    } else {
                        Button("Help", systemImage: "questionmark") {
                            helpPresent = true
                        }
                    }
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button("lc.appList.openLink".loc, systemImage: "link", action: {
                        Task { await onOpenWebViewTapped() }
                    })
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .alert("lc.common.error".loc, isPresented: $errorShow){
            Button("lc.common.ok".loc, action: {
            })
            Button("lc.common.copy".loc, action: {
                copyError()
            })
        } message: {
            Text(errorInfo)
        }
        .betterFileImporter(isPresented: $choosingIPA, types: [.ipa, .tipa], multiple: false, callback: { fileUrls in
            Task { await startInstallApp(fileUrls[0]) }
        }, onDismiss: {
            choosingIPA = false
        })
        .alert("lc.appList.installation".loc, isPresented: $installReplaceAlert.show) {
            ForEach(installOptions, id: \.self) { installOption in
                Button(role: installOption.isReplace ? .destructive : nil, action: {
                    installReplaceAlert.close(result: installOption)
                }, label: {
                    Text(installOption.isReplace ? installOption.nameOfFolderToInstall : "lc.appList.installAsNew".loc)
                })
            
            }
            Button(role: .cancel, action: {
                installReplaceAlert.close(result: nil)
            }, label: {
                Text("lc.appList.abortInstallation".loc)
            })
        } message: {
            Text("lc.appList.installReplaceTip".loc)
        }
        .alert("lc.webView.runApp".loc, isPresented: $runWhenMultitaskAlert.show) {
            Button(role: .destructive) {
                runWhenMultitaskAlert.close(result: true)
            } label: {
                Text("lc.common.continue".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                runWhenMultitaskAlert.close(result: false)
            }
        } message: {
            Text("lc.appBanner.confirmRunWhenMultitasking".loc)
        }
        .alert("lc.appList.generatedIconStyleSelector.title".loc, isPresented:$generatedIconStyleSelector.show) {
            Button {
                generatedIconStyleSelector.close(result: .Light)
            } label: {
                Text("lc.appList.generatedIconStyleSelector.light".loc)
            }
            Button {
                generatedIconStyleSelector.close(result: .Dark)
            } label: {
                Text("lc.appList.generatedIconStyleSelector.dark".loc)
            }
            Button {
                generatedIconStyleSelector.close(result: .Original)
            } label: {
                Text("lc.appList.generatedIconStyleSelector.original".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                generatedIconStyleSelector.close(result: nil)
            }
        }
        .textFieldAlert(
            isPresented: $webViewUrlInput.show,
            title:  "lc.appList.enterUrlTip".loc,
            text: $webViewUrlInput.initVal,
            placeholder: "scheme://",
            action: { newText in
                webViewUrlInput.close(result: newText)
            },
            actionCancel: {_ in
                webViewUrlInput.close(result: nil)
            }
        )
        .textFieldAlert(
            isPresented: $installUrlInput.show,
            title:  "lc.appList.installUrlInputTip".loc,
            text: $installUrlInput.initVal,
            placeholder: "https://",
            action: { newText in
                installUrlInput.close(result: newText)
            },
            actionCancel: {_ in
                installUrlInput.close(result: nil)
            }
        )
        .sheet(isPresented: $jitAlert.show, onDismiss: {
            jitAlert.close(result: false)
        }) {
            JITEnablingModal
        }
        .onChange(of: jitAlert.show) { newValue in
            sharedModel.isJITModalOpen = newValue
        }
        .fullScreenCover(isPresented: $webViewOpened) {
            LCWebView(url: $webViewURL, isPresent: $webViewOpened, itmsServicesHandler: { urlStr in
                await installFromPlist(urlStr: urlStr)
            })
        }
        .fullScreenCover(isPresented: $safariViewOpened) {
            SafariView(url: $safariViewURL)
        }
        .sheet(isPresented: $helpPresent) {
            LCHelpView(isPresent: $helpPresent)
        }
        .sheet(isPresented: $customSortViewPresent) {
            LCCustomSortView()
        }
        .onAppear() {
            if !isViewAppeared {
                if let webpageUrlStr = UserDefaults.standard.string(forKey: "webPageToOpen") {
                    Task { await openWebView(urlString: webpageUrlStr) }
                    UserDefaults.standard.set(nil, forKey: "webPageToOpen")
                }
                
                guard sharedModel.selectedTab == .apps, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .apps, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
        .onDrop(of: [.url], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                guard let url else { return }
                Task {
                    guard let urlToOpen = await webViewUrlInput.open(initVal: url.absoluteString), urlToOpen != "" else {
                        return
                    }
                    await openWebView(urlString: urlToOpen)
                }
            }
            return true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.InstallAppNotification)) { obj in
            guard let obj2 = obj.object as? [String: Any] else { return }
            if let urls = obj2["urls"] as? [URL], !urls.isEmpty {
                // zh20: 一键全部更新——入队逐个安装,自动覆盖
                pendingInstallURLs.append(contentsOf: urls)
                autoReplaceInstall = true
                Task { await processInstallQueue() }
            } else if let installUrl = obj2["url"] as? URL {
                Task { await installFromUrl(urlStr: installUrl.absoluteString) }
            }
        }
        .searchable(text: $searchContext.query)
        // zh28: 键盘弹出即关动画(覆盖点搜索聚焦瞬间),收起后恢复
        // zh31: 键盘通知不再驱动 SwiftUI 状态,避免展开/收回时整页重算

    }
    
    var JITEnablingModal : some View {
        NavigationView {
            ScrollViewReader { proxy in
                ScrollView {
                    Text("lc.appBanner.waitForJitMsg".loc)
                        .padding(.vertical)
                        .id(0)
                    
                    HStack {
                        Text(jitLog)
                            .font(.system(size: 12).monospaced())
                            .fixedSize(horizontal: false, vertical: false)
                            .textSelection(.enabled)
                        Spacer()
                    }
                    
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .onAppear {
                    proxy.scrollTo(0)
                }
            }
            .navigationTitle("lc.appBanner.waitForJitTitle".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("lc.common.cancel".loc, role: .cancel) {
                        jitAlert.close(result: false)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        jitAlert.close(result: true)
                    } label: {
                        Text("lc.appBanner.jitLaunchNow".loc)
                    }
                }
            }
        }
    }
    
    func onOpenWebViewTapped() async {
        guard let urlToOpen = await webViewUrlInput.open(), urlToOpen != "" else {
            return
        }
        await openWebView(urlString: urlToOpen)
        
    }
    func onAppear() {
        for app in sharedModel.apps {
            app.delegate = self
        }
        for app in sharedModel.hiddenApps {
            app.delegate = self
        }
        didAppear = true
    }
    
    
    func openWebView(urlString: String) async {
        guard var urlToOpen = URLComponents(string: urlString), urlToOpen.url != nil else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        if urlToOpen.scheme == nil || urlToOpen.scheme! == "" {
            urlToOpen.scheme = "https"
        }
        
        if urlToOpen.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: urlString)
            return
        }
        
        if urlToOpen.scheme != "https" && urlToOpen.scheme != "http" {
            var appToLaunch : LCAppModel? = nil
            var appListsToConsider = [sharedModel.apps]
            if sharedModel.isHiddenAppUnlocked || !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
                appListsToConsider.append(sharedModel.hiddenApps)
            }
            appLoop:
            for appList in appListsToConsider {
                for app in appList {
                    if let schemes = app.appInfo.urlSchemes() {
                        for scheme in schemes {
                            if let scheme = scheme as? String, scheme == urlToOpen.scheme {
                                appToLaunch = app
                                break appLoop
                            }
                        }
                    }
                }
            }


            guard let appToLaunch = appToLaunch else {
                errorInfo = "lc.appList.schemeCannotOpenError %@".localizeWithFormat(urlToOpen.scheme!)
                errorShow = true
                return
            }
            
            if appToLaunch.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    return
                }
            }
            
            do {
                try await appToLaunch.runApp(urlStr: urlToOpen.url!.absoluteString)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            return
        }
        webViewURL = urlToOpen.url!
        if webViewOpened {
            webViewOpened = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: {
                webViewOpened = true
            })
        } else {
            webViewOpened = true
        }
    }


    
    // zh20: 逐个处理一键全部更新队列
    func processInstallQueue() async {
        guard !processingInstallQueue else { return }
        processingInstallQueue = true
        while !pendingInstallURLs.isEmpty {
            let url = pendingInstallURLs.removeFirst()
            await installFromUrl(urlStr: url.absoluteString)
        }
        processingInstallQueue = false
        autoReplaceInstall = false
    }

    func startInstallApp(_ fileUrl:URL) async {
        do {
            self.installprogressVisible = true
            try await installIpaFile(fileUrl)
            try FileManager.default.removeItem(at: fileUrl)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            self.installprogressVisible = false
        }
    }
    
    nonisolated func decompress(_ path: String, _ destination: String ,_ progress: Progress) async -> Int32 {
        extract(path, destination, progress)
    }
    
    func installIpaFile(_ url:URL) async throws {
        let fm = FileManager()
        
        let installProgress = Progress.discreteProgress(totalUnitCount: 100)
        self.installProgressPercentage = 0.0
        self.installObserver = installProgress.observe(\.fractionCompleted) { p, v in
            DispatchQueue.main.async {
                self.installProgressPercentage = Float(p.fractionCompleted)
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)
        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) {
            try fm.removeItem(at: payloadPath)
        }
        
        // decompress
        guard await decompress(url.path, fm.temporaryDirectory.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        var appBundleName : String? = nil
        for fileName in payloadContents {
            if fileName.hasSuffix(".app") {
                appBundleName = fileName
                break
            }
        }
        guard let appBundleName = appBundleName else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)
        
        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace : LCAppModel? = nil
        // Folder exist! show alert for user to choose which bundle to replace
        var sameBundleIdApp = sharedModel.apps.filter { app in
            return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
        }
        if sameBundleIdApp.count == 0 {
            sameBundleIdApp = sharedModel.hiddenApps.filter { app in
                return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
            }
            
            // we found a hidden app, we need to authenticate before proceeding
            if sameBundleIdApp.count > 0 && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        self.installprogressVisible = false
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    self.installprogressVisible = false
                    return
                }
            }
            
        }
        
        if fm.fileExists(atPath: outputFolder.path) || sameBundleIdApp.count > 0 {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"
            
            self.installOptions = [AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath)]
            
            for app in sameBundleIdApp {
                self.installOptions.append(AppReplaceOption(isReplace: true, nameOfFolderToInstall: app.appInfo.relativeBundlePath, appToReplace: app))
            }

            // zh20: 一键全部更新时自动选覆盖,不逐个弹窗
            let autoChosen = autoReplaceInstall ? self.installOptions.first(where: { $0.isReplace }) : nil
            let chosenOption: AppReplaceOption?
            if let autoChosen { chosenOption = autoChosen } else { chosenOption = await installReplaceAlert.open() }
            guard let installOptionChosen = chosenOption else {
                // user cancelled
                self.installprogressVisible = false
                try fm.removeItem(at: payloadPath)
                return
            }
            
            if let appToReplace = installOptionChosen.appToReplace, appToReplace.uiIsShared {
                outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            } else {
                outputFolder = LCPath.bundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            }
            appRelativePath = installOptionChosen.nameOfFolderToInstall
            appToReplace = installOptionChosen.appToReplace
            if installOptionChosen.isReplace {
                try fm.removeItem(at: outputFolder)
            }
        }
        // Move it!
        try fm.moveItem(at: appFolderPath, to: outputFolder)
        let finalNewApp = LCAppInfo(bundlePath: outputFolder.path)
        finalNewApp?.relativeBundlePath = appRelativePath
        
        guard let finalNewApp else {
            errorInfo = "lc.appList.appInfoInitError".loc
            errorShow = true
            return
        }
        
        // patch and sign it
        var signError : String? = nil
        var signSuccess = false
        await withUnsafeContinuation({ c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                installProgress.addChild(signProgress!, withPendingUnitCount: 20)
            }, forceSign: false)
        })
        
        // we leave it unsigned even if signing failed
        if let signError {
            if signSuccess {
                errorInfo = "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)"
            } else {
                errorInfo = signError.loc
            }
            errorShow = true
        }
        
        if let appToReplace {
            LCAppModel.copy(fromApp: appToReplace, toAppInfo: finalNewApp)
        } else {
            // enable SDK version spoof by defalut
            finalNewApp.spoofSDKVersion = true
        }
        finalNewApp.installationDate = Date.now
        
        DispatchQueue.main.async {
            if let appToReplace {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                
                if appToReplace.uiIsHidden {
                    sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                    sharedModel.hiddenApps.append(newAppModel)
                } else {
                    sharedModel.apps.removeAll { $0 == appToReplace }
                    sharedModel.apps.append(newAppModel)
                }

            } else {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                sharedModel.apps.append(newAppModel)
                
                // add url schemes
                if let urlSchemes = finalNewApp.urlSchemes(), urlSchemes.count > 0 {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .addObjects(from: urlSchemes as! [Any])
                }
            }

            self.installprogressVisible = false
        }
    }
    
    func startInstallFromUrl() async {
        guard let installUrlStr = await installUrlInput.open(), installUrlStr.count > 0 else {
            return
        }
        if let url = URL(string:installUrlStr), url.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: installUrlStr)
            return
        }
        await installFromUrl(urlStr: installUrlStr)
    }
    
    func installFromPlist(urlStr: String) async {
        if self.installprogressVisible {
            return
        }
        
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        
        var plistUrlStr = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if plistUrlStr.lowercased().hasPrefix("itms-services://") {
            if let urlComponents = URLComponents(string: plistUrlStr),
               let queryItems = urlComponents.queryItems,
               let urlParam = queryItems.first(where: { $0.name == "url" })?.value {
                plistUrlStr = urlParam
            } else {
                errorInfo = "lc.appList.plistInvalidError".loc
                errorShow = true
                return
            }
        }
        
        guard let plistUrl = URL(string: plistUrlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: plistUrl)
            
            guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let firstItem = items.first,
                  let assets = firstItem["assets"] as? [[String: Any]] else {
                errorInfo = "lc.appList.plistParseError".loc
                errorShow = true
                return
            }
            
            var ipaUrlStr: String?
            for asset in assets {
                if let kind = asset["kind"] as? String, kind == "software-package",
                   let url = asset["url"] as? String {
                    ipaUrlStr = url
                    break
                }
            }
            
            guard let ipaUrlStr else {
                errorInfo = "lc.appList.plistNoIpaError".loc
                errorShow = true
                return
            }
            
            await installFromUrl(urlStr: ipaUrlStr)
            
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }
    
    func installFromUrl(urlStr: String) async {
        // ignore any install request if we are installing another app
        if self.installprogressVisible {
            return
        }
        
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        
        guard var installUrl = URL(string: urlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        self.installprogressVisible = true
        defer {
            self.installprogressVisible = false
        }
        
        if installUrl.isFileURL {
            // install from local, we directly call local install method
            let fileExtension = installUrl.pathExtension.lowercased()
            if fileExtension != "ipa" && fileExtension != "tipa" {
                errorInfo = "lc.appList.urlFileIsNotIpaError".loc
                errorShow = true
                return
            }
            
            let fm = FileManager.default
            var didStartAccessing = false
            if !fm.isReadableFile(atPath: installUrl.path),
               let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
                do {
                    var isStale = false
                    let resolvedURL = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    installUrl = resolvedURL
                    didStartAccessing = resolvedURL.startAccessingSecurityScopedResource()
                } catch {
                    errorInfo =  "Failed to resolve shared IPA bookmark: \(error.localizedDescription)"
                    errorShow = true
                    return
                }
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                didStartAccessing = installUrl.startAccessingSecurityScopedResource()
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                errorInfo = "lc.appList.ipaAccessError".loc
                errorShow = true
                return
            }
            
            defer {
                if didStartAccessing {
                    installUrl.stopAccessingSecurityScopedResource()
                }
            }
            
            do {
                try await installIpaFile(installUrl)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            do {
                // delete ipa if it's in inbox
                var shouldDelete = false
                if let documentsDirectory = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let inboxURL = documentsDirectory.appendingPathComponent("Inbox")
                    shouldDelete = installUrl.deletingLastPathComponent().standardizedFileURL == inboxURL.standardizedFileURL
                }
                if shouldDelete {
                    try fm.removeItem(at: installUrl)
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            return
        }
        
        do {
            let fileManager = FileManager.default
            let destinationURL = fileManager.temporaryDirectory.appendingPathComponent(installUrl.lastPathComponent)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            
            try await downloadHelper.download(url: installUrl, to: destinationURL)
            if downloadHelper.cancelled {
                return
            }
            try await installIpaFile(destinationURL)
            try fileManager.removeItem(at: destinationURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        
    }
    
    func removeApp(app: LCAppModel) {
        DispatchQueue.main.async {
            sharedModel.apps.removeAll { now in
                return app == now
            }
            sharedModel.hiddenApps.removeAll { now in
                return app == now
            }
            
        }
    }
    
    func changeAppVisibility(app: LCAppModel) {
        DispatchQueue.main.async {
            if app.appInfo.isHidden {
                sharedModel.apps.removeAll { now in
                    return app == now
                }
                if !sharedModel.hiddenApps.contains(app) {
                    sharedModel.hiddenApps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .removeObjects(in: app.appInfo.urlSchemes() as! [Any])
            } else {
                sharedModel.hiddenApps.removeAll { now in
                    return app == now
                }
                if !sharedModel.apps.contains(app) {
                    sharedModel.apps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .addObjects(from: app.appInfo.urlSchemes() as! [Any])
            }
            
        }
    }
    
    func launchAppWithBundleId(bundleId : String, container : String?, urlStr: String? = nil, forceJIT: Bool? = nil) async {
        if bundleId == "" {
            return
        }
        var appFound : LCAppModel? = nil
        var isFoundAppLocked = false
        for app in sharedModel.apps {
            if app.appInfo.relativeBundlePath == bundleId {
                appFound = app
                if app.appInfo.isLocked {
                    isFoundAppLocked = true
                }
                break
            }
        }
        if appFound == nil && !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
            for app in sharedModel.hiddenApps {
                if app.appInfo.relativeBundlePath == bundleId {
                    appFound = app
                    isFoundAppLocked = true
                    break
                }
            }
        }
        
        if appFound == nil && bundleId == "builtinSideStore" {
            appFound = LCAppModel(appInfo: BuiltInSideStoreAppInfo.shared, delegate: self)
        }
        if appFound == nil && bundleId == "builtinStikDebug" {
            appFound = LCAppModel(appInfo: BuiltInStikDebugAppInfo.shared, delegate: self)
        }
        
        if isFoundAppLocked && !sharedModel.isHiddenAppUnlocked {
            do {
                let result = try await LCUtils.authenticateUser()
                if !result {
                    return
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
                return
            }
        }
        
        guard let appFound else {
            errorInfo = "lc.appList.appNotFoundError".loc
            errorShow = true
            return
        }

        do {
            try await appFound.runApp(multitask: nil, containerFolderName: container, urlStr: urlStr, forceJIT: forceJIT)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        
    }
    
    func authenticateUser() async {
        do {
            if !(try await LCUtils.authenticateUser()) {
                return
            }
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
    }
    
    func jitLaunch(appName: String, classicMode: UInt) async {
        await jitLaunch(withScript: "", appName: appName, classicMode: classicMode)
    }

    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {
        let defaults = LCUtils.appGroupUserDefault
        let rawEnabler = defaults.object(forKey: "LCJITEnablerType") != nil
            ? defaults.integer(forKey: "LCJITEnablerType")
            : LCEditionInfo.defaultJITEnabler.rawValue
        let externalInstalled = await MainActor.run { LCUtils.isExternalStikDebugInstalled() }
        if let enabler = JITEnablerType(rawValue: rawEnabler),
           LCUtils.shouldUseBuiltInStikJIT(for: enabler, externalStikDebugInstalled: externalInstalled) {
            var failureMessage = ""
            let ok = await LCUtils.askForJIT(withScript: script, appName: appName, classicMode: classicMode) { msg in
                failureMessage = msg
            }
            if !ok {
                UserDefaults.standard.removeObject(forKey: "selected")
                UserDefaults.standard.removeObject(forKey: "selectedContainer")
                await MainActor.run {
                    self.errorInfo = failureMessage.isEmpty ? "内置 StikJIT / StikDebug 启动前检查失败。" : failureMessage
                    self.errorShow = true
                }
            }
            return
        }

        await MainActor.run {
            jitLog = ""
        }
        let enableJITTask = Task {
            
            let _ = await LCUtils.askForJIT(withScript: script, appName: appName, classicMode: classicMode) { newMsg in
                Task { await MainActor.run {
                    self.jitLog += "\(newMsg)\n"
                }}
            }
            guard let _ = JITEnablerType(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCJITEnablerType")) else {
                return
            }
        }
        guard let result = await jitAlert.open(), result else {
            UserDefaults.standard.removeObject(forKey: "selected")
            enableJITTask.cancel()
            return
        }
        LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)

    }
    
    func jitLaunch(withPID pid: Int, withScript script: String? = nil, appName: String) async {
        let defaults = LCUtils.appGroupUserDefault
        let rawEnabler = defaults.object(forKey: "LCJITEnablerType") != nil
            ? defaults.integer(forKey: "LCJITEnablerType")
            : LCEditionInfo.defaultJITEnabler.rawValue
        let externalInstalled = await MainActor.run { LCUtils.isExternalStikDebugInstalled() }
        if let enabler = JITEnablerType(rawValue: rawEnabler),
           LCUtils.shouldUseBuiltInStikJIT(for: enabler, externalStikDebugInstalled: externalInstalled) {
            let hostScheme = LCUtils.appUrlScheme() ?? "livecontainer"
            let docPath = LCPath.docPath.path
            let matchedModel = (sharedModel.apps + sharedModel.hiddenApps).first {
                $0.appInfo.displayName() == appName || $0.appInfo.bundleIdentifier() == appName
            }
            let appForceScript = (matchedModel?.appInfo.info()?["lcForceJITScript"] as? Bool) ?? false
            let forceScript = appForceScript || defaults.bool(forKey: "LCStikJITForceScript")
            var resolvedScript = script ?? ""
            if resolvedScript == "auto" || resolvedScript.isEmpty {
                let bundleDirName = matchedModel?.appInfo.bundlePath().map {
                    URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent
                } ?? ""
                let candidates = [
                    appName,
                    bundleDirName,
                    matchedModel?.appInfo.bundleIdentifier() ?? "",
                    (matchedModel?.appInfo.info()?["CFBundleName"] as? String) ?? "",
                    (matchedModel?.appInfo.info()?["CFBundleExecutable"] as? String) ?? "",
                ]
                var autoMatched = ""
                for cand in candidates where !cand.isEmpty {
                    let s = NSExtension.autoStikDebugScript(forAppName: cand) ?? ""
                    if !s.isEmpty {
                        autoMatched = s
                        break
                    }
                }
                if autoMatched.isEmpty && enabler != .StikJITHeadless && NSExtension.isTXMDevice() {
                    autoMatched = "/Frameworks/StikJIT.framework/universal.js"
                }
                resolvedScript = autoMatched
            }
            let finalScript = resolvedScript
            let errText: String? = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let err = NSExtension.spawnStikJIT(
                        withHostURLScheme: hostScheme,
                        docPath: docPath,
                        script: finalScript,
                        forceScript: forceScript,
                        targetPID: pid_t(pid)
                    )
                    continuation.resume(returning: err)
                }
            }
            if let errText, !errText.isEmpty {
                await MainActor.run {
                    self.errorInfo = errText
                    self.errorShow = true
                }
            }
            return
        }

        await MainActor.run {
            let normalizedExternalScript = LCPerformanceOptimizer.externalJITScriptData(from: script)
            let encodedData = normalizedExternalScript?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
                
            
            if let jitEnabler = JITEnablerType(rawValue: rawEnabler) {
                if jitEnabler == .StosDebug || jitEnabler == .StosDebugLC {
                    let encoded = encodedData.map { "&script=\($0)" } ?? ""
                    if jitEnabler == .StosDebugLC {
                        if let app = sharedModel.apps.first(where: { app in
                            return app.appInfo.urlSchemes().contains("stosdebug") &&
                            (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                        }) {
                            if var url = URL(string: "stosdebug://enableJIT?bundleId=\(Bundle.main.bundleIdentifier!)&appName=\(appName)&pid=\(pid)&relaunchApp=false& forcePID=true\(encoded)") {
                                Task { await openWebView(urlString: url.absoluteString) }
                            }
                        } else {
                            errorInfo = "StosDebug is not found. Please install it first and switch it to shared app."
                            errorShow = true
                            return
                        }
                    } else {
                        if var url = URL(string: "stosdebug://enableJIT?bundleId=\(Bundle.main.bundleIdentifier!)&appName=\(appName)&pid=\(pid)&forcePID=true\(encoded)") {
                            UIApplication.shared.open(url)
                        }
                    }
                    return
                }
                
                let encoded = encodedData.map { "&script-data=\($0)" } ?? ""
                if let url = URL(string: "stikjit://enable-jit?bundle-id=\(Bundle.main.bundleIdentifier!)&pid=\(pid)\(encoded)") {
                    if jitEnabler == .StikJITLC {
                        if let app = sharedModel.apps.first(where: { app in
                            return app.appInfo.urlSchemes().contains("stikjit") &&
                            (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                        }) {
                            Task { await openWebView(urlString: url.absoluteString) }
                        } else {
                            errorInfo = "StikDebug is not found. Please install it first and switch it to shared app."
                            errorShow = true
                            return
                        }
                    } else {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }

    func showRunWhenMultitaskAlert() async -> Bool? {
        return await runWhenMultitaskAlert.open()
    }
    
    func installMdm(data: Data) {
        safariViewURL = URL(string:"data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())")!
        safariViewOpened = true
    }
    
    func openNavigationView(view: AnyView) {
        navigateTo = view
        isNavigationActive = true
    }
    
    func promptForGeneratedIconStyle() async -> GeneratedIconStyle? {
        if #available(iOS 18.0, *) {
            return await generatedIconStyleSelector.open()
        } else {
            return .Light
        }
        
    }
    
    func closeNavigationView() {
        isNavigationActive = false
        navigateTo = nil
    }
    
    func copyError() {
        UIPasteboard.general.string = errorInfo
    }
    
    func handleURL(url : URL) {
        if url.isFileURL {
            Task { await installFromUrl(urlStr: url.absoluteString) }
            return
        }
        
        if url.scheme == "sidestore" && UserDefaults.sideStoreExist() {
            UserDefaults.standard.setValue(url.absoluteString, forKey: "launchAppUrlScheme")
            LCUtils.openSideStore(delegate: self)
            return
        }

        let incomingScheme = url.scheme?.lowercased() ?? ""
        if (incomingScheme == "stikdebug" || incomingScheme == "stikjit") && UserDefaults.stikDebugExist() {
            LCUtils.openStikDebug(delegate: self, multitask: false, urlStr: url.absoluteString)
            return
        }
        
        if url.host == "open-web-page" || url.host == "open-url" {
            if let urlComponent = URLComponents(url: url, resolvingAgainstBaseURL: false), let queryItem = urlComponent.queryItems?.first {
                if queryItem.value?.isEmpty ?? true {
                    return
                }
                
                if let decodedData = Data(base64Encoded: queryItem.value ?? ""),
                   let decodedUrl = String(data: decodedData, encoding: .utf8) {
                    Task { await openWebView(urlString: decodedUrl) }
                }
            }
        } else if url.host == "livecontainer-launch" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var bundleId : String? = nil
                var containerName : String? = nil
                var forceJIT: Bool? = nil
                var urlStr: String? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "bundle-name", let bundleId1 = queryItem.value {
                        bundleId = bundleId1
                    } else if queryItem.name == "container-folder-name", let containerName1 = queryItem.value {
                        containerName = containerName1
                    } else if queryItem.name == "jit", let forceJIT1 = queryItem.value {
                        if forceJIT1 == "true" {
                            forceJIT = true
                        } else if forceJIT1 == "false" {
                            forceJIT = false
                        }
                    } else if queryItem.name == "open-url" {
                        if let decodedData = Data(base64Encoded: queryItem.value ?? ""),
                           let decodedUrl = String(data: decodedData, encoding: .utf8) {
                            urlStr = decodedUrl
                        }
                    }
                }
                if let bundleId, bundleId != "ui"{
                    Task { await launchAppWithBundleId(bundleId: bundleId, container: containerName, urlStr: urlStr, forceJIT: forceJIT) }
                }
            }
        } else if url.host == "install" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var installUrl : String? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "url", let installUrl1 = queryItem.value {
                        installUrl = installUrl1
                    }
                }
                if let installUrl {
                    Task { await installFromUrl(urlStr: installUrl) }
                }
            }
        }
    }
    
}

extension View {
    func apply<V: View>(@ViewBuilder _ block: (Self) -> V) -> V { block(self) }
}
