import AppKit
import Darwin

func run() throws -> Int32 {
    signal(SIGPIPE, SIG_IGN)
    let arguments = Array(CommandLine.arguments.dropFirst())
    var explicitConfig: String?
    var check = false
    var list = false
    var index = 0
    while index < arguments.count {
        switch arguments[index] {
        case "--config":
            index += 1
            guard arguments.indices.contains(index) else { throw TabulaError("--config requires a path.") }
            explicitConfig = arguments[index]
        case "--check-config":
            check = true
        case "--list-outputs":
            list = true
        case "--help", "-h":
            print("Usage: Tabula [--config path] [--check-config | --list-outputs]")
            return 0
        default:
            throw TabulaError("Unknown argument \(arguments[index]).")
        }
        index += 1
    }
    if list {
        guard CGSessionCopyCurrentDictionary() != nil else {
            throw TabulaError("No macOS graphical session is available.")
        }
        for output in Display.connected() {
            print("\(output.id)\t\(output.name)\(output.primary ? "\tprimary" : "")\(output.builtIn ? "\tbuiltin" : "")")
        }
        return 0
    }

    let bundle = Bundle.main
    guard let bundled = bundle.url(forResource: "i3", withExtension: "config"),
          let executables = bundle.executableURL?.deletingLastPathComponent() else {
        throw TabulaError("Run Tabula from its built application bundle.")
    }
    let engine = executables.appendingPathComponent("tabula-core")
    let home = FileManager.default.homeDirectoryForCurrentUser
    let environment = ProcessInfo.processInfo.environment
    let xdg = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        ?? home.appendingPathComponent(".config")
    let candidates = [xdg.appendingPathComponent("i3/config"), home.appendingPathComponent(".i3/config"), bundled]
    let path = explicitConfig.map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
        ?? candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? bundled

    func configure(_ core: Core) throws -> Configuration {
        let contents = try String(contentsOf: path, encoding: .utf8)
        let configuration = Configuration(try core.configure(contents))
        for notice in configuration.notices { fputs("Tabula: \(notice)\n", stderr) }
        return configuration
    }

    let core = try Core(executable: engine)
    let configuration = try configure(core)
    if check {
        print("\(path.path)")
        print("\(configuration.bindings.count) bindings, \(configuration.rules.count) assignments, \(configuration.pins.count) output assignments")
        return 0
    }

    guard CGSessionCopyCurrentDictionary() != nil else {
        throw TabulaError("Open Tabula in a macOS graphical session.")
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let manager = Manager(core: core, configuration: configuration) {
        let temporary = try Core(executable: engine)
        return try configure(temporary)
    }
    app.delegate = manager
    app.run()
    manager.restore()
    return manager.failed ? 1 : 0
}

do {
    exit(try run())
} catch {
    fputs("Tabula: \(error.localizedDescription)\n", stderr)
    exit(1)
}
