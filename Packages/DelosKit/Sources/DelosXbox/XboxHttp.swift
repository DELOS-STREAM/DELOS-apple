#if DELOS_XBOX
import Foundation

/// A service's answer (HttpsAnswer of DELOS for Android).
struct HttpsAnswer: Sendable {
    let code: Int
    let body: String
    var ok: Bool { (200..<300).contains(code) }
}

/// There was no answer; `reason` names the kind of failure for the log.
struct XboxNoAnswer: Error, Equatable {
    let reason: String
    /// It was longer than the caller takes.
    static let tooLarge = XboxNoAnswer(reason: "too large")
}

/// One HTTPS call. `step` is its name in the log and in failures; everything else may hold a secret and is never shown.
struct XboxRequest: Sendable, CustomStringConvertible {
    let step: String
    let method: String
    let url: String
    var headers: [String: String] = [:]
    var body: String?
    var contentType = json
    var limitMs: Int64 = 15_000

    var description: String { "\(method) \(step)" }

    static let json = "application/json"
    static let form = "application/x-www-form-urlencoded"

    static func form(_ step: String, _ url: String, _ fields: KeyValuePairs<String, String>) -> XboxRequest {
        XboxRequest(step: step, method: "POST", url: url, body: fields.map { "\($0)=\(encoded($1))" }.joined(separator: "&"), contentType: form)
    }

    static func json(_ step: String, _ url: String, _ headers: [String: String], _ body: JsonObject) -> XboxRequest {
        XboxRequest(step: step, method: "POST", url: url, headers: headers, body: body.description)
    }

    /// `text` as the value of a form's or an address' field.
    static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*"))!
            .replacing("%20", with: "+")
    }
}

/// The port to the network: runs a request and reads its answer whole. Blocking; the thread's ``XboxStop`` ends it.
protocol XboxHttp: Sendable {
    func send(_ request: XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer
}

/// ``XboxHttp`` over a session of its own, without cookies and cache.
struct URLSessionXboxHttp: XboxHttp {
    func send(_ request: XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer {
        guard let url = URL(string: request.url) else { throw XboxNoAnswer(reason: "address") }
        var call = URLRequest(url: url)
        call.httpMethod = request.method
        request.headers.forEach { call.setValue($1, forHTTPHeaderField: $0) }
        if let body = request.body {
            call.httpBody = Data(body.utf8)
            call.setValue(request.contentType, forHTTPHeaderField: "Content-Type")
        }
        let answer = try XboxCall.run(call, limitMs: request.limitMs)
        return HttpsAnswer(code: answer.response.statusCode, body: String(decoding: answer.body, as: UTF8.self))
    }
}

/// One call of the session, waited for on the caller's thread. It follows no redirect: a 307 or 308 would send a body with its tokens again, to
/// any host and also without HTTPS. None of these services redirects.
final class XboxCall: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private let accept: @Sendable (HTTPURLResponse) -> Bool
    private let maxBytes: Int
    private let done = BlockingQueue<Result<Void, XboxNoAnswer>>()
    // Written on the session's queue before `done`, read after it
    private var response: HTTPURLResponse?
    private var body = Data()
    private var refused = false

    private init(maxBytes: Int, accept: @escaping @Sendable (HTTPURLResponse) -> Bool) {
        self.maxBytes = maxBytes
        self.accept = accept
    }

    /// The answer to `request`. Its body stays empty when `accept` refuses it by its head, and one of more than `maxBytes` is no answer.
    static func run(_ request: URLRequest, limitMs: Int64, maxBytes: Int = .max, session: URLSession = session,
                    accept: @escaping @Sendable (HTTPURLResponse) -> Bool = { _ in true }) throws(XboxNoAnswer) -> (response: HTTPURLResponse, body: Data) {
        let call = XboxCall(maxBytes: maxBytes, accept: accept)
        var request = request
        request.timeoutInterval = Double(limitMs) / 1000
        let task = session.dataTask(with: request)
        task.delegate = call
        task.resume()
        guard let end = call.done.poll(ms: limitMs) else {
            task.cancel()
            throw XboxNoAnswer(reason: XboxStop.isStopped ? "stopped" : "timed out")
        }
        try end.get()
        return (call.response!, call.body)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        self.response = response as? HTTPURLResponse
        refused = self.response.map { !accept($0) } == true
        completionHandler(self.response == nil || refused ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        body.append(data)
        if body.count > maxBytes { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if refused || error == nil && response != nil { done.put(.success(())) }
        else { done.put(.failure(body.count > maxBytes ? .tooLarge : XboxNoAnswer(reason: (error as? URLError).map { "\($0.code.rawValue)" } ?? "failed"))) }
    }
}

extension XboxHttp {
    /// Sends `request` and logs its step and status. No answer and 5xx are failures here (``XboxFailure/noNetwork``,
    /// ``XboxFailure/serviceDown``); what any other status means is the caller's.
    func call(_ request: XboxRequest, _ log: XboxLog) throws(XboxException) -> HttpsAnswer {
        let answer: HttpsAnswer
        do {
            answer = try send(request)
        } catch {
            if XboxStop.isStopped { throw XboxException(.cancelled, request.step) }
            log.line("\(request.step): no answer (\(error.reason))")
            throw XboxException(.noNetwork, request.step)
        }
        if answer.code >= 500 {
            let code = errorCode(answer.body)
            log.line("\(request.step): HTTP \(answer.code)\(code.map { " \($0)" } ?? "")")
            throw XboxException(.serviceDown, request.step, answer.code, code)
        }
        return answer
    }
}

/// The error code in a refused answer: OAuth's `error`, XBOX Live's `XErr`, or the streaming service's `code`; nil without one.
func errorCode(_ body: String) -> String? {
    guard let o = parseObject(body) else { return nil }
    let nested = o.child("errorDetails") ?? o.child("error")
    return XboxLog.code(o.text("error") ?? o.text("XErr") ?? o.text("code") ?? o.text("errorCode") ?? nested?.text("code"))
}

extension HttpsAnswer {
    /// The answer of `step` as a JSON object, or the failure its status says.
    func objectOrFail(_ step: String, _ log: XboxLog, refused: XboxFailure = .refused) throws(XboxException) -> JsonObject {
        if !ok {
            let code = errorCode(body)
            log.line("\(step): HTTP \(self.code)\(code.map { " \($0)" } ?? "")")
            throw XboxException(refused, step, self.code, code)
        }
        log.line("\(step): HTTP \(self.code)")
        guard let object = parseObject(body) else { throw XboxException(.unreadable, step, self.code) }
        return object
    }
}
#endif
