// MVVM 分层止血: 自 LCAppListView.swift 纯搬移, 签名与行为不变。
import Combine
import SwiftUI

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
