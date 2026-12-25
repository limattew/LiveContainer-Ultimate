//
//  LCLoopbackFreeProbe.swift
//  LiveContainerSwiftUI
//
//  免回环直连真机探针（Model/Service 层，纯诊断，不碰签名/续签/minimuxer 链路）。
//
//  原理出处：zhosix/ldprobe（AGPL-3.0，与本 fork 许可证兼容）
//  https://github.com/zhosix/ldprobe
//  AF_INET6 dual-stack socket + IPV6_V6ONLY=0 + IPV6_BOUND_IF=lo0，
//  目的/源使用 IPv4-mapped IPv6 地址（::ffff:<本地接口 IPv4>），
//  以本地接口（en0 Wi-Fi / bridge100 个人热点）源地址通过 lockdownd 的 peer 检查，
//  不需要回环 VPN。socket 选项顺序与 QueryType 帧格式按 ldprobe PoC 源码实现。
//
//  已知边界（开源证据，2026-12-25）：只证明 lockdownd 62078 未加密 QueryType 握手；
//  RemotePairing 49152 未测（本探针就是来测它）；纯蜂窝无热点预期无可用接口。
//  本文件不读、不显示任何配对文件内容。
//

import Darwin
import Foundation

// MARK: - 结果模型

struct LCLoopbackFreeInterface: Identifiable {
    let name: String
    let ipv4: String
    let flags: UInt32

    var id: String { "\(name)=\(ipv4)" }
    var isUp: Bool { flags & UInt32(IFF_UP) != 0 }
    var isLoopback: Bool { flags & UInt32(IFF_LOOPBACK) != 0 }
    var isPointToPoint: Bool { flags & UInt32(IFF_POINTOPOINT) != 0 }
    var isCellular: Bool { name.hasPrefix("pdp") }
    var isTunnel: Bool { name.hasPrefix("utun") || name.hasPrefix("ipsec") }

    var roleText: String {
        if name == "en0" { return "Wi-Fi" }
        if name.hasPrefix("bridge") { return "个人热点" }
        if isCellular { return "蜂窝" }
        if isTunnel { return "隧道/VPN" }
        if isLoopback { return "回环" }
        return "其他"
    }

    /// ldprobe 方法要求：本地可达、非回环、非 point-to-point 的 IPv4 接口。
    var isCandidate: Bool {
        isUp && !isLoopback && !isPointToPoint && !isCellular && !isTunnel
            && !ipv4.hasPrefix("127.") && ipv4 != "0.0.0.0"
    }
}

struct LCLoopbackFreeAttempt: Identifiable {
    let id = UUID()
    let port: UInt16
    let interfaceName: String
    let variantText: String
    let sourceText: String
    let destinationText: String
    let connected: Bool
    let handshakeText: String
    let elapsedMs: Int
    let failureText: String?

    var succeeded: Bool { connected && failureText == nil }

    var summaryLine: String {
        let state = succeeded ? "✅ 通" : (connected ? "⚠️ 已连通但握手异常" : "❌ 不通")
        var line = "[\(port)] \(interfaceName) \(variantText)：\(state)"
            + " 源=\(sourceText) 目的=\(destinationText) 耗时=\(elapsedMs)ms"
        if !handshakeText.isEmpty {
            line += "\n    握手：\(handshakeText)"
        }
        if let failureText {
            line += "\n    失败：\(failureText)"
        }
        return line
    }
}

struct LCLoopbackFreeProbeReport {
    let interfaces: [LCLoopbackFreeInterface]
    let candidates: [LCLoopbackFreeInterface]
    let attempts: [LCLoopbackFreeAttempt]

    var lockdownOK: Bool { attempts.contains { $0.port == 62078 && $0.succeeded } }
    var remotePairingConnected: Bool { attempts.contains { $0.port == 49152 && $0.connected } }

