//
//  MyService.swift
//  ApproovShapes
//
//  Created by Madhav Benoi on 28/08/2025.
//  Copyright © 2025 Approov. All rights reserved.
//
import Foundation
import Moya

// An ordinary Moya target: no Approov code is needed here. ApproovSession adds protection
// to requests for domains added with `approov api -add`.
enum MyService: Equatable {
    // STEP 7: change v1 to v3. STEP 8: change v3 to v5. STEP 9: change back to v1.
    static let currentShapesEndpoint = "v1"

    // STEP 9: replace the API key with shapes_api_key_placeholder
    static let apiSecretKey = "yXClypapWNHIifHUWmBIyPFAm"

    // Sent on every request in the X-Approov-Quickstart header, so the Shapes API can count each quickstart
    static let quickstartID = "quickstart-ios-swift-moya"

    case Hello                    // connectivity check at /hello, no protection
    case Shape(endpoint: String)  // v1 checks the API key, v3 also an Approov token, v5 also a signature
}

extension MyService: TargetType {
    var baseURL : URL { URL(string : "https://shapes.approov.io/")! }
    var task: Task { .requestPlain }

    // Headers declared here are visible to Approov for binding, substitution and signing;
    // headers added later by a Moya plugin are not (see MOYA-OPTIONS.md).
    var headers: [String : String]? {
        return ["Content-type" : "application/json",
                "X-Approov-Quickstart" : MyService.quickstartID,
                "Api-Key" : MyService.apiSecretKey]
    }

    var path: String {
        switch self {
        case .Hello:
            return "hello"
        case .Shape(let endpoint):
            return endpoint + "/shapes"
        }
    }

    var method: Moya.Method { .get }
}
