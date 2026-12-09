// MIT License
//
// Copyright (c) 2016-present, Approov Ltd.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files
// (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge,
// publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so,
// subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
// MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR
// ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH
// THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

// Calls the Shapes API through the app's MoyaProvider and turns each response or error into a ShapesResult for
// the screen. You do not need to change it to add Approov: the tutorial steps are in AppDelegate.swift,
// ViewController.swift, MyService.swift and ShapesNetworking.swift.

import Foundation
import Alamofire
import Moya
import ApproovAFSession

// The four shapes the API returns
enum ShapeKind: String, CaseIterable {
    case circle, square, triangle, rectangle

    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

// The graphic in the middle of the screen
enum StageGraphic: Equatable {
    case idle               // dashed outline, before the first request and while loading
    case hello              // tick
    case rejected           // dashed outline and a cross
    case noResponse         // dashed outline and "!"
    case shape(ShapeKind)   // the shape in its colour
    case unknownShape       // dashed outline, for a shape the app does not know

    var accessibilityLabel: String {
        switch self {
        case .idle: return "No shape yet"
        case .hello: return "Connected"
        case .rejected: return "Request rejected"
        case .noResponse: return "No response"
        case .shape(let kind): return kind.name
        case .unknownShape: return "Unknown shape"
        }
    }
}

// The colour of the status pill
enum ResultTone {
    case ok, error, network
}

// What the screen shows for one request
struct ShapesResult {
    var stage: StageGraphic
    var pill: String                // HTTP status, "Not sent" or "No response"
    var tone: ResultTone
    var code: String? = nil         // error.code from the API
    var title: String
    var body: String? = nil
    var hint: String? = nil         // shown under "What to check"
    var requestID: String? = nil
    var installSignature: String? = nil // message_signature.install from a shape response
    var logStatus: String           // HTTP status, "not-sent" or "no-response"
}

final class ShapesClient {
    static let timeout: TimeInterval = 15

    // nil when the provider could not be created; requests then show "Approov isn't set up correctly"
    let provider: MoyaProvider<MyService>?
    let shapeTarget: MyService

    // true while a request is in flight; only read and written on the main queue
    private(set) var isBusy = false
    private var currentRequest: Cancellable?

    init(provider: MoyaProvider<MyService>?, shapeTarget: MyService) {
        self.provider = provider
        self.shapeTarget = shapeTarget
    }

    deinit { currentRequest?.cancel() }

    // The path of a target, for example /v3/shapes
    static func path(of target: MyService) -> String {
        return URL(target: target).path
    }

    var shapesPath: String { return ShapesClient.path(of: shapeTarget) }

    // Calls /hello. Returns false and does nothing while another request is in flight.
    @discardableResult
    func sayHello(completion: @escaping (ShapesResult) -> Void) -> Bool {
        return send(.Hello, completion: completion)
    }

    // Calls the shapes endpoint. Returns false and does nothing while another request is in flight.
    @discardableResult
    func getShape(completion: @escaping (ShapesResult) -> Void) -> Bool {
        return send(shapeTarget, completion: completion)
    }

    private func send(_ target: MyService, completion: @escaping (ShapesResult) -> Void) -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        let path = ShapesClient.path(of: target)
        // Delivers the first result only: the response, or the timeout below, whichever comes first
        var finished = false
        var timer: DispatchSourceTimer?
        let finish = { (result: ShapesResult) in
            guard !finished else { return }
            finished = true
            timer?.cancel()
            NSLog("%@", ShapesClient.logLine(path: path, result: result))
            self.currentRequest = nil
            self.isBusy = false
            completion(result)
        }
        guard let provider = provider else {
            DispatchQueue.main.async {
                finish(ShapesClient.notSent(stage: .rejected, tone: .error, title: "Approov isn't set up correctly",
                                            body: "Unable to create the network session.", hint: ShapesClient.setupHint))
            }
            return true
        }
        // The 15 seconds cover the whole request, including the time Approov takes to fetch a token. A strict
        // timer with a small leeway fires on time; asyncAfter may fire more than a second late.
        let deadline = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        deadline.schedule(deadline: .now() + ShapesClient.timeout, leeway: .milliseconds(20))
        deadline.setEventHandler {
            self.currentRequest?.cancel()
            finish(ShapesClient.timedOut())
        }
        timer = deadline
        deadline.resume()
        // The target adds the Api-Key and X-Approov-Quickstart headers (see MyService.swift). Moya does not treat
        // a 4xx or 5xx status as an error, so the body is read on any status.
        currentRequest = provider.request(target, callbackQueue: .main) { result in
            switch result {
            case .success(let response):
                finish(ShapesClient.result(for: response, isHello: target == .Hello))
            case .failure(let error):
                finish(ShapesClient.result(for: error))
            }
        }
        return true
    }

    // One line per result, for support tickets: Shapes GET /v3/shapes 400 token_missing <request ID>
    static func logLine(path: String, result: ShapesResult) -> String {
        return "Shapes GET \(path) \(result.logStatus) \(result.code ?? "-") \(result.requestID ?? "-")"
    }

    // MARK: - Responses

