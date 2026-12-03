import Foundation
import Network

/// 轻量 MQTT 3.1.1 客户端（仅 QoS 0），基于 Network.framework，零第三方依赖。
/// 为 #02-5 显示器接入 Home Assistant 设计：局域网单 broker、明文 TCP、
/// 自动重连（指数退避至多 60s）、keepalive 心跳。
///
/// 不实现 QoS 1/2、TLS、通配符解析——HA 桥只需要「发布状态 + 订阅命令」，
/// 功能越少越不容易出问题；后续需要 TLS 时在 NWConnection 的 TLS 选项上扩展。
final class MQTTClient {
    enum State: String {
        case disconnected = "未连接"
        case connecting = "连接中"
        case connected = "已连接"
    }

    /// 收到 PUBLISH（QoS 0）。回调在内部串行队列触发，耗时操作请自行异步。
    var onMessage: ((_ topic: String, _ payload: Data) -> Void)?
    /// 连接状态变化（含 CONNACK 成功、断线）。
    var onStateChange: ((State) -> Void)?

    private(set) var state: State = .disconnected

    private let queue = DispatchQueue(label: "com.example.mactoolkit.ha.mqtt", qos: .utility)
    private var connection: NWConnection?
    /// TCP 流式缓冲：MQTT 包可能被拆包/粘包，先攒够再解析。
    private var buffer = Data()

    private let host: String
    private let port: UInt16
    private let clientID: String
    private let username: String?
    private let password: String?
    private let keepalive: UInt16

    /// 断线后要恢复的订阅（MQTT clean session 不保会话，重连后需重发 SUBSCRIBE）。
    private var subscriptions: [String] = []
    private var pingTimer: DispatchSourceTimer?
    private var reconnectTimer: DispatchSourceTimer?
    private var backoff: TimeInterval = 1
    private var intentionalStop = false

    init(host: String, port: UInt16, clientID: String,
         username: String? = nil, password: String? = nil, keepalive: UInt16 = 30) {
        self.host = host
        self.port = port
        self.clientID = clientID
        self.username = username
        self.password = password
        self.keepalive = keepalive
    }

    /// 设置订阅列表（connect 前调用；重连时自动重发）。
    func setSubscriptions(_ topics: [String]) {
        queue.async { [weak self] in self?.subscriptions = topics }
    }

    func connect() {
        queue.async { [weak self] in self?.connectLocked() }
    }

