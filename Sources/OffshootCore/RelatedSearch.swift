import Foundation

/// Asks which notes belong to a search, while the matches on text are already on screen. Used on the main thread.
public final class RelatedSearch {
    public enum State: Equatable {
        case idle, searching, done
        /// Time ran out, or some requests failed, so some notes were not checked.
        case partial
        case failed
    }
    /// Sends one request, and returns the reply and its status.
    public typealias Send = @Sendable (Data) async throws -> (Data, Int)

    /// Counted from the last letter typed.
    public static let limit: TimeInterval = 1.5
    static let pause: TimeInterval = 0.25
    /// A question takes three rounds of requests: to find passages, to look at the best ones alone, and to check the sentence in each.
    static let questionLimits: [TimeInterval] = [2, 3.2, 4]

    public private(set) var query = ""
    public private(set) var answers: [String: Double] = [:]
    /// How likely each note already holds the thought searched for.
    public private(set) var ideas: [String: Double] = [:]
    /// What notes say in answer to the search, when it is a question.
    public private(set) var found: [String: Question.Answer] = [:]
    public private(set) var state = State.idle
    /// Time from the last letter typed to the results.
    public private(set) var duration: TimeInterval = 0
    public var onChange: (() -> Void)?

    private var send: Send?
    private var connect: (() -> Void)?
    private let prepared = Prepared()
    private var task: Task<Void, Never>?
    private var asked = 0

    public init(send: Send?, connect: (() -> Void)? = nil) { (self.send, self.connect) = (send, connect) }

    public convenience init(key: String?) {
        self.init(send: nil)
        use(key: key)
    }

    private static let base = URL(string: "https://api.typesafe.ai/v1/")!

