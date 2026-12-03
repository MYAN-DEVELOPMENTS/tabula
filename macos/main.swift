import AppKit
import ApplicationServices
import Darwin

func run() throws -> Int32 {
    signal(SIGPIPE, SIG_IGN)
    let arguments = Array(CommandLine.arguments.dropFirst())
    var explicitConfig: String?
    var check = false
    var list = false
    var service = false
    var checkAccess = false
    var serviceCommand: String?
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
        case "--check-access":
            checkAccess = true
        case "--service":
            service = true
        case "install", "uninstall", "status":
            guard serviceCommand == nil else { throw TabulaError("Use one service command at a time.") }
            serviceCommand = arguments[index]
        case "--help", "-h":
            print("Usage: Tabula [--config path] [--check-config | --list-outputs]")
            print("       Tabula --check-access")
            print("       Tabula install [--config path] | uninstall | status")
            return 0
        default:
            throw TabulaError("Unknown argument \(arguments[index]).")
        }
        index += 1
    }
    if let serviceCommand {
        guard !check, !checkAccess, !list, !service, explicitConfig == nil || serviceCommand == "install",
              let executable = Bundle.main.executableURL else {
            throw TabulaError("Invalid arguments for the Tabula login service.")
        }
        let config = explicitConfig.map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath).standardizedFileURL }
        if let config, !FileManager.default.isReadableFile(atPath: config.path) {
            throw TabulaError("Cannot read the service config at \(config.path).")
        }
        let agent = LoginService(home: FileManager.default.homeDirectoryForCurrentUser,
                                 executable: executable.resolvingSymlinksInPath(), config: config)
        switch serviceCommand {
        case "install":
            try agent.install()
            print("Tabula login service registered.")
        case "uninstall":
            try agent.uninstall()
            print("Tabula login service removed.")
        default:
            print(agent.isLoaded ? "Tabula login service is loaded." : "Tabula login service is not loaded.")
        }
        return 0
    }
    if checkAccess {
        guard AXIsProcessTrusted() else { throw TabulaError("Accessibility approval is required for this copy of Tabula.") }
        print("Accessibility access is granted.")
        return 0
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
    let userConfig = xdg.appendingPathComponent("tabula/config")

    func configPath() -> URL {
        if let explicitConfig {
            return URL(fileURLWithPath: NSString(string: explicitConfig).expandingTildeInPath)
        }
        return FileManager.default.fileExists(atPath: userConfig.path) ? userConfig : bundled
    }

    func configure(_ core: Core, at path: URL) throws -> Configuration {
        let contents = try String(contentsOf: path, encoding: .utf8)
        let configuration = Configuration(try core.configure(contents))
        for notice in configuration.notices { fputs("Tabula: \(notice)\n", stderr) }
        return configuration
    }

    let instance: InstanceLock?
    if check {
        instance = nil
    } else {
        guard getuid() != 0 else { throw TabulaError("Run Tabula as your macOS user.") }
        guard let lock = try InstanceLock(home: home) else { return 0 }
        instance = lock
    }
    let core = try Core(executable: engine)
    let path = configPath()
    let configuration = try configure(core, at: path)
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
    let manager = Manager(core: core, configuration: configuration, promptForAccess: !service) {
        let temporary = try Core(executable: engine)
        return try configure(temporary, at: configPath())
    }
    app.delegate = manager
    withExtendedLifetime(instance) { app.run() }
    manager.restore()
    return manager.failed ? 1 : 0
}

do {
    exit(try run())
} catch {
    fputs("Tabula: \(error.localizedDescription)\n", stderr)
    exit(1)
}
