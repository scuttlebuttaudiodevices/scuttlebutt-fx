import Foundation

public struct VirtualDriverInstaller {
    public static let installedDriverPath = "/Library/Audio/Plug-Ins/HAL/ScuttlebuttAudioFX4ch.driver"

    public static var isInstalledOnDisk: Bool {
        FileManager.default.fileExists(atPath: installedDriverPath)
    }

    public static func bundledDriverURL() -> URL? {
        if let res = Bundle.main.resourceURL {
            let candidate = res.appendingPathComponent("ScuttlebuttAudioFX4ch.driver")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("build/ScuttlebuttAudioFX4ch.driver")
        if FileManager.default.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        return nil
    }

    public static func scriptURL(named scriptName: String) -> URL? {
        if let res = Bundle.main.resourceURL {
            let candidate = res.appendingPathComponent(scriptName)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("scripts/\(scriptName)")
        if FileManager.default.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        return nil
    }

    public static func installDriver() throws {
        guard let script = scriptURL(named: "install-driver.sh") else {
            throw NSError(
                domain: "SimpleAUHost.DriverInstaller",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not locate install-driver.sh."]
            )
        }
        var args = ""
        if let driverURL = bundledDriverURL() {
            args = " \(shellQuoted(driverURL.path))"
        }
        let command = "/bin/bash \(shellQuoted(script.path))\(args)"
        try runWithAdminPrivileges(command: command)
    }

    public static func uninstallDriver() throws {
        guard let script = scriptURL(named: "uninstall-driver.sh") else {
            throw NSError(
                domain: "SimpleAUHost.DriverInstaller",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Could not locate uninstall-driver.sh."]
            )
        }
        let command = "/bin/bash \(shellQuoted(script.path))"
        try runWithAdminPrivileges(command: command)
    }

    private static func runWithAdminPrivileges(command: String) throws {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        guard let appleScript = NSAppleScript(source: source) else {
            throw NSError(
                domain: "SimpleAUHost.DriverInstaller",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Unable to create authorization script."]
            )
        }
        var errorDict: NSDictionary?
        appleScript.executeAndReturnError(&errorDict)
        if let errorDict = errorDict {
            let msg = errorDict[NSAppleScript.errorMessage] as? String ?? "Administrator action failed."
            throw NSError(
                domain: "SimpleAUHost.DriverInstaller",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: msg]
            )
        }
    }

    private static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
