import Foundation

enum GmailAPIParser {
    struct Profile: Decodable, Sendable {
        let emailAddress: String
        let historyId: String?

        init(emailAddress: String, historyId: String? = nil) {
            self.emailAddress = emailAddress
            self.historyId = historyId
        }
    }

    struct LabelInfo: Decodable, Sendable {
        let messagesUnread: Int?
    }

    struct MessageListResponse: Decodable, Sendable {
        struct Stub: Decodable, Sendable {
            let id: String
            let threadId: String?
        }
        let messages: [Stub]?
    }

    struct MessagePayload: Decodable, Sendable {
        struct Header: Decodable, Sendable {
            let name: String
            let value: String
        }
        struct Body: Decodable, Sendable {
            let data: String?
        }
        let mimeType: String?
        let headers: [Header]?
        let body: Body?
        let parts: [MessagePayload]?
    }

    struct RawMessage: Decodable, Sendable {
        let id: String
        let threadId: String?
        let labelIds: [String]?
        let snippet: String?
        let internalDate: String?
        let payload: MessagePayload?
    }

    private static let numericEntityRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "&#(x?[0-9A-Fa-f]+);")

    static func parseProfileInfo(_ data: Data) throws -> Profile {
        try JSONDecoder().decode(Profile.self, from: data)
    }

    static func parseProfile(_ data: Data) throws -> String {
        try parseProfileInfo(data).emailAddress
    }

    static func parseUnreadCount(_ data: Data) throws -> Int {
        let label = try JSONDecoder().decode(LabelInfo.self, from: data)
        return max(0, label.messagesUnread ?? 0)
    }

    static func parseMessageIDs(_ data: Data) throws -> [String] {
        let list = try JSONDecoder().decode(MessageListResponse.self, from: data)
        return (list.messages ?? []).map(\.id)
    }

    static func parseMessage(
        _ data: Data,
        accountID: UUID,
        accountEmail: String,
        includeBody: Bool = true
    ) throws -> GmailMessage {
        let raw = try JSONDecoder().decode(RawMessage.self, from: data)
        let headers = raw.payload?.headers ?? []
        let subject = headerValue(named: "Subject", in: headers) ?? ""
        let fromRaw = headerValue(named: "From", in: headers) ?? ""
        let (senderName, senderEmail) = parseSender(fromRaw)
        let labels = raw.labelIds ?? []
        let timestampMs = Double(raw.internalDate ?? "") ?? 0
        let date = Date(timeIntervalSince1970: timestampMs / 1000)
        let snippet = decodeHTMLEntities(raw.snippet ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyText = includeBody ? (raw.payload.flatMap(extractBodyText) ?? "") : nil

        return GmailMessage(
            messageID: raw.id,
            accountID: accountID,
            accountEmail: accountEmail,
            threadID: raw.threadId ?? raw.id,
            subject: subject,
            senderName: senderName,
            senderEmail: senderEmail,
            snippet: snippet,
            date: date,
            isUnread: labels.contains("UNREAD"),
            labelIDs: labels,
            bodyText: bodyText)
    }

    static func parseSender(_ raw: String) -> (name: String, email: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.lastIndex(of: "<"),
            let close = trimmed.lastIndex(of: ">"),
            open < close
        else {
            return ("", trimmed)
        }
        let email = String(trimmed[trimmed.index(after: open)..<close])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var name = String(trimmed[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") {
            name = String(name.dropFirst().dropLast())
        }
        return (name, email)
    }

    static func decodeBase64URL(_ encoded: String) -> String? {
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }

    static func extractBodyText(from payload: MessagePayload) -> String? {
        if let plain = findPart(in: payload, mimeType: "text/plain"),
            let decoded = decodeBase64URL(plain)
        {
            return normalizeWhitespace(decoded)
        }
        if let html = findPart(in: payload, mimeType: "text/html"),
            let decoded = decodeBase64URL(html)
        {
            return normalizeWhitespace(stripHTML(decoded))
        }
        if let data = payload.body?.data, let decoded = decodeBase64URL(data) {
            let text = payload.mimeType?.lowercased().contains("html") == true
                ? stripHTML(decoded)
                : decoded
            return normalizeWhitespace(text)
        }
        return nil
    }

    static func stripHTML(_ html: String) -> String {
        var result = html
        let blockPatterns = [
            "(?is)<style[^>]*>.*?</style>",
            "(?is)<script[^>]*>.*?</script>",
            "(?is)<head[^>]*>.*?</head>"
        ]
        for pattern in blockPatterns {
            result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        result = result.replacingOccurrences(
            of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(
            of: "(?i)</(p|div|li|tr|h[1-6]|blockquote)>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(
            of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeHTMLEntities(result)
    }

    static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
        let named: [(String, String)] = [
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'")
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        if let regex = numericEntityRegex {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let token = ns.substring(with: match.range(at: 1))
                let codePoint: UInt32?
                if token.hasPrefix("x") || token.hasPrefix("X") {
                    codePoint = UInt32(token.dropFirst(), radix: 16)
                } else {
                    codePoint = UInt32(token, radix: 10)
                }
                if let codePoint, let scalar = UnicodeScalar(codePoint) {
                    result = (result as NSString).replacingCharacters(
                        in: match.range, with: String(scalar))
                }
            }
        }
        // Decode &amp; last so escaped entities like &amp;lt; are not decoded twice.
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func headerValue(named name: String, in headers: [MessagePayload.Header]) -> String? {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private static func findPart(in payload: MessagePayload, mimeType: String) -> String? {
        if payload.mimeType?.lowercased() == mimeType,
            let data = payload.body?.data, !data.isEmpty
        {
            return data
        }
        for part in payload.parts ?? [] {
            if let found = findPart(in: part, mimeType: mimeType) { return found }
        }
        return nil
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let collapsed = unified.replacingOccurrences(
            of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Google Chat

    struct ChatSpace: Equatable, Sendable {
        let name: String
        let displayName: String
        let spaceType: String
        let lastActiveTime: Date?
        let spaceURI: String?

        var spaceID: String {
            name.hasPrefix("spaces/") ? String(name.dropFirst("spaces/".count)) : name
        }

        var title: String {
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            switch spaceType {
            case "DM": return String(localized: "Direct Message")
            case "GROUP_CHAT": return String(localized: "Group Chat")
            default: return String(localized: "Google Chat")
            }
        }
    }

    struct ChatMessage: Equatable, Sendable {
        let name: String
        let senderName: String
        let text: String
        let createTime: Date?
    }

    static func parseChatSpaces(_ data: Data) throws -> [ChatSpace] {
        struct RawSpace: Decodable {
            let name: String
            let displayName: String?
            let spaceType: String?
            let lastActiveTime: String?
            let spaceUri: String?
        }
        struct Response: Decodable {
            let spaces: [RawSpace]?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return (response.spaces ?? []).map { raw in
            ChatSpace(
                name: raw.name,
                displayName: raw.displayName ?? "",
                spaceType: raw.spaceType ?? "",
                lastActiveTime: parseRFC3339Date(raw.lastActiveTime),
                spaceURI: raw.spaceUri)
        }
    }

    static func parseSpaceReadTime(_ data: Data) throws -> Date? {
        struct Response: Decodable {
            let lastReadTime: String?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return parseRFC3339Date(response.lastReadTime)
    }

    static func parseChatMessages(_ data: Data) throws -> [ChatMessage] {
        struct RawSender: Decodable {
            let displayName: String?
            let name: String?
        }
        struct RawMessage: Decodable {
            let name: String
            let sender: RawSender?
            let text: String?
            let formattedText: String?
            let createTime: String?
        }
        struct Response: Decodable {
            let messages: [RawMessage]?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return (response.messages ?? []).map { raw in
            let body = (raw.text ?? raw.formattedText ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ChatMessage(
                name: raw.name,
                senderName: raw.sender?.displayName ?? "",
                text: body,
                createTime: parseRFC3339Date(raw.createTime))
        }
    }

    static func parseRFC3339Date(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
            return date
        }
        return try? Date.ISO8601FormatStyle().parse(value)
    }

    static func makeUnreadChatMessage(
        space: ChatSpace,
        messages: [ChatMessage],
        lastReadTime: Date?,
        accountID: UUID,
        accountEmail: String
    ) -> (message: GmailMessage, unreadCount: Int)? {
        let unread: [ChatMessage]
        if let lastReadTime {
            unread = messages.filter { message in
                guard let createTime = message.createTime else { return false }
                return createTime > lastReadTime
            }
        } else {
            unread = messages
        }
        let sorted = (unread.isEmpty ? messages : unread).sorted { lhs, rhs in
            (lhs.createTime ?? .distantPast) > (rhs.createTime ?? .distantPast)
        }
        guard let latest = sorted.first else {
            guard let active = space.lastActiveTime,
                lastReadTime == nil || active > lastReadTime!
            else { return nil }
            let url = chatWebURL(spaceURI: space.spaceURI, accountEmail: accountEmail)
            let fallback = GmailMessage(
                kind: .chat,
                messageID: "chat:\(space.spaceID)",
                accountID: accountID,
                accountEmail: accountEmail,
                threadID: space.name,
                subject: space.title,
                senderName: space.title,
                senderEmail: "",
                snippet: String(localized: "Unread message in Google Chat"),
                date: active,
                isUnread: true,
                labelIDs: ["CHAT", "UNREAD"],
                bodyText: String(localized: "Unread message in Google Chat"),
                customWebURL: url)
            return (fallback, 1)
        }
        guard !unread.isEmpty
            || (space.lastActiveTime != nil
                && (lastReadTime == nil || space.lastActiveTime! > lastReadTime!))
        else { return nil }
        let url = chatWebURL(spaceURI: space.spaceURI, accountEmail: accountEmail)
        let body = latest.text.isEmpty ? String(localized: "New message in Google Chat") : latest.text
        let message = GmailMessage(
            kind: .chat,
            messageID: "chat:\(space.spaceID):\(latest.name)",
            accountID: accountID,
            accountEmail: accountEmail,
            threadID: space.name,
            subject: space.title,
            senderName: latest.senderName.isEmpty ? space.title : latest.senderName,
            senderEmail: "",
            snippet: body,
            date: latest.createTime ?? space.lastActiveTime ?? Date(),
            isUnread: true,
            labelIDs: ["CHAT", "UNREAD"],
            bodyText: body,
            customWebURL: url)
        return (message, max(1, unread.count))
    }

    static func chatWebURL(spaceURI: String?, accountEmail: String) -> URL? {
        let base = spaceURI.flatMap(URL.init(string:)) ?? URL(string: "https://chat.google.com")
        guard let base, var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else {
            return base
        }
        let trimmedEmail = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty else { return components.url }
        var items = (components.queryItems ?? []).filter { $0.name.lowercased() != "authuser" }
        items.append(URLQueryItem(name: "authuser", value: trimmedEmail))
        components.queryItems = items
        return components.url
    }
}