    /// Whether TypeSafe takes this key. Nil when it could not be asked.
    public static func accepts(_ key: String) async -> Bool? {
        var request = URLRequest(url: base.appendingPathComponent("models"), timeoutInterval: 10)
        request.setValue("Bearer " + key.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization")
        guard let status = (try? await URLSession(configuration: .ephemeral).data(for: request).1 as? HTTPURLResponse)?.statusCode else { return nil }
        return status == 200 ? true : [401, 403].contains(status) ? false : nil
    }

    /// Searches with this key from now on. Without a key nothing is ever asked.
    public func use(key: String?) {
        clear()
        (send, connect) = (nil, nil)
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["Authorization": "Bearer " + key, "Content-Type": "application/json"]
        configuration.timeoutIntervalForRequest = 5
        // One connection carries all requests together. Many connections are slower.
        configuration.httpMaximumConnectionsPerHost = 1
        let session = URLSession(configuration: configuration)
        let base = Self.base
        send = { body in
            var request = URLRequest(url: base.appendingPathComponent("systemone"))
            request.httpMethod = "POST"
            request.httpBody = body
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        connect = { session.dataTask(with: base.appendingPathComponent("models")).resume() }
    }

    /// Opens the connection ahead of the first search. Sends nothing about the notes.
    public func warm() { connect?() }

    /// Searches once typing pauses. `again` repeats the same search, for when more notes have been read.
    public func search(_ text: String, again: Bool = false, notes: () -> [Note]) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text != query || again else { return }
        task?.cancel()
        asked += 1
        if text != query { (answers, ideas, found) = ([:], [:], [:]) }
        (query, state) = (text, .idle)
        guard let send, Related.applies(to: text) else { return }
        state = .searching
        let number = asked, notes = notes(), start = Date(), prepared = prepared
        task = Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(for: .seconds(Self.pause))
            guard !Task.isCancelled else { return }
            if Question.applies(to: text) {
                let (found, missed) = await Self.answer(text, await prepared.ownWords(notes), send, from: start)
                guard !Task.isCancelled else { return }
                DispatchQueue.main.async {
                    guard let self, self.asked == number else { return }
                    if missed == 0 || !found.isEmpty { self.found = found }
                    self.state = missed == 0 ? .done : found.isEmpty ? .failed : .partial
                    self.duration = Date().timeIntervalSince(start)
                    self.onChange?()
                }
                return
            }
            let requests = await prepared.requests(notes)
            let (found, ideas, missed) = await Self.ask(text, requests, send, until: start.addingTimeInterval(Self.limit))
            guard !Task.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, self.asked == number else { return }
                if missed == 0 || self.answers.isEmpty { self.answers = found } else { self.answers.merge(found) { $1 } }
                if missed == 0 || self.ideas.isEmpty { self.ideas = ideas } else { self.ideas.merge(ideas) { $1 } }
                self.state = missed == 0 ? .done : found.isEmpty ? .failed : .partial
                self.duration = Date().timeIntervalSince(start)
                self.onChange?()
            }
        }
    }

    /// What to say beside the number of results, if anything.
    public var remark: String? {
        switch state {
        case .searching: return "searching…"
        case .partial: return "not all notes checked"
        case .failed: return Question.applies(to: query) ? "couldn’t look for answers" : "related notes unavailable"
        case .idle, .done: return nil
        }
    }

    public func clear() { search("") { [] } }

    static func ask(_ query: String, _ requests: [[Related.Passage]], _ send: @escaping Send, until end: Date) async -> ([String: Double], ideas: [String: Double], missed: Int) {
        let replies = await gather(requests, send, until: end, body: { try Related.body(query, $0) }, read: { data, passages in Related.answers(data, to: passages).map { ($0, Related.ideas(data, to: passages) ?? [:]) } })
        return (replies.reduce(into: [:]) { $0.merge($1.0, uniquingKeysWith: max) }, replies.reduce(into: [:]) { $0.merge($1.1, uniquingKeysWith: max) }, requests.count - replies.count)
    }

    /// Finds the passages that may answer a question, then looks at the best ones alone, and at the sentence in each. Returns the best answer in each note.
    static func answer(_ question: String, _ passages: [Question.Passage], _ send: @escaping Send, from start: Date) async -> ([String: Question.Answer], missed: Int) {
        let requests = stride(from: 0, to: passages.count, by: Question.passagesPerRequest).map { Array(passages[$0..<min($0 + Question.passagesPerRequest, passages.count)]) }
        let first = await gather(requests, send, until: start.addingTimeInterval(questionLimits[0]), body: { try Question.body(question, $0) }, read: { Question.likelihoods($0, of: $1) })
        let best = first.flatMap { $0 }.filter { $0.value >= Question.worthAnotherLook }.sorted { $0.value > $1.value }.prefix(Question.mostSecondLooks).map(\.passage)
        let second = await gather(best, send, until: start.addingTimeInterval(questionLimits[1]), body: { try Question.body(question, $0) }, read: { Question.answer($0, in: $1) })
        let likely = second.filter { $0.likelihood >= Question.worthAThird }
        let third = await gather(likely, send, until: start.addingTimeInterval(questionLimits[2]), body: { try Question.body(question, $0) }, read: { Question.checked($0, $1) })
        return (Question.best(third), requests.count - first.count + best.count - second.count + likely.count - third.count)
    }

    private enum Outcome<Reply: Sendable> { case found(Reply), missed, timeUp }

    /// Sends all requests together, and returns the replies that arrived in time.
    private static func gather<Request: Sendable, Reply: Sendable>(_ requests: [Request], _ send: @escaping Send, until end: Date,
                                                                   body: @escaping @Sendable (Request) throws -> Data, read: @escaping @Sendable (Data, Request) -> Reply?) async -> [Reply] {
        await withTaskGroup(of: Outcome<Reply>.self) { group in
            for request in requests { group.addTask { await one(request, send, body, read) } }
            group.addTask {
                try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                return .timeUp
            }
            var replies: [Reply] = [], left = requests.count
            while left > 0, let outcome = await group.next() {
                if case .timeUp = outcome { break }
                left -= 1
                if case .found(let reply) = outcome { replies.append(reply) }
            }
            group.cancelAll()
            return replies
        }
    }

    /// A busy service is asked again after a moment.
    private static func one<Request, Reply>(_ request: Request, _ send: Send, _ body: (Request) throws -> Data, _ read: (Data, Request) -> Reply?) async -> Outcome<Reply> {
        guard let body = try? body(request) else { return .missed }
        for attempt in 1...4 {
            guard !Task.isCancelled else { return .missed }
            if let (data, status) = try? await send(body) {
                if status == 200, let reply = read(data, request) { return .found(reply) }
                if status != 429, status < 500 { return .missed } // asking again would not help
            }
            try? await Task.sleep(for: .milliseconds(100 * attempt))
        }
        return .missed
    }

    /// Keeps each note's passages until the note changes.
    private actor Prepared {
        private var kept: [String: (text: String, passages: [Related.Passage])] = [:]
        private var own: [String: (text: String, passages: [Question.Passage])] = [:]

        func ownWords(_ notes: [Note]) -> [Question.Passage] {
            own = notes.reduce(into: [:]) { now, note in
                if let known = own[note.file], known.text == note.text { now[note.file] = known } else { now[note.file] = (note.text, Question.passages(of: note)) }
            }
            return notes.flatMap { own[$0.file]?.passages ?? [] }
        }

        func requests(_ notes: [Note]) -> [[Related.Passage]] {
            var now: [String: (text: String, passages: [Related.Passage])] = [:]
            for note in notes {
                if let known = kept[note.file], known.text == note.text { now[note.file] = known } else { now[note.file] = (note.text, Related.passages(of: [note])) }
            }
            kept = now
            return Related.requests(notes.flatMap { now[$0.file]?.passages ?? [] })
        }
    }
}
