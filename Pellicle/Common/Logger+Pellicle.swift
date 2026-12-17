import OSLog

extension Logger {
    nonisolated static let pellicle = Logger(subsystem: "com.rebelcode.pellicle", category: "app")
}
