//
//  BranchErrorCodePublicTests.swift
//  BranchSDKTests
//
//  Copyright © 2026 Branch, Inc. All rights reserved.
//

import XCTest
import BranchSDK

/// Checks that `BNCErrorCode`, `BNCErrorDomain` and `BNCErrorIsRetryableKey` are visible through
/// the public `BranchSDK` module. This file does not compile if any of them is not public.
final class BranchErrorCodePublicTests: XCTestCase {

    func testErrorCodesArePublic() {
        XCTAssertEqual(BNCErrorCode.BNCRequestTimeoutError.rawValue, 1023)
        XCTAssertEqual(BNCErrorCode.BNCRateLimitedError.rawValue, 1024)
    }

    func testErrorDomainIsPublic() {
        XCTAssertEqual(BNCErrorDomain, "io.branch.sdk.error")
    }

    func testRetryableKeyIsPublic() {
        XCTAssertEqual(BNCErrorIsRetryableKey, "BNCErrorIsRetryableKey")
    }
}
