import SwiftUI
import Security

// MARK: - Keychain
enum Keychain {
    static func save(_ value: String, key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load(key: String) -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - MCP client (Streamable HTTP)
struct MCPResult {
    var text: String = ""
    var image: UIImage? = nil
}

final class MCPClient {
    var endpoint: String
    var token: String
    private var sessionId: String?
    private var seq = 0
    private var initialized = false

    init(endpoint: String, token: String) {
        self.endpoint = endpoint
        self.token = token
    }

    private func post(body: [String: Any]) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: endpoint) else { throw NSError(domain: "DSH", code: 1, userInfo: [NSLocalizedDescriptionKey: "地址无效"]) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("2025-06-18", forHTTPHeaderField: "MCP-Protocol-Version")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let s = sessionId { req.setValue(s, forHTTPHeaderField: "Mcp-Session-Id") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw NSError(domain: "DSH", code: 2, userInfo: [NSLocalizedDescriptionKey: "无响应"]) }
        if let s = http.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionId = s }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw NSError(domain: "DSH", code: 401, userInfo: [NSLocalizedDescriptionKey: "token 不对（HTTP \(http.statusCode)）"])
        }
        if http.statusCode >= 400 {
            throw NSError(domain: "DSH", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        return (data, http)
    }

    private func rpc(method: String, params: [String: Any]) async throws -> [String: Any] {
        seq += 1
        let id = seq
        let (data, _) = try await post(body: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        // Accept plain JSON or SSE (data: lines)
        let text = String(decoding: data, as: UTF8.self)
        var payloads: [String] = [text]
        if text.contains("data:") {
            payloads = text.split(separator: "\n").compactMap {
                $0.hasPrefix("data:") ? String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) : nil
            }
        }
        for p in payloads {
            guard let d = p.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  (obj["id"] as? Int) == id else { continue }
            if let err = obj["error"] as? [String: Any] {
                throw NSError(domain: "DSH", code: 3, userInfo: [NSLocalizedDescriptionKey: (err["message"] as? String) ?? "MCP 错误"])
            }
            return (obj["result"] as? [String: Any]) ?? [:]
        }
        throw NSError(domain: "DSH", code: 4, userInfo: [NSLocalizedDescriptionKey: "响应解析失败"])
    }

    private func ensureInit() async throws {
        if initialized { return }
        _ = try await rpc(method: "initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "DSH-iOS", "version": "1.0"]
        ])
        _ = try? await post(body: ["jsonrpc": "2.0", "method": "notifications/initialized", "params": [String: Any]()])
        initialized = true
    }

    func call(tool: String, arguments: [String: Any] = [:]) async throws -> MCPResult {
        try await ensureInit()
        let result = try await rpc(method: "tools/call", params: ["name": tool, "arguments": arguments])
        var out = MCPResult()
        if let content = result["content"] as? [[String: Any]] {
            for item in content {
                if (item["type"] as? String) == "text", let t = item["text"] as? String {
                    out.text += t
                } else if (item["type"] as? String) == "image",
                          let b64 = item["data"] as? String,
                          let d = Data(base64Encoded: b64) {
                    out.image = UIImage(data: d)
                }
            }
        }
        if out.text.isEmpty, let sc = result["structuredContent"] {
            if let d = try? JSONSerialization.data(withJSONObject: sc, options: [.prettyPrinted]) {
                out.text = String(decoding: d, as: UTF8.self)
            }
        }
        if (result["isError"] as? Bool) == true, out.text.isEmpty { out.text = "工具返回错误" }
        return out
    }
}

// MARK: - View model
struct ChatLine: Identifiable {
    let id = UUID()
    var kind: Kind
    var text: String
    var image: UIImage? = nil
    enum Kind { case user, tool, info, error }
}

@MainActor
final class Model: ObservableObject {
    @Published var endpoint: String = UserDefaults.standard.string(forKey: "endpoint") ?? "https://li-mattew.tailc5b102.ts.net/mcp"
    @Published var token: String = Keychain.load(key: "dsh-token")
    @Published var lines: [ChatLine] = []
    @Published var busy = false
    @Published var status = "未连接"
    @Published var showSettings = false

    private func client() -> MCPClient { MCPClient(endpoint: endpoint, token: token) }

    func saveSettings() {
        UserDefaults.standard.set(endpoint, forKey: "endpoint")
        Keychain.save(token, key: "dsh-token")
    }

    private func run(_ label: String, _ work: @escaping (MCPClient) async throws -> MCPResult) {
        guard !busy else { return }
        busy = true
        lines.append(ChatLine(kind: .tool, text: "正在\(label)…"))
        let idx = lines.count - 1
        Task {
            do {
                let r = try await work(client())
                lines[idx] = ChatLine(kind: .tool, text: r.text.isEmpty ? "\(label)完成 ✓" : r.text, image: r.image)
                status = "已连接 ✓"
            } catch {
                lines[idx] = ChatLine(kind: .error, text: "\(label)失败：\(error.localizedDescription)")
                status = "连接失败"
            }
            busy = false
        }
    }

    func checkConnection() {
        run("检测连接") { try await $0.call(tool: "desktop_info") }
    }
    func screenshot() {
        run("截图") { try await $0.call(tool: "desktop_screenshot", arguments: ["maxWidth": 1200]) }
    }
    func windows() {
        run("看窗口") { try await $0.call(tool: "desktop_list_windows") }
    }
    func sendCommand(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lines.append(ChatLine(kind: .user, text: t))
        run("发指令") { c in
            _ = try await c.call(tool: "desktop_type", arguments: ["text": t])
            return try await c.call(tool: "desktop_key", arguments: ["keys": "{ENTER}"])
        }
    }
}

