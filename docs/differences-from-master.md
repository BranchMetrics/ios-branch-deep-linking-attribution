# What is different from `master` (3.x)

Read this before porting anything across the two lines.

1. **The queue is an `NSOperationQueue`.** `processNextQueueItem` is gone from `Sources/`. Each
   request is wrapped in a `BNCServerRequestOperation` that the queue executes, so execution
   lives in the operation, not in `Branch.m`.
2. **The open and event endpoints moved to `/v3`**, and a deep-link resolution endpoint is new.
   Verified against `Sources/BranchSDK/BNCServerAPI.m` on both lines:

   | Accessor | `master` | this line |
   | --- | --- | --- |
   | `installServiceURL` | `/v1/install` | `/v1/install` |
   | `openServiceURL` | `/v1/open` | `/v3/events/open` |
   | `deepLinkServiceURL` | does not exist | `/v3/deeplink` |
   | `standardEventServiceURL` | `/v2/event/standard` | `/v3/events/standard` |
   | `customEventServiceURL` | `/v2/event/custom` | `/v3/events/custom` |
   | `linkServiceURL`, `qrcodeServiceURL`, `latdServiceURL`, `validationServiceURL` | unchanged | unchanged |
3. **New public deep-link API.** The `initSession…` family is **removed**. `+[Branch initialize:]`
   with a `BranchConfiguration` is the entry point, and `requestDeepLinkData:callback:` and its
   siblings replace driving everything through the old session-init calls.
4. **`+setTrackingDisabled:` and `+trackingDisabled` are removed** from the public header and
   from `Branch.m`. Attribution gating is `setConsumerProtectionAttributionLevel:` plus
   `+attributionLevelNone`. Code referencing `Branch.trackingDisabled` will not compile here.
5. **No init status and no session ID.** `BNCInitStatus` and `sessionID` do not exist in
   `Sources/`. Session identity is `randomizedBundleToken` plus `randomizedDeviceToken`, which
   are per install and per device, not per foreground.
6. **No fastlane.** Tests run directly through `xcodebuild` against a first-class
   `BranchSDKTests/` target.
7. **Minimum iOS is 15.0, not 12.0.** Raised for Xcode 27, which rejects a deployment target
   below 15.0 for both simulator and device (`master` still targets 12.0). tvOS is 15.0 too, the
   same Xcode 27 floor. `BranchSDK.xcodeproj`, `Package.swift`, `BranchSDK.podspec`.
8. **The scene callback is `callbackWithParamsAndScene`.** On `master`, `BranchScene`'s
   `initSessionWithLaunchOptions:registerDeepLinkHandler:` passed `(params, error, scene)`,
   resolving the scene from `BNCInitSessionResponse.sceneIdentifier`. Both are gone here.
   `requestDeepLinkDataWithSceneOptions:scene:callback:` on `Branch` takes the same three-argument
   shape. Each scene entry point captures `scene.session.persistentIdentifier` in that request's
   completion block, and the scene is looked up in `connectedScenes` on delivery. The request also
   carries the identifier, only so that a link in one scene cancels that scene's pending
   `/v3/deeplink` requests and those with no scene, not another scene's. A link with no scene, from
   an AppDelegate entry point or the app itself, still cancels every pending one. So links that land
   in two windows at once send two `/v3/deeplink` calls. The callback is stored per scene, keyed by
   the same persistent identifier, so several windows each keep their own; `master` held one
   handler. Results with no scene callback go to the callback of the most recently registered
   scene that still has one, or to the launch-options callback when no scene has one, with a nil
   scene. A scene's callback is removed when the scene disconnects, which takes it out of that
   choice. The callback is non-null and the method has no Swift `async` variant.
9. **`BranchScene` is removed.** `master` routes `scene:continueUserActivity:` and
   `scene:openURLContexts:` through `BranchScene.shared`. Here they are
   `requestDeepLinkDataWithScene:continueUserActivity:` and
   `requestDeepLinkDataWithScene:openURLContexts:` on `Branch`, available on iOS and tvOS. The
   scene-connect method stays iOS-only.
10. **The automatic foreground open calls the stored deep link callback.** On `master`, the
    callback passed to `initSessionWithLaunchOptions:andRegisterDeepLinkHandler:` runs again on
    every foreground, because each foreground re-inits the session. This line keeps that: the
    automatic foreground open calls it with `getLatestReferringParams` (or `@{}` and the error).
    An open has no scene, so it goes where other results with no scene callback go: the most
    recently registered scene callback, or the launch-options callback when no scene has one, with
    a nil scene. No other open calls it: not the attributed open that follows a resolved link, not
    the organic open after a no-link resolve, and not a manual `sendOpen`.
11. **Error codes are public.** On `master`, `BNCErrorCode` is declared in the private
    `NSError+Branch.h`, and the `io.branch.sdk.error` domain is only a string literal. Here the
    `BNCErrorCode` enum and a `BNCErrorDomain` constant are in the public `Branch.h`, next to
    `BNCErrorIsRetryableKey`, so SPM, Xcode framework and CocoaPods apps all see them. Two codes are
    new: `BNCRequestTimeoutError` (1023) and `BNCRateLimitedError` (1024). Four unused codes are
    removed: `BNCNilLogError` (1005), `BNCVersionError` (1006), `BNCInvalidNetworkPublicKeyError`
    (1008) and `BNCODCConversionManagerError` (1021). No remaining code is renumbered.

## How the session state came out

Useful when a stack trace or a blame lands on code that no longer looks like `master`. The rest
of these docs describe the post-merge shape.

- **#1570** removed `initSafetyCheck`.
- **#1603** removed the initialization states and `sessionID`.
- **#1605** added AppDelegate convenience methods wrapping `requestDeepLinkData`
  (`requestDeepLinkDataWithURL:`, `…WithUserActivity:`), replacing direct `continueUserActivity:`
  and `handlePushNotification:` use.
- **#1614** added `BranchConfiguration` plus `+[Branch initialize:]`, superseding the public API
  setters. `BranchConfiguration.m` sits alongside the existing `BranchConfigurationController.m`.
