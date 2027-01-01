import Foundation

/// Sends messages to the user's phone through the ntfy app. Anyone who knows a topic can read it, so topics are random.
public enum Ntfy {
    public static let server = URL(string: "https://ntfy.sh")!

    public static func newTopic() -> String {
        // No 0/o, 1/l/i: the user may have to type it on a phone.
        "traffic-police-" + String((0..<14).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
    }

    public static func isValid(topic: String) -> Bool {
        topic.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil
    }

    static func request(topic: String, title: String, message: String, tag: String, urgent: Bool) throws -> URLRequest {
        guard isValid(topic: topic) else { throw UpdateError("The topic can only have letters, numbers, - and _.") }
        var r = URLRequest(url: server, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "topic": topic, "title": title, "message": message, "tags": [tag], "priority": urgent ? 4 : 3,
        ] as [String: Any])
        return r
    }

    public static func send(topic: String, title: String, message: String, tag: String, urgent: Bool = false) async throws {
        let (_, response) = try await URLSession.shared.data(for: request(topic: topic, title: title, message: message, tag: tag, urgent: urgent))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError(code == 429 ? "ntfy is limiting messages right now." : "ntfy answered with error \(code).") }
    }
}
