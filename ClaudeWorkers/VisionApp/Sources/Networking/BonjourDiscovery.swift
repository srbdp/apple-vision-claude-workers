import Network
import Foundation
import os
import ClaudeWorkersShared

// MARK: - DiscoveredService

/// Represents a discovered Mac companion service on the local network.
struct DiscoveredService: Identifiable, Sendable {
    let id: UUID = UUID()
    let name: String
    let host: String
    let port: UInt16

    /// WebSocket URL for connecting to this service.
    var webSocketURL: URL? {
        URL(string: "ws://\(host):\(port)/ws")
    }
}

// MARK: - BonjourDiscovery

/// Discovers Mac companion apps on the local network using Bonjour (NWBrowser).
///
/// Searches for services advertising `_claude-workers._tcp` and reports
/// discovered hosts with their connection details.
@Observable
@MainActor
final class BonjourDiscovery {

    // MARK: - Properties

    /// Currently discovered services.
    var discoveredServices: [DiscoveredService] = []

    /// Whether a discovery scan is active.
    var isSearching: Bool = false

    /// Last error encountered during discovery.
    var lastError: String?

    /// The NWBrowser for Bonjour discovery.
    private var browser: NWBrowser?

    /// Queue for browser operations.
    private let browserQueue = DispatchQueue(
        label: "com.claudeworkers.vision.bonjour",
        qos: .userInitiated
    )

    /// Continuation for delivering discoveries.
    private var continuation: AsyncStream<DiscoveredService>.Continuation?

    private static let logger = Logger(
        subsystem: "com.claudeworkers.vision",
        category: "BonjourDiscovery"
    )

    // MARK: - Discovery

    /// Starts searching for Mac companion services on the local network.
    /// - Returns: An async stream of discovered services.
    func startDiscovery() -> AsyncStream<DiscoveredService> {
        stopDiscovery()

        let (stream, continuation) = AsyncStream<DiscoveredService>.makeStream()
        self.continuation = continuation

        let descriptor = NWBrowser.Descriptor.bonjour(
            type: BonjourConstants.serviceType,
            domain: BonjourConstants.serviceDomain
        )

        let parameters = NWParameters()
        parameters.includePeerToPeer = true

        let browser = NWBrowser(for: descriptor, using: parameters)

        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.handleBrowserState(state)
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, changes in
            Task { @MainActor [weak self] in
                self?.handleBrowseResults(results, changes: changes)
            }
        }

        browser.start(queue: browserQueue)
        self.browser = browser
        isSearching = true

        Self.logger.info("Started Bonjour discovery for \(BonjourConstants.serviceType)")

        return stream
    }

    /// Stops the current discovery scan.
    func stopDiscovery() {
        browser?.cancel()
        browser = nil
        isSearching = false
        continuation?.finish()
        continuation = nil

        Self.logger.info("Stopped Bonjour discovery")
    }

    // MARK: - Handlers

    private func handleBrowserState(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            Self.logger.info("Bonjour browser ready")
        case .failed(let error):
            Self.logger.error("Bonjour browser failed: \(error.localizedDescription)")
            lastError = "Discovery failed: \(error.localizedDescription)"
            isSearching = false
        case .cancelled:
            Self.logger.info("Bonjour browser cancelled")
            isSearching = false
        default:
            break
        }
    }

    private func handleBrowseResults(
        _ results: Set<NWBrowser.Result>,
        changes: Set<NWBrowser.Result.Change>
    ) {
        for change in changes {
            switch change {
            case .added(let result):
                resolveService(result)
            case .removed(let result):
                removeService(result)
            default:
                break
            }
        }
    }

    // MARK: - Resolution

    /// Resolves a discovered Bonjour result to a host and port.
    private func resolveService(_ result: NWBrowser.Result) {
        // Extract the service name
        let serviceName: String
        switch result.endpoint {
        case .service(let name, _, _, _):
            serviceName = name
        default:
            serviceName = "Unknown"
        }

        // Create a connection to resolve the endpoint
        let connection = NWConnection(to: result.endpoint, using: .tcp)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                // Extract resolved host and port
                if let innerEndpoint = connection.currentPath?.remoteEndpoint {
                    let service: DiscoveredService
                    switch innerEndpoint {
                    case .hostPort(let host, let port):
                        service = DiscoveredService(
                            name: serviceName,
                            host: "\(host)",
                            port: port.rawValue
                        )
                    default:
                        service = DiscoveredService(
                            name: serviceName,
                            host: "localhost",
                            port: BonjourConstants.defaultPort
                        )
                    }

                    Task { @MainActor [weak self] in
                        self?.discoveredServices.append(service)
                        self?.continuation?.yield(service)
                        Self.logger.info("Discovered service: \(service.name) at \(service.host):\(service.port)")
                    }
                }
                connection.cancel()

            case .failed(let error):
                let desc = error.localizedDescription
                Task { @MainActor in
                    Self.logger.error("Failed to resolve service \(serviceName): \(desc)")
                }
                connection.cancel()

            default:
                break
            }
        }

        connection.start(queue: browserQueue)
    }

    /// Removes a previously discovered service.
    private func removeService(_ result: NWBrowser.Result) {
        let serviceName: String
        switch result.endpoint {
        case .service(let name, _, _, _):
            serviceName = name
        default:
            serviceName = "Unknown"
        }

        discoveredServices.removeAll { $0.name == serviceName }
        Self.logger.info("Service removed: \(serviceName)")
    }

    // No deinit needed: stopDiscovery() cancels the browser and is called
    // by the owning WorkerManager before this object is released.
}
