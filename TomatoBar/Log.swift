import Foundation

protocol TBLogEvent: Encodable {
    var type: String { get }
    var timestamp: Date { get }
}

final class TBLogEventAppStart: TBLogEvent {
    let type = "appstart"
    let timestamp: Date = Date()
}

final class TBLogEventTransition: TBLogEvent {
    let type = "transition"
    let timestamp: Date = Date()

    private let event: String
    private let fromState: String
    private let toState: String

    init(event: SessionTransitionEvent, from fromState: SessionPhase, to toState: SessionPhase) {
        self.event = event.rawValue
        self.fromState = fromState.rawValue
        self.toState = toState.rawValue
    }
}

private let logFileName = "TomatoBar.log"
private let lineEnd = Data("\n".utf8)

internal let logger = TBLogger()

final class TBLogger {
    private let logHandle: FileHandle?
    private let encoder = JSONEncoder()

    init() {
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970

        let fileManager = FileManager.default
        let logPath = fileManager
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent(logFileName)
            .path

        if !fileManager.fileExists(atPath: logPath) {
            guard fileManager.createFile(atPath: logPath, contents: nil) else {
                print("cannot create log file")
                logHandle = nil
                return
            }
        }

        logHandle = FileHandle(forUpdatingAtPath: logPath)
        if logHandle == nil {
            print("cannot open log file")
        }
    }

    func append(event: TBLogEvent) {
        guard let logHandle else {
            return
        }
        do {
            let jsonData = try encoder.encode(event)
            try logHandle.seekToEnd()
            try logHandle.write(contentsOf: jsonData + lineEnd)
            try logHandle.synchronize()
        } catch {
            print("cannot write to log file: \(error)")
        }
    }
}