    static func result(for response: Response, isHello: Bool) -> ShapesResult {
        return result(status: response.statusCode, data: response.data,
                      requestIDHeader: response.response?.value(forHTTPHeaderField: "X-Request-ID"), isHello: isHello)
    }

    static func result(status: Int, data: Data, requestIDHeader: String?, isHello: Bool) -> ShapesResult {
        // Every response except /hello is JSON. A body that is not JSON counts as having no error object.
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        let requestID = nonEmpty(error?["request_id"] as? String) ?? nonEmpty(requestIDHeader)
        let code = nonEmpty(error?["code"] as? String)
        let pill = String(status)

        if (200...299).contains(status) {
            if isHello {
                return ShapesResult(stage: .hello, pill: pill, tone: .ok, title: "Connected",
                                    body: "The app reached shapes.approov.io.", requestID: requestID, logStatus: pill)
            }
            let shape = json?["shape"] as? String
            let install = (json?["message_signature"] as? [String: Any])?["install"] as? String
            if let shape = shape, let kind = ShapeKind(rawValue: shape.lowercased()) {
                return ShapesResult(stage: .shape(kind), pill: pill, tone: .ok, title: kind.name,
                                    body: json?["status"] as? String, requestID: requestID,
                                    installSignature: install, logStatus: pill)
            }
            return ShapesResult(stage: .unknownShape, pill: pill, tone: .ok, title: shape ?? "",
                                body: "Unknown shape", requestID: requestID, installSignature: install, logStatus: pill)
        }

        if status >= 500 {
            return ShapesResult(stage: .rejected, pill: pill, tone: .error, code: code, title: "The server failed",
                                hint: "Try again. If it keeps failing, send the request ID to Approov support.",
                                requestID: requestID, logStatus: pill)
        }

        if let error = error {
            let reason = nonEmpty(error["reason"] as? String) ?? "Request rejected"
            return ShapesResult(stage: .rejected, pill: pill, tone: .error, code: code,
                                title: reason.prefix(1).uppercased() + reason.dropFirst(),
                                hint: nonEmpty(error["hint"] as? String), requestID: requestID, logStatus: pill)
        }
        return ShapesResult(stage: .rejected, pill: pill, tone: .error,
                            title: nonEmpty(json?["status"] as? String) ?? "Request rejected",
                            hint: "Check that the URL is https://shapes.approov.io and nothing between the app and the API blocks the request.",
                            requestID: requestID, logStatus: pill)
    }

    // MARK: - Errors

    static func result(for error: MoyaError) -> ShapesResult {
        // Moya wraps the error from Alamofire, which wraps the error from Approov or the network
        var cause: Error = error
        if case let .underlying(underlying, _) = error {
            cause = underlying
        }
        if let afError = cause.asAFError, let underlying = afError.underlyingError {
            cause = underlying
        }
        if let approovError = cause as? ApproovError {
            return result(for: approovError)
        }
        let nsError = cause as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid:
                // the pinning check, or the platform's own certificate check, refused the connection
                return pinning(message: nsError.localizedDescription)
            case NSURLErrorTimedOut:
                return timedOut()
            default:
                break
            }
        }
        return noResponse(message: nsError.localizedDescription)
    }

    static func result(for error: ApproovError) -> ShapesResult {
        switch error {
        case let .rejectionError(message, arc, reasons):
            var hint = "ARC: \(arc)."
            if !reasons.isEmpty {
                hint += " Rejection reasons: \(reasons)."
            }
            hint += " Send the ARC to Approov support to find out why."
            return notSent(stage: .rejected, tone: .error, title: "The device failed Approov's checks",
                           body: message, hint: hint)
        case let .networkingError(message):
            return notSent(stage: .noResponse, tone: .network, title: "Approov couldn't reach its service",
                           body: message, hint: "Check that the device is online, then try again.")
        case let .pinningError(message):
            return pinning(message: message)
        case let .initializationError(message), let .configurationError(message), let .permanentError(message):
            return notSent(stage: .rejected, tone: .error, title: "Approov isn't set up correctly", body: message,
                           hint: setupHint)
        }
    }

    static let setupHint = "Check the Approov setup steps in this quickstart's README: the config string, and that the SDK starts before the first request."

    static func pinning(message: String) -> ShapesResult {
        return notSent(stage: .rejected, tone: .error, title: "The connection failed Approov's pinning check",
                       body: message,
                       hint: "A proxy such as Charles or mitmproxy is intercepting the traffic, or the API's certificate changed. Turn the proxy off and try again.")
    }

    static func notSent(stage: StageGraphic, tone: ResultTone, title: String, body: String, hint: String) -> ShapesResult {
        return ShapesResult(stage: stage, pill: "Not sent", tone: tone, title: title, body: body, hint: hint,
                            logStatus: "not-sent")
    }

    static func timedOut() -> ShapesResult {
        return noResponse(message: "The request timed out after \(Int(timeout)) seconds.")
    }

    static func noResponse(message: String) -> ShapesResult {
        return ShapesResult(stage: .noResponse, pill: "No response", tone: .network, title: "Couldn't reach the server",
                            body: message,
                            hint: "Check that the device is online and the URL is https://shapes.approov.io. A proxy can also cause this.",
                            logStatus: "no-response")
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value, !value.isEmpty else { return nil }
        return value
    }
}