// MARK: - UI (仿 DSH 网页版：深紫黑 + 左侧栏抽屉)
let bgColor = Color(red: 0.07, green: 0.05, blue: 0.12)
let panelColor = Color(red: 0.13, green: 0.10, blue: 0.20)
let accentColor = Color(red: 0.55, green: 0.45, blue: 1.0)

struct ContentView: View {
    @StateObject var model = Model()
    @State var input = ""
    @State var showDrawer = false

    var body: some View {
        ZStack(alignment: .leading) {
            bgColor.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                Divider().background(Color.white.opacity(0.1))
                chatList
                inputBar
            }
            if showDrawer {
                Color.black.opacity(0.5).ignoresSafeArea()
                    .onTapGesture { withAnimation { showDrawer = false } }
                drawer
                    .transition(.move(edge: .leading))
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showSettings) { settingsView }
    }

    var header: some View {
        HStack {
            Button { withAnimation { showDrawer = true } } label: {
                Image(systemName: "line.3.horizontal").foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("DSH 连接台").font(.headline).foregroundColor(.white)
                Text(model.status).font(.caption).foregroundColor(.gray)
            }
            Spacer()
            Button { model.checkConnection() } label: {
                Image(systemName: "arrow.clockwise").foregroundColor(accentColor)
            }.disabled(model.busy)
        }
        .padding()
    }

    var chatList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.lines.isEmpty {
                        Text("点左上角菜单检测连接，或在下方发指令进 DSH。\n前提：电脑开着、Tailscale 连着、桥接服务在跑。")
                            .foregroundColor(.gray).font(.subheadline).padding(.top, 40)
                    }
                    ForEach(model.lines) { line in
                        lineView(line).id(line.id)
                    }
                }
                .padding()
            }
            .onChange(of: model.lines.count) { _ in
                if let last = model.lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }

    @ViewBuilder func lineView(_ line: ChatLine) -> some View {
        switch line.kind {
        case .user:
            HStack {
                Spacer()
                Text(line.text).foregroundColor(.white)
                    .padding(10).background(accentColor.opacity(0.35))
                    .cornerRadius(14)
            }
        case .error:
            Text(line.text).foregroundColor(.red).font(.subheadline)
        default:
            VStack(alignment: .leading, spacing: 8) {
                Text(line.text).foregroundColor(.white.opacity(0.9)).font(.subheadline)
                    .textSelection(.enabled)
                if let img = line.image {
                    Image(uiImage: img).resizable().scaledToFit().cornerRadius(10)
                }
            }
            .padding(10).background(panelColor).cornerRadius(14)
        }
    }

    var inputBar: some View {
        HStack(spacing: 8) {
            TextField("发送消息或创建任务，/ 调用指令", text: $input, axis: .vertical)
                .foregroundColor(.white)
                .padding(10).background(panelColor).cornerRadius(20)
                .lineLimit(1...4)
            Button {
                let t = input; input = ""
                if t.hasPrefix("/检测") { model.checkConnection() }
                else if t.hasPrefix("/截图") { model.screenshot() }
                else if t.hasPrefix("/窗口") { model.windows() }
                else { model.sendCommand(t) }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title).foregroundColor(accentColor)
            }.disabled(model.busy || input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding()
    }

    var drawer: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "bolt.fill").foregroundColor(accentColor)
                Text("deepseek").font(.title3.bold()).foregroundColor(.white)
                Text("HARNESS").font(.caption).foregroundColor(.gray)
            }
            Button {
                model.lines.removeAll(); withAnimation { showDrawer = false }
            } label: {
                Label("新会话", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity).padding(10)
                    .background(panelColor).cornerRadius(12).foregroundColor(.white)
            }
            Group {
                drawerItem("检测连接", "antenna.radiowaves.left.and.right") { model.checkConnection() }
                drawerItem("看 DSH 截图", "camera") { model.screenshot() }
                drawerItem("窗口列表", "macwindow") { model.windows() }
                drawerItem("连接设置", "gearshape") { model.showSettings = true }
            }
            Spacer()
            Text(model.status).font(.caption).foregroundColor(.gray)
            Text(model.endpoint).font(.caption2).foregroundColor(.gray).lineLimit(2)
        }
        .padding()
        .frame(width: 260)
        .background(Color(red: 0.10, green: 0.08, blue: 0.16).ignoresSafeArea())
    }

    func drawerItem(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button {
            withAnimation { showDrawer = false }
            action()
        } label: {
            Label(title, systemImage: icon).foregroundColor(.white.opacity(0.9))
        }
    }

    var settingsView: some View {
        NavigationView {
            Form {
                Section("尾网地址") {
                    TextField("https://…/mcp", text: $model.endpoint)
                        .autocapitalization(.none).disableAutocorrection(true)
                        .keyboardType(.URL)
                }
                Section("Token（存 Keychain）") {
                    SecureField("Bearer token", text: $model.token)
                        .autocapitalization(.none).disableAutocorrection(true)
                }
                Section {
                    Button("保存并检测连接") {
                        model.saveSettings()
                        model.showSettings = false
                        model.checkConnection()
                    }
                }
            }
            .navigationTitle("连接设置")
        }
        .preferredColorScheme(.dark)
    }
}

@main
struct DSHApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