    func fullText(iosVersion: String) -> String {
        var lines: [String] = []
        lines.append("== LC 免回环直连探针 ==")
        lines.append("iOS \(iosVersion) · \(Self.timeText())")
        lines.append("")
        lines.append("--- IPv4 接口 ---")
        if interfaces.isEmpty {
            lines.append("（未枚举到任何 IPv4 接口）")
        } else {
            for item in interfaces {
                lines.append("\(item.name) [\(item.roleText)] \(item.ipv4)"
                    + "\(item.isCandidate ? " ← 候选" : "")")
            }
        }
        lines.append("")
        if candidates.isEmpty {
            lines.append("无可用本地接口（纯蜂窝无热点时预期如此；连 Wi-Fi 或开个人热点再测）")
            lines.append("")
            lines.append("结论：本次无候选接口，未拨号。")
            return lines.joined(separator: "\n")
        }
        lines.append("--- 拨号结果（62078=lockdownd，49152=RemotePairing）---")
        for attempt in attempts {
            lines.append(attempt.summaryLine)
        }
        lines.append("")
        lines.append("结论：62078 \(lockdownOK ? "通（QueryType 握手成功）" : "不通")；"
            + "49152 \(remotePairingConnected ? "TCP 已连通" : "TCP 不通")。")
        return lines.joined(separator: "\n")
    }

    private static func timeText() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date())
    }
}

// MARK: - 探针服务

enum LCLoopbackFreeProbeService {

    /// 同步执行全部拨号（调用方放后台队列）。每端口每候选接口试两种变体：
    /// A 目的=::ffff:<接口IP>、不绑源；B 目的=::ffff:0.0.0.0、源=::ffff:<接口IP>。
    /// 两种都 IPV6_BOUND_IF=lo0（ldprobe PoC 的两种成功形态）。
    static func run() -> LCLoopbackFreeProbeReport {
        let interfaces = readIPv4Interfaces()
        let candidates = Array(
            interfaces.filter(\.isCandidate)
                .sorted { (rank($0), $0.name) < (rank($1), $1.name) }
                .prefix(3)
        )
        var attempts: [LCLoopbackFreeAttempt] = []
        for port: UInt16 in [62078, 49152] {
            for candidate in candidates {
                attempts.append(dial(port: port, candidate: candidate, bindSource: false))
                attempts.append(dial(port: port, candidate: candidate, bindSource: true))
            }
        }
        return LCLoopbackFreeProbeReport(
            interfaces: interfaces, candidates: candidates, attempts: attempts)
    }

    /// 续签门禁快速判定（zh40）：62078 QueryType 握手通即直连可用。
    /// 同步拨号，调用方放后台队列。
    static func directAvailable() -> Bool {
        run().lockdownOK
    }

    private static func rank(_ item: LCLoopbackFreeInterface) -> Int {
        if item.name == "en0" { return 0 }
        if item.name.hasPrefix("bridge") { return 1 }
        return 2
    }

    // MARK: 接口枚举

