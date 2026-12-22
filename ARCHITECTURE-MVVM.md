# LiveContainer MVVM 分层约定（止血版）

依赖单向：View → ViewModel（编排）→ Model。内部改实现不改接口契约；
契约变更先改本文件与契约定义，再改实现与调用方。

## 层与落点

- View：`LiveContainerSwiftUI/Views/`，只渲染 + 发意图。`@State` 只留纯界面状态；
  禁止直连 UserDefaults 业务 key 字面量、禁止新增 `DataManager.shared` 直摸点。
- ViewModel/编排：`LiveContainerSwiftUI/Features/<功能>/`。当前 AppList 的安装编排在
  `Features/AppList/LCAppListView+Install.swift`（extension 形态，签名/状态存储/delegate
  与原 View 一致）；插件布局 hack 与苹果桌面网格已物理隔离到同目录独立文件。
  后续抽 `AppInstallService`/`JITLaunchService` 时以 extension 边界为界，UI continuation
  改闭包注入，服务不持有 View 状态。
- Model：`LiveContainerSwiftUI/Models/` + ObjC 客体侧。领域模型与系统适配，不 import
  SwiftUI 视图类型，不持有界面状态。
- Foundation 契约：`LiveContainerSwiftUI/Utilities/LCKeys.swift` 是 UserDefaults key 与
  通知名的单一登记处，值与历史字面量逐字一致。新增 key/通知先登记再使用；
  ObjC 侧与扩展 target 的 key 尚未收口，收口时不得改值。

## 红线

1. 新功能禁止再往 `LCUltimateCore.swift` / `Shared.swift` 塞状态与逻辑。
2. 新状态进功能 ViewModel 并注入；`SharedModel` 字段只减不增，拆分顺序：
   导航 → 运行时回调 → apps 列表。
3. 禁止新增 `DataManager.shared` 直摸点；存量直摸随改随收。
4. App 页保持干净：布局/美化/JIT 控制只在设置里，开关放插件自己设置内；
   删条目真删不隐藏。
5. 签名/续签/minimuxer 核心与 fork 独有补丁（wifi-utun/dualstack 等）不随分层重构改动。

## 只改一层判定

改主题/布局只动 Views；改安装/JIT 流程只动 Features 编排或 Services；
改客体启动参数只动 Model + LCKeys 契约。一次改动同时碰 View 与 SharedModel，
说明状态放错层，先搬状态再改功能。