    /// 主动断开：不再自动重连。
    func disconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.intentionalStop = true
            self.stopTimersLocked()
            if self.state == .connected, let conn = self.connection {
                conn.send(content: Data([0xE0, 0x00]), completion: .contentProcessed { _ in }) // DISCONNECT
            }
            self.connection?.cancel()
            self.connection = nil
            self.setStateLocked(.disconnected)
        }
    }

    /// 发布（QoS 0）。retain 由调用方按语义决定：Discovery 配置与状态用 true，事件用 false。
    func publish(topic: String, payload: String, retain: Bool = false) {
        publish(topic: topic, payload: Data(payload.utf8), retain: retain)
    }

    func publish(topic: String, payload: Data, retain: Bool = false) {
        queue.async { [weak self] in
            guard let self, self.state == .connected else { return }
            var body = encodeString(topic)
            body.append(contentsOf: payload)   // QoS 0 无报文 ID
            let flag: UInt8 = 0x30 | (retain ? 0x01 : 0x00)
            self.sendRawLocked(Data([flag]) + encodeRemainingLength(body.count) + body)
        }
    }

    func subscribe(topic: String) {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.subscriptions.contains(topic) { self.subscriptions.append(topic) }
            guard self.state == .connected else { return }
            self.sendSubscribeLocked(topic)
        }
    }

    // MARK: - 内部：连接

    private func connectLocked() {
        intentionalStop = false
        setStateLocked(.connecting)
        Diag.log("MQTT 正在连接 \(host):\(port)")
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port) ?? 1883,
                                using: .tcp)
        connection = conn
        conn.stateUpdateHandler = { [weak self] newState in
            guard let self else { return }
            self.queue.async {
                switch newState {
                case .ready:
                    Diag.log("MQTT TCP 已连接 \(self.host):\(self.port)，发送 CONNECT")
                    self.backoff = 1
                    self.sendConnectPacketLocked()
                case .failed(let error):
                    Diag.log("MQTT 连接失败 \(self.host):\(self.port) — \(error.localizedDescription)")
                    self.handleLinkDownLocked()
                case .cancelled:
                    Diag.log("MQTT 连接被取消 \(self.host):\(self.port)")
                    self.handleLinkDownLocked()
                case .waiting(let reason):
                    Diag.log("MQTT 等待网络 \(self.host):\(self.port) — \(reason.localizedDescription)")
                case .preparing:
                    Diag.log("MQTT 正在解析/建立连接 \(self.host):\(self.port)")
                default:
                    break
                }
            }
        }
        conn.start(queue: queue)
        receiveLoopLocked(conn)
    }

    private func handleLinkDownLocked() {
        connection?.cancel()
        connection = nil
        stopTimersLocked()
        if intentionalStop {
            setStateLocked(.disconnected)
            return
        }
        setStateLocked(.disconnected)
        // 指数退避重连：1s → 2s → 4s → … 封顶 60s。成功 CONNACK 时归 1。
        let delay = backoff
        backoff = min(60, backoff * 2)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in self?.connectLocked() }
        reconnectTimer = timer
        timer.resume()
    }

    /// 收到 CONNACK 且成功：起心跳、恢复订阅，交给子类/回调做其余握手。
    private func handleConnackLocked(_ returnCode: UInt8) {
        guard returnCode == 0 else {
            // 认证失败等永久错误也走重连（broker 配置修好后能自动恢复）。
            Diag.log("MQTT CONNACK 拒绝 code=\(returnCode)（用户名/密码或 broker 配置问题）")
            handleLinkDownLocked()
            return
        }
        Diag.log("MQTT CONNACK 成功，已上线")
        setStateLocked(.connected)
        startPingTimerLocked()
        for topic in subscriptions { sendSubscribeLocked(topic) }
    }

    private func setStateLocked(_ s: State) {
        guard state != s else { return }
        state = s
        onStateChange?(s)
    }

    // MARK: - 内部：收发

    private func receiveLoopLocked(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                guard self.connection === conn else { return }   // 旧连接的迟到回调
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.parseBufferLocked()
                    self.receiveLoopLocked(conn)
                } else if let error {
                    Diag.log("MQTT 接收中断 \(self.host):\(self.port) — \(error.localizedDescription)")
                    self.handleLinkDownLocked()
                } else if isComplete {
                    Diag.log("MQTT 连接远端关闭 \(self.host):\(self.port)")
                    self.handleLinkDownLocked()
                } else {
                    self.receiveLoopLocked(conn)
                }
            }
        }
    }

    private func sendRawLocked(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendConnectPacketLocked() {
        var body = encodeString("MQTT")          // 协议名
        body.append(0x04)                        // 协议级别 3.1.1
        var flags: UInt8 = 0x02                  // clean session
        if username != nil { flags |= 0x80 }
        if password != nil { flags |= 0x40 }
        body.append(flags)
        body.append(UInt8(keepalive >> 8))
        body.append(UInt8(keepalive & 0xFF))
        body.append(contentsOf: encodeString(clientID))
        if let username { body.append(contentsOf: encodeString(username)) }
        if let password { body.append(contentsOf: encodeString(password)) }
        sendRawLocked(Data([0x10]) + encodeRemainingLength(body.count) + body)
    }

    private func sendSubscribeLocked(_ topic: String) {
        var body = Data([0x00, 0x01])            // 报文 ID（恒 1，QoS0 场景下无重发需求）
        body.append(contentsOf: encodeString(topic))
        body.append(0x00)                        // 最大 QoS 0
        sendRawLocked(Data([0x82]) + encodeRemainingLength(body.count) + body)
    }

    private func startPingTimerLocked() {
        stopPingLocked()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = max(5, TimeInterval(keepalive) / 2)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self, self.state == .connected else { return }
            self.sendRawLocked(Data([0xC0, 0x00]))   // PINGREQ
        }
        pingTimer = timer
        timer.resume()
    }

    private func stopTimersLocked() {
        stopPingLocked()
        reconnectTimer?.cancel()
        reconnectTimer = nil
    }

    private func stopPingLocked() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    // MARK: - 内部：解析

    private func parseBufferLocked() {
        while true {
            guard buffer.count >= 2 else { return }
            // 变长剩余长度：最多 4 字节
            var multiplier = 1
            var length = 0
            var index = 1
            var ok = false
            while index < buffer.count, index <= 4 {
                let byte = buffer[index]
                length += Int(byte & 0x7F) * multiplier
                multiplier *= 128
                index += 1
                if byte & 0x80 == 0 { ok = true; break }
            }
            guard ok else {
                if buffer.count > 5 { buffer.removeAll() }   // 非法长度头，清缓冲防死循环
                return
            }
            guard buffer.count >= index + length else { return }   // 包未收全
            let body = buffer.subdata(in: index..<(index + length))
            let type = buffer[0] & 0xF0
            buffer.removeSubrange(0..<(index + length))

            switch type {
            case 0x20:                                   // CONNACK
                handleConnackLocked(body.count > 1 ? body[1] : 1)
            case 0x30:                                   // PUBLISH
                handlePublishLocked(body)
            case 0x90, 0xD0:                             // SUBACK / PINGRESP
                break
            default:
                break
            }
        }
    }

    /// PUBLISH 主体：2 字节主题长度 + 主题 +（QoS>0 时 2 字节报文 ID，本客户端只用 QoS 0，
    /// 但 broker 若以 QoS 1 下发也要跳过报文 ID 才能取到负载）+ 负载。
    private func handlePublishLocked(_ body: Data) {
        guard body.count >= 2 else { return }
        let qos = Int((body[0] >> 1) & 0x03)
        let topicLen = Int(body[0]) << 8 | Int(body[1])
        guard body.count >= 2 + topicLen else { return }
        let topic = String(data: body.subdata(in: 2..<(2 + topicLen)), encoding: .utf8) ?? ""
        var offset = 2 + topicLen
        if qos > 0 { offset += 2 }                       // 跳过报文 ID
        guard offset <= body.count else { return }
        let payload = body.subdata(in: offset..<body.count)
        onMessage?(topic, payload)
    }

    // MARK: - 编码工具

    private func encodeString(_ s: String) -> Data {
        let d = Data(s.utf8)
        var out = Data([UInt8(d.count >> 8), UInt8(d.count & 0xFF)])
        out.append(d)
        return out
    }

    private func encodeRemainingLength(_ n: Int) -> Data {
        var v = n
        var out = Data()
        repeat {
            var byte = UInt8(v % 128)
            v /= 128
            if v > 0 { byte |= 0x80 }
            out.append(byte)
        } while v > 0
        return out
    }
}
