import Darwin
import Foundation

struct LoginService {
    static let label = "org.tabula.window-manager"
    let home: URL
    let executable: URL
    let config: URL?
    private var domain: String { "gui/\(getuid())" }
    private var target: String { "\(domain)/\(Self.label)" }
    private var agent: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(Self.label).plist")
    }
    private var log: URL {
        home.appendingPathComponent("Library/Logs/Tabula.log")
    }

    func propertyList() throws -> Data {
        var arguments = [executable.path, "--service"]
        if let config { arguments += ["--config", config.path] }
        return try PropertyListSerialization.data(fromPropertyList: [
            "Label": Self.label,
            "ProgramArguments": arguments,
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
            "StandardOutPath": log.path,
            "StandardErrorPath": log.path,
        ], format: .xml, options: 0)
    }

    func install() throws {
        try requireUser()
        try control(["print", domain])
        let replacement = try propertyList()
        let previous = try? Data(contentsOf: agent)
        let loaded = isLoaded
        if loaded && previous == replacement {
            try control(["kickstart", target])
            return
        }

        let files = FileManager.default
        try files.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if loaded { try control(["bootout", target]) }
        do {
            try replacement.write(to: agent, options: .atomic)
            try control(["bootstrap", domain, agent.path])
        } catch {
            if let previous {
                try? previous.write(to: agent, options: .atomic)
                if loaded { try? control(["bootstrap", domain, agent.path]) }
            } else if files.fileExists(atPath: agent.path) {
                try? files.removeItem(at: agent)
            }
            throw error
        }
    }

    func uninstall() throws {
        try requireUser()
        if isLoaded { try control(["bootout", target]) }
        let files = FileManager.default
        if files.fileExists(atPath: agent.path) { try files.removeItem(at: agent) }
    }

    var isLoaded: Bool { (try? control(["print", target])) != nil }

    private func requireUser() throws {
        guard getuid() != 0 else { throw TabulaError("Run the Tabula service as your macOS user.") }
    }

    private func control(_ arguments: [String]) throws {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        command.arguments = arguments
        command.standardOutput = FileHandle.nullDevice
        if arguments.first == "print" { command.standardError = FileHandle.nullDevice }
        try command.run()
        command.waitUntilExit()
        guard command.terminationStatus == 0 else {
            throw TabulaError("launchctl \(arguments[0]) failed (exit \(command.terminationStatus)).")
        }
    }
}

final class InstanceLock {
    private let descriptor: Int32

    init?(home: URL) throws {
        let cache = home.appendingPathComponent("Library/Caches/org.tabula.window-manager")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let fd = open(cache.appendingPathComponent("instance.lock").path, O_WRONLY | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw TabulaError("Could not open the Tabula instance lock.") }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let busy = errno == EWOULDBLOCK
            close(fd)
            if busy { return nil }
            throw TabulaError("Could not lock the Tabula instance.")
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
