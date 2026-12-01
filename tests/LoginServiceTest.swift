import Foundation

@main
struct LoginServiceTest {
    static func main() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let executable = URL(fileURLWithPath: "/Applications/Tabula.app/Contents/MacOS/Tabula")
        let config = URL(fileURLWithPath: "/Example Folder/config")
        let service = LoginService(home: home, executable: executable, config: config)
        let plist = try PropertyListSerialization.propertyList(from: service.propertyList(), format: nil) as? [String: Any]
        precondition(plist?["Label"] as? String == LoginService.label)
        precondition(plist?["ProgramArguments"] as? [String] == [executable.path, "--service", "--config", config.path])
        precondition(plist?["RunAtLoad"] as? Bool == true)
        precondition(plist?["LimitLoadToSessionType"] as? String == "Aqua")
        precondition(plist?["StandardErrorPath"] as? String == home.appendingPathComponent("Library/Logs/Tabula.log").path)

        var first = try InstanceLock(home: home)
        precondition(first != nil)
        let duplicate = try InstanceLock(home: home)
        precondition(duplicate == nil)
        first = nil
        let replacement = try InstanceLock(home: home)
        precondition(replacement != nil)
        print("Login service and singleton tests passed")
    }
}
