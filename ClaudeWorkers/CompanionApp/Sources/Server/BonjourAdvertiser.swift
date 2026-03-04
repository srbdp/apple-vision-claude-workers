import Foundation
import Network
import os
import ClaudeWorkersShared

/// Advertises the Claude Workers companion service via Bonjour (DNS-SD)
/// so Vision Pro clients can discover it on the local network.
///
/// Bonjour advertising is integrated into the NWListener via its service
/// descriptor, so this class configures the listener parameters accordingly.
final class BonjourAdvertiser: Sendable {

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "Bonjour")

    /// Returns NWListener.Service parameters for Bonjour advertisement.
    /// Attach this to an NWListener's `service` property before starting it.
    var bonjourService: NWListener.Service {
        NWListener.Service(
            name: "Claude Workers",
            type: BonjourConstants.serviceType,
            domain: BonjourConstants.serviceDomain
        )
    }

    /// Log that advertising has started.
    func didStartAdvertising(port: NWEndpoint.Port) {
        logger.info("Bonjour advertising \(BonjourConstants.serviceType) on port \(port.rawValue)")
    }

    /// Log that advertising has stopped.
    func didStopAdvertising() {
        logger.info("Bonjour advertising stopped")
    }
}
