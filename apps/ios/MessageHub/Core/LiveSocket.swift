import Foundation

/// The hub's live feed (/api/live): one JSON event per message. Reconnects with backoff (1 s doubling to 30 s) while
/// the app is in front; iOS closes sockets in the background, so the app reconnects and catches up when it returns.
@MainActor
final class LiveSocket {
    var onEvent: (([String: Any]) -> Void)?
    var onState: ((Bool) -> Void)?
    /// The hub closed with 4401: the session is gone.
    var onUnauthorized: (() -> Void)?

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var backoff: TimeInterval = 1
    private var reconnect: Task<Void, Never>?
    private var wanted = false
    private var generation = 0
    private(set) var connected = false

    func start(client: HubClient) {
        wanted = true
        guard task == nil, let r = client.liveRequest() else { return }
        generation += 1
        let gen = generation
        let s = URLSession(configuration: .default)
        session = s
        let t = s.webSocketTask(with: r)
        task = t
        t.resume()
        receive(t, gen: gen, client: client)
        // The socket says nothing until the first event; a ping proves the connection is up.
        t.sendPing { [weak self] err in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                if err == nil { self.setConnected(true) }
            }
        }
    }

    func stop() {
        wanted = false
        reconnect?.cancel()
        reconnect = nil
        teardown()
    }

    private func teardown() {
        generation += 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        setConnected(false)
    }

    private func setConnected(_ c: Bool) {
        guard c != connected else { return }
        connected = c
        if c { backoff = 1 }
        onState?(c)
    }

    func send(_ obj: [String: Any]) {
        guard connected, let task, let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) else { return }
        task.send(.string(s)) { _ in }
    }

    private func receive(_ t: URLSessionWebSocketTask, gen: Int, client: HubClient) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                switch result {
                case .success(let msg):
                    self.setConnected(true)
                    let text: String?
                    switch msg {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let text, let d = text.data(using: .utf8), let ev = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        self.onEvent?(ev)
                    }
                    self.receive(t, gen: gen, client: client)
                case .failure:
                    let code = t.closeCode.rawValue
                    self.teardown()
                    if code == 4401 { self.onUnauthorized?(); return }
                    self.scheduleReconnect(client: client)
                }
            }
        }
    }

    private func scheduleReconnect(client: HubClient) {
        guard wanted else { return }
        let delay = backoff
        backoff = min(backoff * 2, 30)
        reconnect?.cancel()
        reconnect = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.wanted else { return }
            self.start(client: client)
        }
    }
}
