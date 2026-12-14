import Foundation

/// Decodes `KERN_PROCARGS2` buffers and extracts `.app` bundle roots without AppKit.
enum ProcessCommandLineParser {
    private static let maxArgCount = 65_536

    static func parseProcArgs2(_ data: Data) -> (executablePath: String?, commandLine: String?) {
        guard data.count >= MemoryLayout<Int32>.size else { return (nil, nil) }
        let argc = data.withUnsafeBytes { raw -> Int32 in
            raw.loadUnaligned(as: Int32.self)
        }
        guard argc >= 1, argc <= maxArgCount else { return (nil, nil) }

        return data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return (nil, nil) }
            let count = raw.count
            var offset = MemoryLayout<Int32>.size

            guard let execPath = readCString(base: base, count: count, offset: &offset) else {
                return (nil, nil)
            }
            while offset < count, base[offset] == 0 { offset += 1 }

            var args: [String] = []
            args.reserveCapacity(Int(argc))
            for _ in 0..<argc {
                guard let arg = readCString(base: base, count: count, offset: &offset) else { break }
                args.append(arg)
            }
            let commandLine = args.isEmpty ? nil : formatCommandLine(args)
            return (execPath.isEmpty ? nil : execPath, commandLine)
        }
    }

    static func formatCommandLine(_ arguments: [String]) -> String {
        arguments.map(quoteArgument).joined(separator: " ")
    }

    /// Outermost `.app` component ahead of `Contents`, so nested helpers group under their host app.
    static func outermostAppBundlePath(forExecutablePath path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let components = (path as NSString).pathComponents
        for index in components.indices {
            let component = components[index]
            guard component.lowercased().hasSuffix(".app"), index + 1 < components.count else {
                continue
            }
            let next = components[index + 1]
            guard next == "Contents" || next == "MacOS" else { continue }
            return NSString.path(withComponents: Array(components[...index]))
        }
        return nil
    }

    static func fallbackCommandLine(executablePath: String, name: String) -> String {
        executablePath.isEmpty ? name : formatCommandLine([executablePath])
    }

    private static func readCString(
        base: UnsafePointer<UInt8>, count: Int, offset: inout Int
    ) -> String? {
        guard offset < count else { return nil }
        let start = offset
        while offset < count, base[offset] != 0 { offset += 1 }
        guard offset < count else { return nil }
        let bytes = UnsafeBufferPointer(start: base + start, count: offset - start)
        offset += 1
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func quoteArgument(_ arg: String) -> String {
        guard arg.isEmpty || arg.contains(where: { $0.isWhitespace || $0 == "'" || $0 == "\"" }) else {
            return arg
        }
        return "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
