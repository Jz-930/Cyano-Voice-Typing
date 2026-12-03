import os

/// SystemKit 的统一日志。用 `log stream --predicate 'subsystem == "com.cyano.voicetyping"'` 查看。
enum Log {
    static let subsystem = "com.cyano.voicetyping"
    static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    static let panel = Logger(subsystem: subsystem, category: "panel")
    static let insert = Logger(subsystem: subsystem, category: "insert")
    static let permission = Logger(subsystem: subsystem, category: "permission")
}
