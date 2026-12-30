import Foundation

/// Emails the subscribers a link to new writing, through Buttondown.
public final class Notifier {
    public typealias Load = (URLRequest) async throws -> (Data, Int)
    struct Failure: LocalizedError { let errorDescription: String? }

    private let site: URL
    private let key: () -> String?
    private let load: Load
    private let pause: TimeInterval, limit: TimeInterval

    init(site: URL, key: @escaping () -> String?, pause: TimeInterval, limit: TimeInterval, load: @escaping Load) {
        (self.site, self.key, self.pause, self.limit, self.load) = (site, key, pause, limit, load)
    }

    public convenience init() {
        let session = URLSession(configuration: .ephemeral)
        self.init(site: URL(string: "https://v4.manankhattar.com")!, key: Self.savedKey, pause: 5, limit: 300) { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    var hasKey: Bool { key() != nil }

    /// Read with the tool that saved it, because macOS would ask for a password if the app read it itself.
    private static func savedKey() -> String? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "com.mkhattar.offshoot.buttondown", "-w"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let key = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        return process.terminationStatus == 0 && !key.isEmpty ? key : nil
    }

    /// Waits until the page can be opened, then sends the email. `isWanted` is asked just before sending.
    /// The email is asked for only once: after an unclear failure, asking again could send it twice.
    func notify(slug: String, title: String, isWanted: @escaping () -> Bool, then: @escaping (Error?) -> Void) {
        Task.detached { [self] in
            let result: Error?
            do {
                try await send(slug, title, isWanted)
                result = nil
            } catch { result = error }
            DispatchQueue.main.async { then(result) }
        }
    }

    private func send(_ slug: String, _ title: String, _ isWanted: () -> Bool) async throws {
        guard let key = key() else { throw Failure(errorDescription: "The Buttondown key is missing.") }
        let page = site.appendingPathComponent(slug + ".html"), end = Date().addingTimeInterval(limit)
        var look = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        look.httpMethod = "HEAD"
        while (try? await load(look))?.1 != 200 {
            guard Date() < end else { throw Failure(errorDescription: "The page didn’t appear on the website in time, so no email was sent.") }
            try await Task.sleep(for: .seconds(pause))
        }
        guard isWanted() else { throw Failure(errorDescription: "The note was taken off the website first, so no email was sent.") }
        let reply: (Data, Int)
        do { reply = try await load(Self.email(title: title, page: page, key: key)) }
        catch { throw Failure(errorDescription: "Buttondown didn’t answer. Look in Buttondown before trying again, because the email may have been sent.") }
        guard (200..<300).contains(reply.1) else {
            let detail = ((try? JSONSerialization.jsonObject(with: reply.0)) as? [String: Any])?["detail"] as? String
            throw Failure(errorDescription: "Buttondown refused the email" + (detail.map { ": \($0)" } ?? " (\(reply.1))."))
        }
    }

    static func email(title: String, page: URL, key: String) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.buttondown.com/v1/emails")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Token " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2026-04-01", forHTTPHeaderField: "X-API-Version")
        // Buttondown asks for this the first time a key sends an email.
        request.setValue("true", forHTTPHeaderField: "X-Buttondown-Live-Dangerously")
        let words = title.replacingOccurrences(of: #"([\\\[\]*_`<])"#, with: #"\\$1"#, options: .regularExpression)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["subject": title, "body": "<!-- buttondown-editor-mode: plaintext -->[\(words)](\(page.absoluteString))", "status": "about_to_send"])
        return request
    }
}
