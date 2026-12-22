// MVVM 分层止血: 自 LCAppListView.swift 纯搬移, 签名与行为不变。
import QuartzCore
import SwiftUI

struct LCBuiltInAnimeLauncherView: UIViewControllerRepresentable {
    // zh33: 系统 searchable 已去掉,插件头部搜索框是唯一搜索入口,
    // 不再有 isSearching 过渡/双框问题。
    final class Coordinator {
        var lastToolbarSweep = Date.distantPast // zh29: 全树清扫节流
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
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

    static func fixHeaderPosition(in vc: UIViewController, root: UIView) {
        let safeTop = root.safeAreaInsets.top
        guard safeTop > 0 else { return } // zh33: 头部常驻不隐藏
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
        for v in cachedHeaderViews(in: vc) where !v.isHidden && v.alpha > 0.01 && v.bounds.height > 0 {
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
        // zh29: 原来每次 SwiftUI 更新都排 7 个定时器全树递归找工具栏,
        // 是搜索卡顿主因。工具栏删除方法已被中和、不会复活,清扫节流
        // 到 4 秒一次足够兜底。zh33: 无系统搜索栏,不再有搜索过渡处理,
        // 插件头部常驻,键盘弹出/收回头部与网格位置稳定。
        if Date().timeIntervalSince(context.coordinator.lastToolbarSweep) > 4 {
            context.coordinator.lastToolbarSweep = Date()
            Self.scheduleRemovePluginToolbar(in: uiViewController)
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
