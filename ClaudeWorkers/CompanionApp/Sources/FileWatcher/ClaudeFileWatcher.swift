import Foundation
import os
import ClaudeWorkersShared

/// Watches `~/.claude/teams/` and `~/.claude/tasks/` for changes using GCD file system sources.
///
/// When team config or task files change on disk, the watcher parses them and invokes
/// callbacks so the session manager can broadcast updates to Vision Pro clients.
final class ClaudeFileWatcher: @unchecked Sendable {

    // MARK: - Types

    /// Callback when team info changes.
    typealias TeamChangeHandler = @Sendable (TeamInfo) -> Void

    /// Callback when task data changes for a team.
    typealias TaskChangeHandler = @Sendable (String, [TeamTask]) -> Void

    // MARK: - Properties

    private let logger = Logger(subsystem: "com.claudeworkers.companion", category: "FileWatcher")

    /// Handlers.
    var onTeamChanged: TeamChangeHandler?
    var onTasksChanged: TaskChangeHandler?

    private let teamsPath: String
    private let tasksPath: String

    private var teamsSource: DispatchSourceFileSystemObject?
    private var tasksSource: DispatchSourceFileSystemObject?
    private var teamsDirFD: Int32 = -1
    private var tasksDirFD: Int32 = -1

    private let watchQueue = DispatchQueue(label: "com.claudeworkers.companion.filewatcher", qos: .utility)

    /// Track last-known modification dates to debounce redundant scans.
    private var lastTeamsScan: Date = .distantPast
    private var lastTasksScan: Date = .distantPast

    // MARK: - Lifecycle

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.teamsPath = "\(home)/.claude/teams"
        self.tasksPath = "\(home)/.claude/tasks"
    }

    deinit {
        stopWatching()
    }

    // MARK: - Public API

    /// Begin watching the teams and tasks directories.
    /// Creates the directories if they do not exist.
    func startWatching() {
        createDirectoryIfNeeded(teamsPath)
        createDirectoryIfNeeded(tasksPath)

        teamsSource = watchDirectory(teamsPath, fd: &teamsDirFD) { [weak self] in
            self?.handleTeamsDirectoryChange()
        }

        tasksSource = watchDirectory(tasksPath, fd: &tasksDirFD) { [weak self] in
            self?.handleTasksDirectoryChange()
        }

        // Do an initial scan.
        handleTeamsDirectoryChange()
        handleTasksDirectoryChange()

        logger.info("File watching started for teams and tasks directories")
    }

    /// Stop watching.
    func stopWatching() {
        teamsSource?.cancel()
        tasksSource?.cancel()
        teamsSource = nil
        tasksSource = nil

        if teamsDirFD >= 0 { close(teamsDirFD); teamsDirFD = -1 }
        if tasksDirFD >= 0 { close(tasksDirFD); tasksDirFD = -1 }

        logger.info("File watching stopped")
    }

    /// Force a rescan of all team and task files.
    func rescan() {
        handleTeamsDirectoryChange()
        handleTasksDirectoryChange()
    }

    // MARK: - Directory Watching

    private func watchDirectory(
        _ path: String,
        fd: inout Int32,
        handler: @escaping () -> Void
    ) -> DispatchSourceFileSystemObject? {
        fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            logger.warning("Could not open directory for watching: \(path)")
            return nil
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: watchQueue
        )

        source.setEventHandler {
            handler()
        }

        source.setCancelHandler {
            // File descriptor is closed in stopWatching/deinit.
        }

        source.resume()
        return source
    }

    // MARK: - Teams Directory Handling

    private func handleTeamsDirectoryChange() {
        // Debounce: at most once per second.
        let now = Date()
        guard now.timeIntervalSince(lastTeamsScan) > 1.0 else { return }
        lastTeamsScan = now

        let fm = FileManager.default
        guard let teamDirs = try? fm.contentsOfDirectory(atPath: teamsPath) else { return }

        for teamDirName in teamDirs {
            let configPath = "\(teamsPath)/\(teamDirName)/config.json"
            guard fm.fileExists(atPath: configPath),
                  let data = fm.contents(atPath: configPath) else {
                continue
            }

            if let teamInfo = parseTeamConfig(data: data, teamName: teamDirName) {
                logger.info("Parsed team config: \(teamInfo.teamName) with \(teamInfo.members.count) members")
                onTeamChanged?(teamInfo)
            }
        }
    }

    /// Parse a team config.json file.
    ///
    /// Expected format:
    /// ```json
    /// {
    ///   "members": [
    ///     { "name": "researcher", "agentId": "abc-123", "agentType": "researcher" }
    ///   ]
    /// }
    /// ```
    private func parseTeamConfig(data: Data, teamName: String) -> TeamInfo? {
        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let membersArray = json["members"] as? [[String: Any]] else {
                return nil
            }

            let members: [TeamMember] = membersArray.compactMap { memberDict in
                guard let name = memberDict["name"] as? String,
                      let agentId = memberDict["agentId"] as? String else {
                    return nil
                }
                let agentType = memberDict["agentType"] as? String ?? "general"
                return TeamMember(id: agentId, name: name, agentType: agentType)
            }

            // Also look for tasks in the corresponding tasks directory.
            let tasks = loadTasks(forTeam: teamName)

            return TeamInfo(teamName: teamName, members: members, tasks: tasks)
        } catch {
            logger.warning("Failed to parse team config for \(teamName): \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Tasks Directory Handling

    private func handleTasksDirectoryChange() {
        let now = Date()
        guard now.timeIntervalSince(lastTasksScan) > 1.0 else { return }
        lastTasksScan = now

        let fm = FileManager.default
        guard let teamDirs = try? fm.contentsOfDirectory(atPath: tasksPath) else { return }

        for teamDirName in teamDirs {
            let tasks = loadTasks(forTeam: teamDirName)
            if !tasks.isEmpty {
                logger.info("Loaded \(tasks.count) tasks for team \(teamDirName)")
                onTasksChanged?(teamDirName, tasks)
            }
        }
    }

    /// Load all task JSON files from a team's tasks directory.
    private func loadTasks(forTeam teamName: String) -> [TeamTask] {
        let teamTasksDir = "\(tasksPath)/\(teamName)"
        let fm = FileManager.default

        guard let files = try? fm.contentsOfDirectory(atPath: teamTasksDir) else {
            return []
        }

        var tasks: [TeamTask] = []

        for file in files where file.hasSuffix(".json") {
            let filePath = "\(teamTasksDir)/\(file)"
            guard let data = fm.contents(atPath: filePath) else { continue }

            if let task = parseTaskFile(data: data) {
                tasks.append(task)
            }
        }

        return tasks.sorted { $0.id < $1.id }
    }

    /// Parse a single task JSON file.
    ///
    /// Expected format:
    /// ```json
    /// {
    ///   "id": "1",
    ///   "subject": "Fix the bug",
    ///   "status": "in_progress",
    ///   "owner": "researcher",
    ///   "description": "..."
    /// }
    /// ```
    private func parseTaskFile(data: Data) -> TeamTask? {
        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = json["id"] as? String ?? (json["id"] as? Int).map(String.init),
                  let subject = json["subject"] as? String,
                  let status = json["status"] as? String else {
                return nil
            }

            let owner = json["owner"] as? String
            let description = json["description"] as? String

            return TeamTask(
                id: id,
                subject: subject,
                status: status,
                owner: owner,
                description: description
            )
        } catch {
            logger.warning("Failed to parse task file: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Helpers

    private func createDirectoryIfNeeded(_ path: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            try? fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
    }
}
