//
//  ColdLinkWireValidationTest.swift
//  TestBed-GPTDriverTests
//
//  Drives a Universal Link into a freshly launched process so the capture
//  holds the link-open sequence rather than an organic one.
//
//  The link is delivered by the `-testDeepLinkURL` hook (TestBedDeepLinkTestHook),
//  which wraps it in a web-browsing NSUserActivity and hands it to
//  `requestDeepLinkDataWithSceneOptions:scene:callback:` in the scene's
//  connection options, the way iOS delivers a cold Universal Link to a
//  scene-based app.
//
//  WHAT THIS DOES NOT PROVE: that the OS delivers the link. A GitHub runner
//  sends a Universal Link to Safari instead of the entitled TestBed (EMT-4446).
//  The process is cold; the delivery is synthetic and arrives in the connection
//  options at launch.
//
//  Runs in its own class for its own capture: `-[AppDelegate setBranchLogFile]`
//  deletes branchlogs.txt on every launch, so a second method relaunching the
//  app would overwrite this one's log.
//
//  Like the other L1 drivers, it needs no credential: L1 must run keyless.
//

import XCTest

final class ColdLinkWireValidationTest: XCTestCase {
    /// The link the TestBed already resolves from `requestDeepLinkTouchUpInside:`.
    /// Resolved server-side, so a failure here is more likely the fixture than the SDK.
    private let fixtureLink = "https://bnctestbed.app.link/7HTLJ2jXi3b"

    /// Covers the hook's ten-second fallback plus the resolve and open round trips.
    private let settleSeconds: TimeInterval = 15.0

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testColdLinkEmitsWirePayload() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTest", "1", "-testDeepLinkURL", fixtureLink]
        app.launch()

        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 30),
            "TestBed app failed to reach runningForeground state"
        )

        let waiter = expectation(description: "settle \(settleSeconds)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + settleSeconds) { waiter.fulfill() }
        wait(for: [waiter], timeout: settleSeconds + 5.0)
    }
}
