import XCTest
import Alamofire
import Moya
import ApproovAFSession
@testable import ApproovShapes

final class ApproovShapesTests: XCTestCase {
    // Approov never downgrades a protected process to bypass mode, so these tests
    // skip after the protected live test has initialized the same process.
    private func requireBypassProcess() throws {
        try XCTSkipIf(ApproovService.isApproovEnabled(), "Requires a bypass-mode process")
    }

    // Starts Approov as tutorial steps 4 and 8 do. An invalid config string throws; the app's step 4
    // line uses try!, so the app stops, but the tests carry on without Approov.
    private func initializeApproov(config: String, messageSigning: Bool = false) {
        try? ApproovService.initialize(config: config)
        if messageSigning {
            ApproovService.setServiceMutator(
                ApproovDefaultMessageSigning().setDefaultFactory(
                    ApproovDefaultMessageSigning.generateDefaultSignatureParametersFactory()))
        }
    }

    // The provider tutorial step 6 creates, with a configuration the tests choose
    private func makeApproovProvider(configuration: URLSessionConfiguration) throws -> MoyaProvider<MyService> {
        let session = try XCTUnwrap(ApproovSession(configuration: configuration, startRequestsImmediately: false))
        return MoyaProvider<MyService>(session: session)
    }

    // An invalid config string is rejected. Without Approov, the service layer still sends requests,
    // without Approov headers, and the backend rejects them.
    func testInvalidConfigStringIsRejectedAndRequestsLeaveWithoutApproov() throws {
        try requireBypassProcess()
        XCTAssertThrowsError(try ApproovService.initialize(config: "invalid-sdk-configuration"))
        defer { initializeApproov(config: "") }
        XCTAssertFalse(ApproovService.isApproovEnabled())
        let request = try capturedRequest(for: .Shape(endpoint: "v3"))
        XCTAssertEqual(request.url?.path, "/v3/shapes")
        XCTAssertNil(request.value(forHTTPHeaderField: "Approov-Token"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Signature"))
    }

    func testSigningWithoutConfigStringStaysUnprotected() throws {
        try requireBypassProcess()
        initializeApproov(config: "", messageSigning: true)
        defer { initializeApproov(config: "") }
        XCTAssertFalse(ApproovService.isApproovEnabled())
        let request = try capturedRequest(for: .Shape(endpoint: "v5"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Signature"))
    }

    // The app starts on v1 with the API key in the code, as tutorial step 1 says
    func testAppStartsOnV1WithTheAPIKey() {
        XCTAssertEqual(MyService.currentShapesEndpoint, "v1")
        XCTAssertEqual(MyService.apiSecretKey, "yXClypapWNHIifHUWmBIyPFAm")
    }

    // Sends a request through an Approov provider and returns what reached the transport.
    private func capturedRequest(for target: MyService) throws -> URLRequest {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let provider = try makeApproovProvider(configuration: configuration)
        let completed = expectation(description: "captured \(target)")
        var captured: URLRequest?
        CaptureProtocol.onRequest = { captured = $0 }
        defer { CaptureProtocol.onRequest = nil }
        provider.request(target) { _ in completed.fulfill() }
        wait(for: [completed], timeout: 5)
        return try XCTUnwrap(captured, "The request did not leave the provider")
    }

    private func present(_ json: String, code: Int = 200, header: String? = nil, hello: Bool = false) -> ShapesResult {
        ShapesClient.result(status: code, data: Data(json.utf8), requestIDHeader: header, isHello: hello)
    }

    func testKnownShapes() {
        for shape in ShapeKind.allCases {
            let result = present("{\"status\":\"ok\",\"shape\":\"\(shape.rawValue)\"}")
            XCTAssertEqual(result.stage, .shape(shape))
            XCTAssertEqual(result.title, shape.name)
            XCTAssertEqual(result.body, "ok")
            XCTAssertEqual(result.pill, "200")
            XCTAssertEqual(result.tone, .ok)
        }
    }

    func testMixedCaseShape() {
        XCTAssertEqual(present("{\"status\":\"ok\",\"shape\":\"CiRcLe\"}").stage, .shape(.circle))
    }

    func testMalformedAndIncompleteResponsesDoNotCrash() {
        for body in ["", "not json", "[]", "null", "{}", "{\"status\":\"ok\"}", "{\"status\":\"ok\",\"shape\":null}"] {
            XCTAssertEqual(present(body).stage, .unknownShape, body)
            XCTAssertEqual(present(body).body, "Unknown shape", body)
        }
        // A status that is not text is left out
        let result = present("{\"status\":5,\"shape\":\"circle\"}")
        XCTAssertEqual(result.stage, .shape(.circle))
        XCTAssertNil(result.body)
    }

    func testUnknownShapeShowsTheValueAsSent() {
        let result = present("{\"status\":\"ok\",\"shape\":\"Hexagon\"}")
        XCTAssertEqual(result.stage, .unknownShape)
        XCTAssertEqual(result.title, "Hexagon")
        XCTAssertEqual(result.body, "Unknown shape")
    }

    func testMessageSignatureIsRead() {
        let result = present("{\"status\":\"ok\",\"shape\":\"square\",\"message_signature\":{\"install\":\"valid\"}}")
        XCTAssertEqual(result.installSignature, "valid")
    }

    func testRejectionWithErrorObject() {
        let body = """
        {"status":"missing approov token","error":{"stage":"approov","code":"token_missing","reason":"no Approov token",
        "hint":"Add the Approov service layer.","request_id":"6e91b433-a320-444d-99fb-31a61410ed39"}}
        """
        let result = present(body, code: 400, header: "header-id")
        XCTAssertEqual(result.stage, .rejected)
        XCTAssertEqual(result.pill, "400")
        XCTAssertEqual(result.tone, .error)
        XCTAssertEqual(result.code, "token_missing")
        XCTAssertEqual(result.title, "No Approov token")
        XCTAssertEqual(result.hint, "Add the Approov service layer.")
        XCTAssertEqual(result.requestID, "6e91b433-a320-444d-99fb-31a61410ed39")
        XCTAssertEqual(ShapesClient.logLine(path: "/v3/shapes", result: result),
                       "Shapes GET /v3/shapes 400 token_missing 6e91b433-a320-444d-99fb-31a61410ed39")
    }

    func testRequestIDFallsBackToTheHeader() {
        let result = present("{\"error\":{\"code\":\"route_not_found\",\"reason\":\"no such route\"}}", code: 404, header: "abc")
        XCTAssertEqual(result.requestID, "abc")
        XCTAssertEqual(result.title, "No such route")
    }

    func testRejectionWithoutErrorObject() {
        let hint = "Check that the URL is https://shapes.approov.io and nothing between the app and the API blocks the request."
        let withStatus = present("{\"status\":\"invalid api key\"}", code: 400)
        XCTAssertEqual(withStatus.title, "invalid api key")
        XCTAssertEqual(withStatus.hint, hint)
        XCTAssertNil(withStatus.requestID)
        for body in ["", "sensitive server diagnostics", "{\"status\":5}"] {
            let result = present(body, code: 403)
            XCTAssertEqual(result.title, "Request rejected", body)
            XCTAssertEqual(result.hint, hint, body)
            XCTAssertEqual(ShapesClient.logLine(path: "/v1/shapes", result: result), "Shapes GET /v1/shapes 403 - -")
        }
    }

    func testServerError() {
        for code in [500, 503] {
            let result = present("{}", code: code, header: "id-5xx")
            XCTAssertEqual(result.title, "The server failed")
            XCTAssertEqual(result.hint, "Try again. If it keeps failing, send the request ID to Approov support.")
            XCTAssertEqual(result.requestID, "id-5xx")
        }
    }

    func testHelloSuccess() {
        let result = present("Hello from shapes", hello: true)
        XCTAssertEqual(result.stage, .hello)
        XCTAssertEqual(result.title, "Connected")
        XCTAssertEqual(result.body, "The app reached shapes.approov.io.")
    }

    func testNetworkFailureShowsNoResponse() {
        let offline = ShapesClient.result(for: .underlying(AFError.sessionTaskFailed(error: URLError(.notConnectedToInternet)), nil))
        XCTAssertEqual(offline.pill, "No response")
        XCTAssertEqual(offline.title, "Couldn't reach the server")
        XCTAssertEqual(offline.tone, .network)
        XCTAssertEqual(ShapesClient.logLine(path: "/v1/shapes", result: offline), "Shapes GET /v1/shapes no-response - -")
        let timedOut = ShapesClient.result(for: .underlying(AFError.sessionTaskFailed(error: URLError(.timedOut)), nil))
        XCTAssertEqual(timedOut.body, "The request timed out after 15 seconds.")
    }

    func testApproovErrorsAreNotSent() {
        func map(_ error: ApproovError) -> ShapesResult {
            ShapesClient.result(for: .underlying(AFError.requestAdaptationFailed(error: error), nil))
        }
        let rejection = map(.rejectionError(message: "rejected", ARC: "ABCDEFGHIJ", rejectionReasons: "jailbroken"))
        XCTAssertEqual(rejection.pill, "Not sent")
        XCTAssertEqual(rejection.title, "The device failed Approov's checks")
        XCTAssertEqual(rejection.body, "rejected")
        XCTAssertEqual(rejection.hint, "ARC: ABCDEFGHIJ. Rejection reasons: jailbroken. Send the ARC to Approov support to find out why.")
        XCTAssertEqual(ShapesClient.logLine(path: "/v3/shapes", result: rejection), "Shapes GET /v3/shapes not-sent - -")
        XCTAssertEqual(map(.rejectionError(message: "m", ARC: "A", rejectionReasons: "")).hint,
                       "ARC: A. Send the ARC to Approov support to find out why.")
        let networking = map(.networkingError(message: "no network"))
        XCTAssertEqual(networking.title, "Approov couldn't reach its service")
        XCTAssertEqual(networking.tone, .network)
        XCTAssertEqual(map(.pinningError(message: "bad pin")).title, "The connection failed Approov's pinning check")
        for error in [ApproovError.initializationError(message: "x"), .configurationError(message: "x"), .permanentError(message: "x")] {
            XCTAssertEqual(map(error).title, "Approov isn't set up correctly")
        }
    }

    // From approov-service-alamofire 3.7.0, a connection that pinning refuses fails with a URLError.
    func testRefusedPinShowsThePinningState() {
        let reason = AFError.ServerTrustFailureReason.trustEvaluationFailed(error: URLError(.serverCertificateUntrusted))
        let result = ShapesClient.result(for: .underlying(AFError.serverTrustEvaluationFailed(reason: reason), nil))
        XCTAssertEqual(result.pill, "Not sent")
        XCTAssertEqual(result.title, "The connection failed Approov's pinning check")
    }

    func testOneRequestAtATime() {
        let provider = MoyaProvider<MyService>(endpointClosure: { target in
            Endpoint(url: URL(target: target).absoluteString,
                     sampleResponseClosure: { .networkResponse(200, Data("hello".utf8)) },
                     method: target.method, task: target.task, httpHeaderFields: target.headers)
        }, stubClosure: MoyaProvider.delayedStub(0.3))
        let client = ShapesClient(provider: provider, shapeTarget: .Shape(endpoint: "v1"))
        let completed = expectation(description: "first request")
        XCTAssertTrue(client.sayHello { result in
            XCTAssertEqual(result.stage, .hello)
            completed.fulfill()
        })
        XCTAssertTrue(client.isBusy)
        XCTAssertFalse(client.getShape { _ in XCTFail("A second request must not start") })
        wait(for: [completed], timeout: 5)
        XCTAssertFalse(client.isBusy)
    }

    func testMissingProviderShowsSetupState() {
        let client = ShapesClient(provider: nil, shapeTarget: .Shape(endpoint: "v3"))
        XCTAssertEqual(client.shapesPath, "/v3/shapes")
        let completed = expectation(description: "setup state")
        client.getShape { result in
            XCTAssertEqual(result.title, "Approov isn't set up correctly")
            XCTAssertEqual(result.logStatus, "not-sent")
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }

    // Mirrors the unwrapping shown in SECRETS-PROTECTION.md#handling-rejections.
    func testApproovErrorCanBeReadFromMoyaError() {
        let networking = ApproovError.networkingError(message: "offline")
        let result: Result<Response, MoyaError> = .failure(.underlying(AFError.requestAdaptationFailed(error: networking), nil))
        guard case .failure(.underlying(let error, _)) = result,
              let approovError = error.asAFError?.underlyingError as? ApproovError,
              case .networkingError(let message) = approovError else {
            return XCTFail("ApproovError was not found in the Moya error")
        }
        XCTAssertEqual(message, "offline")
        XCTAssertEqual(ShapesClient.result(for: .underlying(error, nil)).title, "Approov couldn't reach its service")
    }

    func testMoyaHTTPErrorIsHandledEvenThoughTransportSucceeded() {
        let completed = expectation(description: "stubbed response")
        let provider = MoyaProvider<MyService>(endpointClosure: { target in
            Endpoint(url: URL(target: target).absoluteString,
                     sampleResponseClosure: { .networkResponse(403, Data()) },
                     method: target.method, task: target.task, httpHeaderFields: target.headers)
        }, stubClosure: MoyaProvider.immediatelyStub)
        provider.request(.Hello) { result in
            guard case .success(let response) = result else { return XCTFail("Moya reported an HTTP 403 as a failure") }
            XCTAssertEqual(ShapesClient.result(for: response, isHello: true).title, "Request rejected")
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }

    func testTargetsUseHTTPSAndExpectedPaths() throws {
        for (target, path) in [(MyService.Hello, "/hello"),
                               (.Shape(endpoint: "v1"), "/v1/shapes"),
                               (.Shape(endpoint: "v3"), "/v3/shapes"),
                               (.Shape(endpoint: "v5"), "/v5/shapes")] {
            let request = try MoyaProvider<MyService>.defaultEndpointMapping(for: target).urlRequest()
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertEqual(request.url?.host, "shapes.approov.io")
            XCTAssertEqual(request.url?.path, path)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Approov-Quickstart"), "quickstart-ios-swift-moya")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Api-Key"), "yXClypapWNHIifHUWmBIyPFAm")
        }
    }

    func testMoyaUsesApproovSessionAndBypassPreservesRequest() throws {
        try requireBypassProcess()
        initializeApproov(config: "")
        XCTAssertTrue(ApproovService.isInitialized())
        XCTAssertFalse(ApproovService.isApproovEnabled())
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let provider = try makeApproovProvider(configuration: configuration)
        XCTAssertTrue(provider.session is ApproovSession)
        XCTAssertFalse(provider.session.startRequestsImmediately)
        let completed = expectation(description: "request through real Approov interceptor")
        CaptureProtocol.onRequest = { request in
            XCTAssertEqual(request.url?.path, "/hello")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Approov-Quickstart"), MyService.quickstartID)
            XCTAssertNil(request.value(forHTTPHeaderField: "Approov-Token"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Approov-TraceID"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Signature"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Api-Key"), MyService.Hello.headers?["Api-Key"])
        }
        defer { CaptureProtocol.onRequest = nil }
        provider.request(.Hello) { result in
            XCTAssertEqual((try? result.get()).map { ShapesClient.result(for: $0, isHello: true).stage }, .hello)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }

    // Alamofire 5.11+ adapts with the session interceptor (Approov) before the per-request
    // interceptor that runs Moya plugin prepare(). Approov cannot bind, substitute or sign
    // plugin-added headers; TargetType headers and ApproovSession adapters are visible.
    func testApproovAdaptsBeforeMoyaPluginPrepare() throws {
        try requireBypassProcess()
        initializeApproov(config: "")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let probe = HeaderProbe()
        let session = try XCTUnwrap(ApproovSession(configuration: configuration, startRequestsImmediately: false,
                                                   interceptor: Interceptor(adapters: [probe])))
        let provider = MoyaProvider<MyService>(session: session, plugins: [AuthorizationPlugin()])
        let completed = expectation(description: "request through plugin and session adapters")
        var wireHeaders: [String: String]?
        CaptureProtocol.onRequest = { wireHeaders = $0.allHTTPHeaderFields }
        defer { CaptureProtocol.onRequest = nil }
        provider.request(.Hello) { _ in completed.fulfill() }
        wait(for: [completed], timeout: 5)
        XCTAssertEqual(probe.seen?["Api-Key"], MyService.Hello.headers?["Api-Key"])
        XCTAssertNil(probe.seen?["Authorization"], "Session adapters now run before Moya plugins")
        XCTAssertEqual(wireHeaders?["Authorization"], "Bearer plugin-token")
    }

    func testLiveShapesEndpointsThroughMoyaAndApproovSession() throws {
        guard ProcessInfo.processInfo.environment["RUN_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set RUN_LIVE_TESTS=1 to exercise the public Shapes API")
        }
        initializeApproov(config: "")
        let provider = try makeApproovProvider(configuration: .ephemeral)

        for target in [MyService.Hello, .Shape(endpoint: "v1")] {
            let completed = expectation(description: "live \(target)")
            provider.request(target) { result in
                switch result {
                case .failure(let error):
                    XCTFail("Live request failed: \(error)")
                case .success(let response):
                    XCTAssertEqual(response.statusCode, 200)
                    let shown = ShapesClient.result(for: response, isHello: target == .Hello)
                    XCTAssertNotEqual(shown.stage, .unknownShape, shown.title)
                    XCTAssertNotEqual(shown.stage, .rejected, shown.title)
                }
                completed.fulfill()
            }
            wait(for: [completed], timeout: 20)
        }
    }

    func testLiveProtectedEndpointsRejectBypassRequests() throws {
        guard ProcessInfo.processInfo.environment["RUN_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set RUN_LIVE_TESTS=1 to verify protected endpoint rejection")
        }
        try requireBypassProcess()
        // Bypass mode and a failed setup both send the request without a token; the backend rejects it.
        for config in ["", "invalid-sdk-configuration"] {
            initializeApproov(config: config)
            let provider = try makeApproovProvider(configuration: .ephemeral)
            for target in [MyService.Shape(endpoint: "v3"), .Shape(endpoint: "v5")] {
                let response = try liveResponse(for: target, using: provider)
                XCTAssertEqual(response.statusCode, 400, "\(target): \(responseBody(response))")
                XCTAssertTrue(responseBody(response).lowercased().contains("approov token"), responseBody(response))
            }
        }
        initializeApproov(config: "")
        for target in [MyService.Shape(endpoint: "v3"), .Shape(endpoint: "v5")] {
            var invalidRequest = try MoyaProvider<MyService>.defaultEndpointMapping(for: target).urlRequest()
            invalidRequest.setValue("invalid-test-token", forHTTPHeaderField: "Approov-Token")
            let invalidResponse = try rawResponse(for: invalidRequest)
            XCTAssertEqual(invalidResponse.statusCode, 400)
            XCTAssertTrue(responseBody(invalidResponse).contains("invalid approov token"), responseBody(invalidResponse))
        }
    }

    func testLiveProtectedV3AndSignedV5Endpoints() throws {
        guard ProcessInfo.processInfo.environment["RUN_PROTECTED_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set RUN_PROTECTED_LIVE_TESTS=1 and APPROOV_CONFIG to exercise v3 and v5")
        }
        guard let config = ProcessInfo.processInfo.environment["APPROOV_CONFIG"], !config.isEmpty else {
            XCTFail("APPROOV_CONFIG is required for protected endpoint tests")
            return
        }

        // Upgrade the app process to protected mode and prove v3 token acceptance.
        initializeApproov(config: config)
        XCTAssertTrue(ApproovService.isApproovEnabled(), "The supplied config did not enable Approov")
        // Optional development key for simulators; it is held by the native SDK across re-initialization.
        if let devKey = ProcessInfo.processInfo.environment["APPROOV_DEV_KEY"], !devKey.isEmpty {
            ApproovService.setDevKey(devKey: devKey)
        }
        let protectedProvider = try makeApproovProvider(configuration: .ephemeral)
        let v3Response = try liveResponse(for: .Shape(endpoint: "v3"), using: protectedProvider)
        XCTAssertEqual(v3Response.statusCode, 200, "v3 response: \(responseBody(v3Response))")

        // v5 must reject an unsigned protected request, then accept installation signing.
        let unsignedV5Response = try liveResponse(for: .Shape(endpoint: "v5"), using: protectedProvider)
        XCTAssertEqual(unsignedV5Response.statusCode, 400,
                          "unsigned v5 response: \(responseBody(unsignedV5Response))")
        XCTAssertTrue(responseBody(unsignedV5Response).lowercased().contains("signature"), responseBody(unsignedV5Response))
        initializeApproov(config: config, messageSigning: true)
        let signedResponse = try liveResponse(for: .Shape(endpoint: "v5"), using: protectedProvider)
        XCTAssertEqual(signedResponse.statusCode, 200, "v5 response: \(responseBody(signedResponse))")
        let shown = ShapesClient.result(for: signedResponse, isHello: false)
        XCTAssertNotEqual(shown.stage, .unknownShape, shown.title)

        // Send the same authenticated request with corrupted signature bytes.
        // Use an ordinary session so the Approov interceptor cannot repair it.
        var tamperedRequest = try XCTUnwrap(signedResponse.request)
        let signature = try XCTUnwrap(tamperedRequest.value(forHTTPHeaderField: "Signature"))
        let separator = try XCTUnwrap(signature.firstIndex(of: ":"))
        tamperedRequest.setValue(String(signature[...separator]) + Data(repeating: 0, count: 64).base64EncodedString() + ":",
                                 forHTTPHeaderField: "Signature")
        let tamperedResponse = try rawResponse(for: tamperedRequest)
        XCTAssertEqual(tamperedResponse.statusCode, 400)
        XCTAssertTrue(responseBody(tamperedResponse).lowercased().contains("signature"), responseBody(tamperedResponse))
    }

    private func rawResponse(for request: URLRequest) throws -> Response {
        let completed = expectation(description: "backend rejects altered proof")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var received: Response?
        session.dataTask(with: request) { data, response, error in
            if let response = response as? HTTPURLResponse, let data = data {
                received = Response(statusCode: response.statusCode, data: data)
            } else {
                XCTFail("Backend rejection request did not receive an HTTP response (\(error != nil))")
            }
            completed.fulfill()
        }.resume()
        wait(for: [completed], timeout: 30)
        return try XCTUnwrap(received)
    }

    private func liveResponse(for target: MyService,
                              using provider: MoyaProvider<MyService>,
                              timeout: TimeInterval = 30) throws -> Response {
        let completed = expectation(description: "live response for \(target)")
        var received: Result<Response, MoyaError>?
        provider.request(target) { result in
            received = result
            completed.fulfill()
        }
        wait(for: [completed], timeout: timeout)
        return try XCTUnwrap(received).get()
    }

    private func responseBody(_ response: Response) -> String {
        String(data: response.data, encoding: .utf8) ?? "<non-UTF-8 response body>"
    }
}

private struct AuthorizationPlugin: PluginType {
    func prepare(_ request: URLRequest, target: TargetType) -> URLRequest {
        var request = request
        request.setValue("Bearer plugin-token", forHTTPHeaderField: "Authorization")
        return request
    }
}

// Runs in the same session interceptor as, and immediately before, the Approov adapter.
// Written once on Alamofire's queue and read after the test's wait, which orders the accesses.
private final class HeaderProbe: RequestAdapter, @unchecked Sendable {
    var seen: [String: String]?
    func adapt(_ urlRequest: URLRequest, for session: Session, completion: @escaping (Result<URLRequest, Error>) -> Void) {
        seen = urlRequest.allHTTPHeaderFields
        completion(.success(urlRequest))
    }
}

// Exercises Moya -> ApproovSession -> URL loading, without real attestation or TLS.
private final class CaptureProtocol: URLProtocol {
    static var onRequest: ((URLRequest) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.onRequest?(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("hello".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