    private static func readIPv4Interfaces() -> [LCLoopbackFreeInterface] {
        var result: [LCLoopbackFreeInterface] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return result }
        defer { freeifaddrs(ifap) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let pointer = cursor {
            let entry = pointer.pointee
            cursor = entry.ifa_next
            guard let addr = entry.ifa_addr,
                  Int32(addr.pointee.sa_family) == AF_INET,
                  Int(addr.pointee.sa_len) >= MemoryLayout<sockaddr_in>.size,
                  let sin = copySockaddr(addr, as: sockaddr_in.self)
            else { continue }
            var raw = sin.sin_addr
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &raw, &text, socklen_t(text.count)) != nil else { continue }
            result.append(LCLoopbackFreeInterface(
                name: String(cString: entry.ifa_name),
                ipv4: String(cString: text),
                flags: entry.ifa_flags))
        }
        return result
    }

    /// 安全拷贝可能未对齐的 BSD sockaddr（同 ldprobe PoC 做法）。
    private static func copySockaddr<T>(_ source: UnsafePointer<sockaddr>, as type: T.Type) -> T? {
        let saLen = Int(source.pointee.sa_len)
        guard saLen > 0 else { return nil }
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        memset(value, 0, MemoryLayout<T>.size)
        memcpy(value, source, min(saLen, MemoryLayout<T>.size))
        return value.pointee
    }

    // MARK: 拨号

    private static func dial(
        port: UInt16, candidate: LCLoopbackFreeInterface, bindSource: Bool
    ) -> LCLoopbackFreeAttempt {
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int {
            Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        let destinationIPv4 = bindSource ? "0.0.0.0" : candidate.ipv4
        let variantText = bindSource ? "变体B(绑源)" : "变体A(目的=接口IP)"
        let sourceText = bindSource ? "::ffff:\(candidate.ipv4)" : "（未绑源）"
        let destinationText = "::ffff:\(destinationIPv4):\(port)"

        func fail(connected: Bool, handshake: String = "", reason: String) -> LCLoopbackFreeAttempt {
            LCLoopbackFreeAttempt(
                port: port, interfaceName: candidate.name, variantText: variantText,
                sourceText: sourceText, destinationText: destinationText,
                connected: connected, handshakeText: handshake,
                elapsedMs: elapsed(), failureText: reason)
        }
        func errnoText(_ stage: String, _ err: Int32) -> String {
            "\(stage) errno=\(err) (\(String(cString: strerror(err))))"
        }

        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return fail(connected: false, reason: errnoText("socket", errno)) }
        defer { close(fd) }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe,
                   socklen_t(MemoryLayout<Int32>.size))
        var v6only: Int32 = 0
        setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v6only,
                   socklen_t(MemoryLayout<Int32>.size))
        var lo0Index = if_nametoindex("lo0")
        if lo0Index != 0 {
            setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &lo0Index,
                       socklen_t(MemoryLayout<UInt32>.size))
        }

        if bindSource {
            var source = sockaddr_in6()
            source.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            source.sin6_family = sa_family_t(AF_INET6)
            guard "::ffff:\(candidate.ipv4)".withCString({
                inet_pton(AF_INET6, $0, &source.sin6_addr)
            }) == 1 else {
                return fail(connected: false, reason: "源地址解析失败")
            }
            let rc = withUnsafePointer(to: &source) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
            guard rc == 0 else { return fail(connected: false, reason: errnoText("bind源", errno)) }
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        guard "::ffff:\(destinationIPv4)".withCString({
            inet_pton(AF_INET6, $0, &address.sin6_addr)
        }) == 1 else {
            return fail(connected: false, reason: "目的地址解析失败")
        }
        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        if connectResult != 0 {
            let err = errno
            guard err == EINPROGRESS || err == EWOULDBLOCK else {
                return fail(connected: false, reason: errnoText("connect", err))
            }
            var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let polled = poll(&descriptor, 1, 600)
            if polled == 0 {
                return fail(connected: false, reason: "connect 超时（600ms）")
            }
            if polled < 0 {
                return fail(connected: false, reason: errnoText("connect poll", errno))
            }
            var socketError: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length)
            if socketError != 0 {
                return fail(connected: false, reason: errnoText("connect SO_ERROR", socketError))
            }
        }

        // 已连通。62078 发 QueryType 并读分帧响应；49152 不伪造协议，只尝试读首包。
        if port == 62078 {
            let frame = queryTypeFrame()
            let sent = sendAll(fd, data: frame, timeoutMs: 900)
            guard sent.ok else {
                return fail(connected: true, reason: errnoText("send QueryType", sent.err))
            }
            switch recvFramed(fd, timeoutMs: 900) {
            case .data(let data):
                let body = data.count > 4 ? data.dropFirst(4) : data[...]
                let text = String(data: body, encoding: .utf8) ?? ""
                let matched = text.contains("com.apple.mobile.lockdown")
                let preview = text
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\t", with: " ")
                    .prefix(160)
                let handshake = "收到 \(data.count) 字节，"
                    + (matched ? "含 com.apple.mobile.lockdown" : "未含 lockdown 标识")
                    + "：\(preview)"
                if matched {
                    return LCLoopbackFreeAttempt(
                        port: port, interfaceName: candidate.name, variantText: variantText,
                        sourceText: sourceText, destinationText: destinationText,
                        connected: true, handshakeText: handshake,
                        elapsedMs: elapsed(), failureText: nil)
                }
                return fail(connected: true, handshake: handshake,
                            reason: "响应不含 com.apple.mobile.lockdown")
            case .eof:
                return fail(connected: true, reason: "对端关闭连接，未收到响应")
            case .timeout(let partial):
                return fail(connected: true,
                            reason: "读响应超时（900ms，已收到 \(partial) 字节）")
            case .error(let err):
                return fail(connected: true, reason: errnoText("recv", err))
            }
        } else {
            switch recvFirstPacket(fd, timeoutMs: 700) {
            case .data(let data):
                let hex = data.prefix(32).map { String(format: "%02x", $0) }.joined(separator: " ")
                return LCLoopbackFreeAttempt(
                    port: port, interfaceName: candidate.name, variantText: variantText,
                    sourceText: sourceText, destinationText: destinationText,
                    connected: true,
                    handshakeText: "TCP 已连通，首包 \(data.count) 字节：\(hex)",
                    elapsedMs: elapsed(), failureText: nil)
            case .eof:
                return LCLoopbackFreeAttempt(
                    port: port, interfaceName: candidate.name, variantText: variantText,
                    sourceText: sourceText, destinationText: destinationText,
                    connected: true,
                    handshakeText: "TCP 已连通，对端随即关闭（未发首包）",
                    elapsedMs: elapsed(), failureText: nil)
            case .timeout:
                return LCLoopbackFreeAttempt(
                    port: port, interfaceName: candidate.name, variantText: variantText,
                    sourceText: sourceText, destinationText: destinationText,
                    connected: true,
                    handshakeText: "TCP 已连通，700ms 内无首包（等客户端先说话，属预期可能）",
                    elapsedMs: elapsed(), failureText: nil)
            case .error(let err):
                return fail(connected: true, reason: errnoText("recv首包", err))
            }
        }
    }

    /// lockdownd QueryType 帧：4 字节大端长度 + XML plist（同 ldprobe PoC）。
    private static func queryTypeFrame() -> Data {
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            + "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
            + "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">"
            + "<plist version=\"1.0\"><dict><key>Request</key>"
            + "<string>QueryType</string></dict></plist>"
        let body = Data(xml.utf8)
        var length = UInt32(body.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(body)
        return frame
    }

    private static func sendAll(
        _ fd: Int32, data: Data, timeoutMs: Int32
    ) -> (ok: Bool, err: Int32) {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutMs) / 1000.0
        var offset = 0
        return data.withUnsafeBytes { raw -> (Bool, Int32) in
            guard let base = raw.baseAddress else { return (true, 0) }
            while offset < data.count {
                let written = Darwin.send(fd, base.advanced(by: offset), data.count - offset, 0)
                if written > 0 {
                    offset += written
                    continue
                }
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK {
                    if ProcessInfo.processInfo.systemUptime >= deadline {
                        return (false, ETIMEDOUT)
                    }
                    var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let polled = poll(&descriptor, 1, timeoutMs)
                    if polled <= 0 {
                        return (false, polled == 0 ? ETIMEDOUT : errno)
                    }
                    continue
                }
                return (false, err)
            }
            return (true, 0)
        }
    }

    private enum RecvOutcome {
        case data(Data)
        case eof
        case timeout(partial: Int)
        case error(Int32)
    }

    /// 读 lockdownd 分帧响应（4 字节大端长度 + body），读满一帧即返回。
    private static func recvFramed(_ fd: Int32, timeoutMs: Int32) -> RecvOutcome {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutMs) / 1000.0
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 2048)
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if now >= deadline { return .timeout(partial: collected.count) }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remainingMs = Int32(max(1, Int((deadline - now) * 1000)))
            let polled = poll(&descriptor, 1, remainingMs)
            if polled == 0 { return .timeout(partial: collected.count) }
            if polled < 0 {
                if errno == EINTR { continue }
                return .error(errno)
            }
            let count = recv(fd, &chunk, chunk.count, 0)
            if count > 0 {
                collected.append(contentsOf: chunk[0..<count])
                if collected.count >= 4 {
                    let bodyLength = collected.withUnsafeBytes { raw -> Int in
                        Int(UInt32(bigEndian: raw.loadUnaligned(as: UInt32.self)))
                    }
                    if collected.count >= 4 + max(0, bodyLength) {
                        return .data(collected)
                    }
                }
                if collected.count >= 65_536 { return .data(collected) }
            } else if count == 0 {
                return collected.isEmpty ? .eof : .data(collected)
            } else {
                let err = errno
                if err == EINTR || err == EAGAIN || err == EWOULDBLOCK { continue }
                return .error(err)
            }
        }
    }

    /// 只读首包（49152 用）：有数据/EOF/超时都算「TCP 已连通」的证据。
    private static func recvFirstPacket(_ fd: Int32, timeoutMs: Int32) -> RecvOutcome {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let polled = poll(&descriptor, 1, timeoutMs)
        if polled == 0 { return .timeout(partial: 0) }
        if polled < 0 { return .error(errno) }
        var chunk = [UInt8](repeating: 0, count: 2048)
        let count = recv(fd, &chunk, chunk.count, 0)
        if count > 0 { return .data(Data(chunk[0..<count])) }
        if count == 0 { return .eof }
        let err = errno
        if err == EAGAIN || err == EWOULDBLOCK { return .timeout(partial: 0) }
        return .error(err)
    }
}
