import AppKit
import Foundation
import Network
import Observation

/// Keeps one streaming connection open per server, covering all of that
/// server's subscribed topics, and reconnects when anything goes wrong.
@Observable
final class ConnectionManager {
    enum Status: Equatable {
        case connecting
        case connected
        case failed(String)
    }

    struct Subscription: Equatable {
        var base: URL
        var topics: [String]
        var authorization: String?
    }

    private(set) var status: [Server.ID: Status] = [:]

    #if DEBUG
    /// Lets the App Store screenshot renderer show servers as connected.
    func overrideStatus(_ status: [Server.ID: Status]) { self.status = status }
    #endif

    /// Called for every `message` event.
    @ObservationIgnored var onMessage: ((Server.ID, NtfyMessage) -> Void)?
    /// Unix time to resume from (inclusive), so a reconnect catches up on
    /// anything missed. Nil means "only new messages".
    @ObservationIgnored var sinceProvider: ((Server.ID) -> Int?)?

    @ObservationIgnored private var running: [Server.ID: (subscription: Subscription, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var networkUp = true
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var activity: NSObjectProtocol?

    /// ntfy sends a keepalive every ~45s, so 90s of silence means a dead connection.
    static let idleTimeout: TimeInterval = 90

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = Self.idleTimeout
        configuration.timeoutIntervalForResource = 60 * 60 * 24 * 365
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    /// Starts, restarts or stops connections so they match `desired`.
    func update(_ desired: [Server.ID: Subscription]) {
        for (id, entry) in running where desired[id] != entry.subscription {
            entry.task.cancel()
            running[id] = nil
            status[id] = nil
        }
        for (id, subscription) in desired where running[id] == nil {
            start(id, subscription)
        }
    }

    func reconnectAll() {
        let subscriptions = running.mapValues(\.subscription)
        for entry in running.values { entry.task.cancel() }
        running = [:]
        for (id, subscription) in subscriptions { start(id, subscription) }
    }

    /// Reconnects after sleep and when the network comes back, instead of
    /// waiting for the idle timeout to notice the old socket is dead.
    func startMonitoring() {
        // A menu bar app is a prime App Nap candidate; napping delays delivery.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Listening for ntfy messages"
        )

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnectAll() }
        }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            MainActor.assumeIsolated { self?.networkChanged(up: up) }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func networkChanged(up: Bool) {
        defer { networkUp = up }
        if up && !networkUp { reconnectAll() }
    }

    private func start(_ id: Server.ID, _ subscription: Subscription) {
        if status[id] == nil { status[id] = .connecting }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.run(id, subscription)
        }
        running[id] = (subscription, task)
    }

    private func run(_ id: Server.ID, _ subscription: Subscription) async {
        var failures = 0
        while !Task.isCancelled {
            do {
                try await stream(id, subscription)
                failures = 0 // The server closed the stream cleanly; reconnect right away.
            } catch {
                if Task.isCancelled { return }
                failures += 1
                status[id] = .failed(Self.describe(error))
            }
            let delay = failures == 0 ? 1 : min(60, pow(2, Double(failures)))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func stream(_ id: Server.ID, _ subscription: Subscription) async throws {
        let url = NtfyAPI.streamURL(base: subscription.base, topics: subscription.topics, since: sinceProvider?(id))
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.idleTimeout
        if let authorization = subscription.authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }

        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 4096 { break }
            }
            throw NtfyError.http(status: http.statusCode, message: NtfyError.serverMessage(body))
        }

        status[id] = .connected
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let message = try? NtfyMessage.decoder.decode(NtfyMessage.self, from: Data(line.utf8)),
                  message.event == "message"
            else { continue }
            onMessage?(id, message)
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? URLError {
            switch error.code {
            case .timedOut: return "Timed out"
            case .notConnectedToInternet, .networkConnectionLost: return "Offline"
            case .cannotFindHost, .dnsLookupFailed: return "Server not found"
            case .cannotConnectToHost: return "Can't connect to server"
            case .secureConnectionFailed, .serverCertificateUntrusted: return "TLS error"
            default: return error.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
