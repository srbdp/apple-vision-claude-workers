import Foundation

/// Protocol for receiving a stream of hook events
public protocol EventStreamDelegate: AnyObject, Sendable {
    func eventStream(_ stream: any EventStreamProvider, didReceiveEvent event: HookEvent)
    func eventStream(_ stream: any EventStreamProvider, didUpdateSession session: SessionInfo)
    func eventStream(_ stream: any EventStreamProvider, didReceiveTeamInfo info: TeamInfo)
    func eventStream(_ stream: any EventStreamProvider, didUpdateTerminal update: TerminalUpdate)
    func eventStreamDidConnect(_ stream: any EventStreamProvider)
    func eventStreamDidDisconnect(_ stream: any EventStreamProvider)
}

/// Protocol for something that provides a stream of events
public protocol EventStreamProvider: AnyObject, Sendable {
    var delegate: EventStreamDelegate? { get set }
    var isConnected: Bool { get }
    func connect() async throws
    func disconnect()
    func requestSessionList()
}

/// Bonjour service type constant
public enum BonjourConstants {
    public static let serviceType = "_claude-workers._tcp"
    public static let serviceDomain = "local."
    public static let defaultPort: UInt16 = 8099
}
