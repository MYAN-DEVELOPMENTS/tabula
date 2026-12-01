import Darwin
import Foundation

struct TabulaError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class Core {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffered = Data()
    private var configured = false
    private var closed = false

    init(executable: URL) throws {
        process.executableURL = executable
        process.standardInput = input
        process.standardOutput = output
        try process.run()
    }

    deinit {
        close()
    }

    func close() {
        guard !closed else { return }
        closed = true
        if process.isRunning {
            if configured {
                try? input.fileHandleForWriting.write(contentsOf: Data("quit\n".utf8))
            } else {
                process.terminate()
            }
        }
        try? input.fileHandleForWriting.close()
    }

    func configure(_ text: String) throws -> [[String]] {
        // Read and write concurrently so config files larger than a pipe buffer work.
        let writer = input.fileHandleForWriting
        let config = text.replacingOccurrences(of: "\r\n", with: "\n")
        let payload = Data((config + "\nend-config\t\n").utf8)
        DispatchQueue.global().async {
            do {
                try writer.write(contentsOf: payload)
            } catch {
                try? writer.close()
            }
        }
        let rows = try response()
        configured = true
        return rows
    }

    @discardableResult
    func send(_ fields: [String]) throws -> [[String]] {
        let line = fields.map {
            $0.replacingOccurrences(of: "\t", with: " ")
              .replacingOccurrences(of: "\n", with: " ")
              .replacingOccurrences(of: "\r", with: " ")
        }.joined(separator: "\t")
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        return try response()
    }

    private func response() throws -> [[String]] {
        var rows: [[String]] = []
        while true {
            while let end = buffered.firstIndex(of: 10) {
                let line = String(decoding: buffered[..<end], as: UTF8.self)
                buffered.removeSubrange(...end)
                if line == "ready" { return rows }
                rows.append(line.components(separatedBy: "\t"))
            }
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { throw TabulaError("The Pleb engine closed its output.") }
            buffered.append(chunk)
        }
    }
}

struct Rule {
    let workspace: String
    let criteria: [(String, NSRegularExpression)]

    init?(_ fields: [String]) {
        guard fields.count >= 4, fields.count.isMultiple(of: 2) else { return nil }
        workspace = fields[1]
        var patterns: [(String, NSRegularExpression)] = []
        for index in stride(from: 2, to: fields.count, by: 2) {
            let key = fields[index]
            guard ["class", "instance", "title", "window_role", "bundle_id"].contains(key),
                  let regex = try? NSRegularExpression(pattern: fields[index + 1]) else { return nil }
            patterns.append((key, regex))
        }
        criteria = patterns
    }

    func matches(_ properties: [String: String]) -> Bool {
        criteria.allSatisfy { key, regex in
            guard let value = properties[key] else { return false }
            return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
        }
    }
}

struct Configuration {
    var bindings: [Shortcut: [[String]]] = [:]
    var rules: [Rule] = []
    var pins: [(String, [String])] = []
    var focusFollowsMouse = true
    var autoBackAndForth = false
    var animateWorkspaces = false
    var notices: [String] = []
    var workspaceNames: [String] = []

    init(_ rows: [[String]]) {
        for row in rows {
            switch row.first {
            case "bind" where row.count >= 3:
                guard let shortcut = Shortcut(row[1]) else {
                    notices.append("Unsupported key binding \(row[1]).")
                    continue
                }
                let commands = row.dropFirst(2).split { $0 == ";" || $0 == "," }.map(Array.init)
                let supported = commands.filter(Self.supports)
                if supported.count != commands.count {
                    notices.append("Unsupported command in binding \(row[1]).")
                }
                if !supported.isEmpty { bindings[shortcut] = supported }
                for command in supported where command[0] == "workspace" && command[1] != "number" {
                    workspaceNames.append(command.dropFirst().joined(separator: " "))
                }
            case "assign":
                if let rule = Rule(row) { rules.append(rule) }
                else { notices.append("Unsupported assignment for \(row.dropFirst().first ?? "").") }
            case "pin" where row.count >= 3:
                pins.append((row[1], Array(row.dropFirst(2))))
            case "option" where row.count == 3:
                if row[1] == "focus_follows_mouse" { focusFollowsMouse = row[2] == "yes" }
                if row[1] == "workspace_auto_back_and_forth" { autoBackAndForth = row[2] == "yes" }
                if row[1] == "tabula_animations" { animateWorkspaces = row[2] == "yes" }
            case "ignored" where row.count == 3:
                notices.append("Line \(row[1]) ignores \(row[2]).")
            default:
                break
            }
        }
        workspaceNames += pins.map { $0.0 }
        workspaceNames += rules.map(\.workspace)
    }

    private static func supports(_ command: [String]) -> Bool {
        let detail = command.dropFirst().first ?? ""
        let directions = ["left", "right", "up", "down"]
        switch command.first {
        case "exit", "reload", "kill", "splith", "splitv":
            return command.count == 1
        case "workspace":
            return command.count >= 2 && !["next", "prev", "next_on_output", "prev_on_output", "current"].contains(detail)
        case "split":
            return ["h", "v", "horizontal", "vertical", "toggle"].contains(detail)
        case "layout":
            return ["splith", "splitv"].contains(detail) || command == ["layout", "toggle", "split"]
        case "focus":
            return directions.contains(detail) || (detail == "output" && command.count >= 3)
        case "move":
            if directions.contains(detail) { return true }
            if command.starts(with: ["move", "workspace", "to", "output"]) { return command.count >= 5 }
            return ["workspace", "container", "window", "to"].contains(detail) &&
                command.dropLast().contains("workspace") && !command.contains("[")
        default:
            return false
        }
    }
}
