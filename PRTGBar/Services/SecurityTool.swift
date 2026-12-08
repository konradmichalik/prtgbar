import Foundation

enum SecurityToolError: LocalizedError, Equatable {
    case timedOut
    case failed(Int32)
    case tooLong
    case notVerified

    var errorDescription: String? {
        switch self {
        case .timedOut: "The security tool did not answer in time."
        case .failed(let status): "The security tool failed with status \(status)."
        case .tooLong: "The API key is too long to store through the security tool."
        case .notVerified: "The security tool did not store the API key."
        }
    }
}

/// Keeps the API key in an item created by `/usr/bin/security`. That item trusts Apple's tool, which is the same
/// for every release, so an ad-hoc signed update does not make macOS ask again. The price is that any app running
/// as the user can read it the same way.
enum SecurityTool {
    struct Result: Equatable {
        let status: Int32
        let output: String
    }

    typealias Runner = (_ arguments: [String], _ input: String?) throws -> Result

    static let path = "/usr/bin/security"
    /// errSecItemNotFound (-25300) as the tool's exit status, the low byte. The man page lists no exit codes.
    static let notFoundStatus: Int32 = 44
    /// `security -i` cuts a line at about 4 KB.
    static let maxInputLength = 4000

    /// Written through `-i`, so the key travels over stdin and never shows in the process list.
    static let writeArguments = ["-i"]

    static func readArguments(service: String, account: String) -> [String] {
        ["find-generic-password", "-s", service, "-a", account, "-w"]
    }

    static func deleteArguments(service: String, account: String) -> [String] {
        ["delete-generic-password", "-s", service, "-a", account]
    }

    static func addCommand(service: String, account: String, value: String) throws -> String {
        let command = "add-generic-password -U -s \(service) -a \(account) -X \(hex(value))\n"
        guard command.utf8.count <= maxInputLength else { throw SecurityToolError.tooLong }
        return command
    }

    static func hex(_ value: String) -> String {
        value.utf8.map { String(format: "%02x", $0) }.joined()
    }

    static func read(service: String, account: String, run: Runner = live) throws -> String? {
        let result = try run(readArguments(service: service, account: account), nil)
        if result.status == notFoundStatus { return nil }
        guard result.status == 0 else { throw SecurityToolError.failed(result.status) }
        return result.output.hasSuffix("\n") ? String(result.output.dropLast()) : result.output
    }

    /// `security -i` reports nothing reliable for a failed command, so the value is read back. Without that a
    /// silent failure would let a switch of the storage delete the only copy.
    static func save(_ value: String, service: String, account: String, run: Runner = live) throws {
        let result = try run(writeArguments, try addCommand(service: service, account: account, value: value))
        guard result.status == 0 else { throw SecurityToolError.failed(result.status) }
        guard try read(service: service, account: account, run: run) == value else { throw SecurityToolError.notVerified }
    }

    static func delete(service: String, account: String, run: Runner = live) throws {
        let result = try run(deleteArguments(service: service, account: account), nil)
        guard result.status == 0 || result.status == notFoundStatus else { throw SecurityToolError.failed(result.status) }
    }

    // MARK: - Process

    static func live(_ arguments: [String], _ input: String?) throws -> Result {
        try run(executable: path, arguments: arguments, input: input, timeout: 10)
    }

    static func run(executable: String, arguments: [String], input: String?, timeout: TimeInterval) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        // A write to a process that already exited must fail with an error and not end this app with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        if let input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()

        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            throw SecurityToolError.timedOut
        }
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        return Result(status: process.terminationStatus, output: String(bytes: output, encoding: .utf8) ?? "")
    }
}
