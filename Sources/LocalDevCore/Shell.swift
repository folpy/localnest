import Foundation

/// Jednoduché spouštění systémových nástrojů (curl, tar, otool, install_name_tool…).
enum Shell {
    struct Result {
        var status: Int32
        var stdout: String
        var stderr: String
        var ok: Bool { status == 0 }
    }

    @discardableResult
    static func run(_ executable: String, _ args: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        let outPipe = Pipe(); let errPipe = Pipe()
        process.standardOutput = outPipe; process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return Result(status: -1, stdout: "", stderr: "\(error)")
        }
        process.waitUntilExit()
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return Result(status: process.terminationStatus, stdout: out, stderr: err)
    }

    static func which(_ name: String) -> String? {
        let r = run("/usr/bin/which", [name])
        let path = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && !path.isEmpty ? path : nil
    }
}
