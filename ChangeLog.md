Branch iOS SDK Change Log
v.4.0.0-beta.4
- Fixed bug - a Spotlight activity was not resolved on a cold launch of a scene-based app via `requestDeepLinkDataWithSceneOptions:scene:callback:`, only via the warm scene and app-delegate entry points. All three entry points (`requestDeepLinkDataWithSceneOptions:scene:callback:`, `requestDeepLinkDataWithScene:continueUserActivity:` and `requestDeepLinkDataWithUserActivity:`) now also send the Branch link a Spotlight activity's identifier carries, which was previously dropped on every one of them.
- Breaking changes:
    * Removed the legacy deep link handlers. Use the `requestDeepLinkData…` APIs added in 4.0.0-beta.3:
               -- `handleDeepLink:` and `handleDeepLink:sceneIdentifier:`
               -- `handleDeepLinkWithNewSession:`
               -- `continueUserActivity:` and `continueUserActivity:sceneIdentifier:`
               -- `application:openURL:options:`
               -- `application:openURL:sourceApplication:annotation:`
               -- `sceneIdentifier:openURL:sourceApplication:annotation:`
    * Removed `notifyNativeToInit`.
    * Removed `registerViewWithParams:andCallback:`, `-[BranchUniversalObject registerView]` and `-[BranchUniversalObject registerViewWithCallback:]`. Log a `BranchEvent` with `BranchStandardEventViewItem` instead.
    * Removed `BranchDeepLinkingController.h` and the `BranchDeepLinkingController` protocol.
    * Removed the constants `BNCRegisterViewEvent`, `BRANCH_REQUEST_ENDPOINT_REGISTER_VIEW`, `BRANCH_REQUEST_KEY_DEFER_INIT_FOR_PLUGIN_RUNTIME` and `BRANCH_CRASHLYTICS_LOW_MEMORY_KEY`.
    * `BNCPreferenceHelper.attributionLevelNone` is now `readonly`. Set the level with `setConsumerProtectionAttributionLevel:`.
    * `requestDeepLinkDataWithSceneOptions:scene:callback:` now takes a non-null `callbackWithParamsAndScene` (`params`, `error`, `scene`) and has no Swift `async` variant.
    * Removed `BranchScene`. Call `requestDeepLinkDataWithScene:continueUserActivity:` and `requestDeepLinkDataWithScene:openURLContexts:` on `Branch` instead.
- Multiple scene support: each scene keeps its own deep link callback, which receives the results of links delivered to that scene together with the scene. A link in one scene cancels only that scene's pending deep link requests. A scene's callback is removed when the scene disconnects.
- The deep link callback is no longer called when the app returns to the foreground without a link. It receives only the results of `requestDeepLinkData…` calls.
- Removed `findExistingInstallOrOpen` and the `@class BranchOpenRequest` forward declaration from the public `BNCServerRequestQueue.h`. `BranchOpenRequest` and `BranchInstallRequest` are removed; sessions are established by `/v3/events/open` and `/v3/deeplink`.
- `BranchConfiguration.checkPasteboardOnInstall` now reads the pasteboard only on a first launch with no link, and sends the pasted Branch link with the first-launch `/v3/deeplink` request.
- App Clip attribution is handed off to the full app again. When an App Clip has saved its data to the `appClipAppGroup`, the full app's install `/v3/events/open` and its first-launch `/v3/deeplink` with no link send the App Clip's bundle ID, install time, link and randomized tokens. The install open also sends `operational_metrics`.
- Fixed bug - an App Clip's install open saved its App Clip data after the link had been cleared, so the full app received no link. The link is now saved before it is cleared.
- A web redirect returned by the server is opened only when its URL is `http` or `https`. Any other scheme is ignored, and the deep link callback still fires.
- `+[Branch initialize:]` now records the SDK version in Firebase Crashlytics under the key `io.branch.sdk.version` when Crashlytics is linked.
- Branch-TestBed adopts the UIKit scene life cycle (`UIApplicationSceneManifest` + `SceneDelegate`), required for the app to launch under Xcode 27 / iOS 27 (`UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption`).

v.4.0.0-beta.3

Upgrade instructions: https://help.branch.io/developer-hub/ios-sdk-4-integration

- Added `BranchConfiguration` object which holds every setting that used to be a Branch setter: API and CDN URLs, EU endpoints, log level and logging callback, request tracing callback, network timeout, retry count and interval, third-party API wait time, attribution level, DMA parameters, allowed schemes, URL patterns to ignore, request metadata, pasteboard check on install, App Clip app group and deep link debug params.
- Added new initialization API `+[Branch initialize:]` to initialize Branch SDK using `BranchConfiguration`. The `initSession…` family is removed. 
- Added `+[Branch updateConfiguration:]` to change the configuration after initialization.
    * Removed the old setters: 
               -- `setBranchKey:`
               -- `setUseTestBranchKey:`
               -- `useEUEndpoints`
               -- `setAPIUrl:`
               -- `setSafetrackAPIURL:`
               -- `setNetworkTimeout:`
               --  `setMaxRetries:`
               -- `setRetryInterval:`
               -- `setSDKWaitTimeForThirdPartyAPIs:`
               -- `addAllowedScheme:`/`setAllowedSchemes:`
               -- `setUrlPatternsToIgnore:`
               -- `checkPasteboardOnInstall`
               -- `setAppClipAppGroup:`
               -- `setDeepLinkDebugMode:`  
               -- `setCallbackForTracingRequests:`.
    * The Branch Key is no longer read from Info.plist. Pass it to `BranchConfiguration`.
- Removed `getInstance`, `getInstance:` and `getTestInstance`. Use `+[Branch sharedInstance]`.
- New deep link APIs replace `initSession…`, `continueUserActivity:` and `handlePushNotification:`:
    * `requestDeepLinkData:callback:`
    * `requestDeepLinkDataWithLaunchOptions:callback:`
    * `requestDeepLinkDataWithURL:` and `requestDeepLinkDataWithURL:sourceApplication:annotation:`
    * `requestDeepLinkDataWithUserActivity:`
    * `requestDeepLinkDataWithUserInfo:`
    * `requestDeepLinkDataWithSceneOptions:scene:callback:`
    * `requestDeepLinkDataWithScene:openURLContexts:` and `requestDeepLinkDataWithScene:userActivity:`
- Added manual open control. `BranchConfiguration.automaticOpenEvents` (default YES). 
- Added API `sendOpen`. If `BranchConfiguration.automaticOpenEvents` is set to `NO`, use this API to send OPEN events manually. 
- Link creation is consolidated into the new `BranchLinkBuilder` class, which takes `BranchLinkProperties`. Remove all overloaded versions of following APIs -
    * `getShortURLWithLinkProperties:`
    * `getLongURLWithLinkProperties:`
    * `getSpotlightURLWithParams:`
    * `getShortURL…`
    * `getLongURL…`, 
    * `getLongAppLinkURL…` 
    * `getSpotlightUrlWithParams:` 
- Added Swift async wrappers via `NS_SWIFT_ASYNC_NAME` to APIs.
- Replaced `setIdentity:` / `setIdentity:withCallback:` with `setUserAlias:completion:`.
- Removed `setTrackingDisabled:` and `trackingDisabled`. Use `setConsumerProtectionAttributionLevel:` with `BranchAttributionLevelNone`, and check with `+[Branch attributionLevelNone]`. 
- Replaced `setDMAParamsForEEA:AdPersonalizationConsent:AdUserDataUsageConsent:` with the `BranchDMAParameters` class and `setDMAParameters:`.
- Removed `limitFacebookAttribution` and `disableAdNetworkCallouts:`.
- Raised the minimum iOS and tvOS deployment target to 15.0 (`BranchSDK.xcodeproj`, `Package.swift`, `BranchSDK.podspec`). Xcode 27 refuses to build the Xcode project or a CocoaPods integration below 15.0.

v.3.14.2
— Fixed crash for malformed or nil strings coming from pasteboard or spotlight.

v.3.14.1
— Added check for `_branch_referrer` query param in third-party/redirected links.

v.3.14.0
— Added APIs `disableNextForegroundForTimeInterval:`, `disableNextForeground` and `resumeSession` to disable and resume automatic tracking of `OPEN` events. These are experimental APIs. Please refer to warning message in API documentation/comments.

v.3.13.3 
— Fixed Bug - Missing Apple Attribution Token in Install Requests (impacted versions: 3.13.0 - 3.13.2).

v.3.13.2 
— Suppressed deprecated StoreKit API warnings. These APIs will be replaced with StoreKit 2 APIs in upcoming releases.
— Added defensive fix to improve reliability of NSInvocation calls.
— Added some additional debug logging API.

v.3.13.1
- SDK Request Queue will not cache request objects failed with Https Response Codes - 1xx, 2xx, 3xx and 4xx.
- Fixed bug - SDK will send odm_info if Consumer Protection Attribution Level is not set or is set to Full.

v.3.13.0
- Added API 'setAnonID' to set custom Meta Anon ID for the current user.
- Added API 'setSDKWaitTimeForThirdPartyAPIs' to set time for which SDK will wait for fetching data from third-party APIs, such as ODM info and Apple Attribution Token.
- Removed apple_receipt and apple_testflight params from the Server Requests.

v.3.12.2
- Fixed bug where error object was not being forwarded when receiving error from service.
- Fixed bug with Advanced Compliance and Integration Validator.
- Added param 'operational_metrics' in v1/install request.

v.3.12.1
- Fixed bug - SDK crashes when Meta AEM query param `al_applink_data` is empty.

v.3.12.0
- Added browser experience for apps that have opted in. WebURL will open in in-app browser if app is linked with SafariServices.framework otherwise it will open in external browser.

v.3.11.0
- Added Google ODM Event Data support. SDK will fetch, cache and send ODM event data with v1/install and v1/open requests for 180 days.
- Added new API `setODMInfo:andFirstOpenTimestamp` to set ODM Event data and first open timestamp if app developer wants to set it instead of SDK.

v.3.10.0
- Added new API `setSafetrackAPIURL` for setting custom safetrack URL.
- Fixed Bug - Clear initial referrer after init.

v.3.9.1
- Fix for the warning 'Missing header files from umbrella header' when integrating BranchSDK into a hybrid app using SPM.

v.3.9.0
- Integration Validator 2.0 - Improved integration validator to provide references to how to fix when a check fails, export logs from the app and invoke it using query parameter
- Fixed Integration Validator crash when URIs and bundle ids from the server are empty.
- Fixed Init Race for Push notifications
- Fixed issue which was not sending linking request when tracking is disabled and app is launched via spotlight results.
- Added test apps for Mobileboost.
- Added GHA for Mobileboost.
- Fix for early branch init on install.
- Fixed compilation error for enableLoggingAtLevel API when used without callback.

v.3.8.0
- Added new `BranchAdvancedLogCallback` which contains request and response data for Branch network requests
- Added ability to set Consumer Protection Attribution Level through the `branch.json` file

v.3.7.0
- Added `setConsumerProtectionAttributionLevel` for controlling attribution data collection
- Deprecated `setTrackingDisabled` in favor of `setConsumerProtectionAttributionLevel(NONE)`

v.3.6.5
- Removed on-disk caching and replay of server request objects.

v.3.6.4
- Added 'branch_sdk_request_unique_id' and 'branch_sdk_request_timestamp' to post params of all the SDK requests.

v.3.6.3
- Fix for duplicate events created from archived request queue on disk.

v.3.6.2
- Fix for issue which was sending an extra open request on cold app launch. 
- Updated fix for cold link launch when using deferred initialization and an AppDelegate only app.

v.3.6.1
- Fixed issues where external_intent_uri was incorrectly set in certain cases

v.3.6.0
- Fixes intermittent issue with universal links on cold opens

v.3.5.1
- Minor logging improvement

v.3.5.0
- Add additional logging
- Update setRequestMetadata signature to use NSString

v.3.4.4
- Fix for rare case where Branch events were duplicated
- Fixed script in "Run Script" phase of static framework targets

v.3.4.3
- Fix push notifications when app is backgrounded and the app uses `handlePushNotification` instead of `handleDeeplink`

v.3.4.2
- Fix tvOS when using SPM

v.3.4.1
- Fix cold link launch when using deferred initialization and an AppDelegate only app.
- Fix cocoapods privacy manifest collision.
- Fix error recovery serialization.
- Update logs with more appropriate log levels.
- Pass back underlying Network NSErrors that cause the SDK to give up.

v.3.4.0
- Added support for setting the Branch API base URL through the `branch.json` file.

v.3.3.0
- SDK behavior change to fix a race condition when opening a closed app with a link. In some apps, this race condition could cause the occasional loss of link data.
 
When opening a closed app with a link, the Branch SDK will no longer attempt to merge the app open and link arrival lifecycle events. Apps will now get called on "app open" and on "link arrival", which are often very close together. If your app ignores callbacks with no link data, then this change should be transparent.

v.3.2.0
- Add support for setting DMA compliance parameters.
- Update logging to allow a custom callback so clients may reroute Branch Logs to their logging infrastructure.
- Update logging to use `os_log` private by default.
- New custom server URL API. When set the SDK will always use this endpoint, the Privacy Manifest should be edited to match.
- Update cocoapods, frameworks and tests to use SPM layout.
- Fix crash when using pre-built xcframework on iOS 12
- Improve Swift compatibility by removing API variations that differ only by an NSError.

v.3.1.0
- Fix tuist SPM integration when using external by switching to a more typical SPM layout.

Note this release is only being deployed to the SPM repo to unblock tuist users. A follow up release will address compatibility between this bugfix and other integration methods. 

v.3.0.1
- Fix organic open when app is already running in background.

v.3.0.0

- Add a Privacy Manifest for the Branch SDK. App developers may need add an App level Privacy Manifest for data they collect and pass into the Branch SDK.
    - Known Issue: When using cocoapods without the `use_frameworks!` option, the build can fail with a duplicate privacy manifest error. Workaround is to manually merge privacy manifests.
- Add support for a tracking domain. When Ads tracking is enabled, the SDK sends event calls to a tracking domain.
- iOS 12 is now the min version
- Xcode 15 is now the min version
- Fix short URL creation via a sharesheet when tracking is disabled
- Add macCatalyst checks
- SetIdentity and Logout are now handled device side
- Remove deprecated code and some data minimization
    - Cross Platform ID
    - Credits and Referrals
    - Close requests
    - Facebook App Links
    - pre-iOS 14 tracking status. This is always `false` on recent iOS versions.
    - Tune data upgrade check
    - v1 Branch Events, all events are now v2 Branch Events
    - pre-iOS 10 locale support
    - Device carrier. This was used for fraud analysis, but is no longer available on new iOS versions.

v.2.2.1
 
Branch iOS SDK 2.2.1 adds parameter for current SKAN 4.0 Window in /v1/open and /v2/event requests.

- SDK-1982 - SKAN Simplification DB updates

v.2.2.0
 
Branch iOS SDK 2.2.0 adds the ability to include developer ID in installs and a new method to change the Branch API base URL.

- SDK-1944 - Add Developer ID to v1/install
- SDK-1755 - Remove old Apple Search Ads APIs
- SDK-1934 - Expose a public method to change the Branch API base url

v.2.1.2

Branch iOS SDK 2.1.2 adds additional support for Meta AEM links. It also includes some bug fixes and debugging improvements.

- SDK-1796, SDK-1797 and SDK-1906 additional support for Meta AEM links
- SDK-1908 Xcode 14.3 warns on C functions with empty parameter lists
- SDK-1747 macCatalyst SKAdNetwork crash on older devices
- SDK-1893 SKAdNetwork additional logging and safety checks


v.2.1.1

Branch iOS SDK 2.1.1 contains changes to how URL query parameters, like GBRAID and GCLID, are parsed and stored as well as a small fix for Mac Catalyst.

- SDK-1800 - Extract GBRAID & GCLID from Branch referred uri/url
    * Added new class to parse valid query parameters from URLs and append them to requests.
- SDK-1747 - Added if available check for SKAN on Mac Catalyst

v.2.1.0

Branch iOS SDK 2.1.0 contains improvements to testing and plugin support (Unity, RN, etc). Most clients will see no change. 

- SDK-1831 - Improved branch.json support
    * Support for logging via `enableLogging`.
    * Removed old Apple Search Ads support.
    * Support for deferred SDK initialization. This allows improved plugin lifecycle support.
- SDK-1802 - Fix tvOS warnings.
- SDK-1774 - Update Branch TestBed UI.

v.2.0.0

Branch iOS SDK 2.0.0 fixes longstanding issues with the umbrella header and project layout.
Although the code is largely unchanged, this changes the SDK name from Branch to BranchSDK.
Clients will need to update all import statements from `import Branch` to `import BranchSDK`.

- SDK-1329 - SDK umbrella header fix
- SDK-1758 - Add gbraid timestamps to calls
- SDK-1663 - Revert thread queue priority to avoid a potential priority inversion

v.1.45.2
- SDK-1741 Fix SKAN error handling on iOS 15.4

v.1.45.1
- SDK-1724 Branch SDK returns an error "SKANErrorDomain Code=10" in initSession function - Fix

v.1.45.0
- SDK-1659 SKAN 4.0 Support 
    * Support for coarse-grained conversion value
    * Support for multiple conversion window
    * Support for locking conversions in SKAN windows
    * Added calls to updatePostbackConversionValue on Branch Open events 

v.1.44.0
- SDK-1658 Add Support for VIEW_AD, INITIATE_STREAM, COMPLETE_STREAM and all V2 Events as Standard events
- SDK-1480 [iOS 16] UIPaste Support for NativeLink Flow 
    * Added API 'passPasteItemProviders'
    * Added class 'BranchPasteControl'
- Requires Xcode 14+
- Known Issues:
    * Integration with Carthage fails for tvOS.

v.1.43.2
- SDK-1625 Fix rare crash when used with Adobe Launch
- Update developer id handling logic

v.1.43.1
- SDK-1461 Updates to GBRAID handling
- Updated podspec to include LinkPresentation.framework

v.1.43.0
- SDK-1382 Added new methods to create Branch QR codes
   * getQRCodeAsData()
   * getQRCodeAsImage()
   * showShareSheetWithQRCodeFromViewController()
- SDK-1348 Support for new SKAN API
   * updatePostbackConversionValue()

v.1.42.0
- SDK-1168 Fixed bnc.lt from showing in the share sheet
- SDK-1383 Added helper method for adding LPLinkMetadata to share sheets 

v.1.41.0
- SDK-1189 Added API for plugin support

v.1.40.2
- CORE-2502 Fix serialization issue

v.1.40.1
- CORE-2463 workaround server side issue with inconsisent response payload.

v.1.40.0

- CORE-1589 Add support for LPLinkMetadata on share sheets. 

```objective-c
    // LPLinkMetadata example
    if (@available(iOS 13.0, macCatalyst 13.0, *)) {
        LPLinkMetadata *tempLinkMetatData = [[LPLinkMetadata alloc] init];
        tempLinkMetatData.title = @"Branch URL";
        UIImage *img = [UIImage imageNamed:@"Brand Assets"];
        tempLinkMetatData.iconProvider = [[NSItemProvider alloc] initWithObject:img];
        tempLinkMetatData.imageProvider = [[NSItemProvider alloc] initWithObject:img];
        shareLink.lpMetaData = tempLinkMetatData;
    }
```
See https://developer.apple.com/documentation/linkpresentation/lplinkmetadata?language=objc

- CORE-1577 and CORE-1946. Use NSKeyedUnarchiver secureCoding on iOS 12+

- CORE-1628 Update Crashlytics to FIRCrashlytics

- CORE-1258 Rename device_fingerprint_id and identity_id to better reflect function. Fingerprinting was removed long ago.

- CORE-2206 Remove credit related methods. The feature has been deprecated and the supporting services will be decommissioned.

v1.39.4
- CORE-2088 Add support for deferred deeplinks via pasteboard. This is not enabled by default.
- CORE-1950 Record install referrer

v1.39.3
- CORE-1893 Add timeout to Apple attribution token. Some users are reporting the call can hang.

v1.39.2
- CORE-1768 Add 'handleATTAuthorizationStatus' method to monitor ATT prompt performance.

Pass the AppTrackingTransparency authorization status from the callback of ATTrackingManager.requestTrackingAuthorization.
Before prompting the user, check that ATTrackingManager.trackingAuthorizationStatus is notDetermined.

v1.39.1
- CORE-1769 Fix podspec AdServices.framework issue. This addresses a crash on launch for older iOS versions.

- CORE-1766 First time opt in indicator. Reduces load on the server.

v1.39.0 - March 4, 2021

- CORE-1715 Check AppTrackingTransparency status. The Branch SDK does not prompt the user, however it does check what the current ATT authorization status is. This provides more clarity into why IDFA is not authorized.

- CORE-1575 Add support for AdServices.framework and the Apple Attribution Token. For cocoapods, AdServices.framework is included by default. For other integration options, you should include the AdServices.framework.

- CORE-1711 Reduce default SKAN timeout per FB request.

- CORE-1753 Remove a debug log message to address security scanner false alarm.

v1.38.0 - Feb. 10, 2021

- CORE-1608 Switch to semantic versioning.

- CORE-1677 Add a static xcframework. The pre-built static xcframework is Branch_static.zip attached to the github release page. Note that tvOS does not support static frameworks.

- CORE-1626 Remove some non-inclusive terms.
  * The method 'addWhiteListedScheme' is now named 'addAllowedScheme'
  * The method 'setWhiteListedSchemes' is now named 'setAllowedSchemes'

- SDK-1111 The method to obtain last attributed touch data now includes an NSError in the completion block.

```objective-c
- (void)lastAttributedTouchDataWithAttributionWindow:(NSInteger)window completion:(void(^) (BranchLastAttributedTouchData * _Nullable latd, NSError * _Nullable error))completion;
```

- SDK-1106 Remove old data transfer code. Addresses a potential crash.

v0.37.0 - January 20, 2021

- CORE-1198 Remove some non-inclusive terms.
  * The method 'blackListURLRegex' is now named 'urlPatternsToIgnore'.

- CORE-1521 Add API to attach Facebook partner parameters to Branch install, opens and events. See Facebook's documentation on advanced matching for details on valid parameters.

- CORE-1316 Add support for xcframework.
  * Branch.xcframework has replaced Branch.framework. iOS and tvOS are both included in the same xcframework. 
  * The pre-built xcframework is Branch.zip attached to the github release page.
  * Carthage integrations require the '--use-xcframeworks' flag. This feature is not yet in the general carthage release, you will need to install carthage from source.

- Thread safety improvement to server performance metrics. Thanks benski!

v0.36.0 - November 11, 2020

- CORE-1185 Enable an App Clip to share data with the Full App
  * This optional feature requires the client to setup an app group and provide the app group id to the Branch SDK. 
  * Full documentation for this feature will be available on the Branch docs site next week.

- CORE-1184 Address security scanner warnings by removing variadic log methods, log to file and programmatic breakpoints. If you are directly using these Branch debug and log features, you will need to update your code.

- SDK-953 Support SDK configuration via json file.  This improves support for platforms such as React Native and Cordova.

- CORE-1354 Reduce SDK network traffic by omitting close calls by default.

- SDK-1076 Log the server request id to help debug request issues.

v0.35.1 - October 6, 2020

- INTENG-11208 Bug fix.  It is possible to block all network calls if the user never opts in.  This leads to link resolution reliability issues.

v0.35.0 - August 24, 2020

- With iOS 14, IDFA is only available if the app requests permission from the end user via the AppTrackingTransparency framework. The Branch SDK will not ask for it.

- AdSupport is no longer included by default with Cocoapods.  This fixes an app submission issue for apps that cannot contain IDFA.

- INTENG-10312 iOS 14 introduces an API that conflicts with a Branch API.  Refactor BranchCSSearchableItemAttributeSet init.

- CORE-1146 Build dynamic, static and tvOS frameworks.  Previously we only built the dynamic framework for Carthage. These prebuilt frameworks can be found in 'carthage-files/output/'

- CORE-1166 Add nullability to BranchCSSearchableItemAttributeSet

- SDK-449 Add support for Swift Package Manager

- CORE-1209 Add optional SKAdNetwork support. If configured on the Branch Dashboard, the SDK can call SKAdNetwork on installs, opens and events.

- Known issues:
  * Framework import warnings in Xcode 12.  We need to refactor our unit test host app.
  * SPM does not support tvOS.  We need to refactor some classes.

- v0.34.0
* _*Master Release*_ - June 1, 2020
  * SDK-989 tvOS support
  * SDK-1004 clarify LATD API description
  * SDK-977 remove CircleCI
  * SDK-989 correct error message when disable tracking is enabled

- v0.33.1
* _*Master Release*_ - April 16, 2020
  * SDK-957 Carthage missing BranchScene.h

- v0.33.0
* _*Master Release*_ - April 9, 2020
  * SDK-938, SDK-937, SDK-934 Logging API updates
  * SDK-870 Deeplink handler with UIScene
  * Xcode 11+ is now required.  Apple will no longer accept submissions from older versions.

- v0.32.0
* _*Master Release*_ - March 26, 2020
  * SDK-842 - disableAdNetworkCallouts
  * SDK-777 - BranchEvent logEvent with callback
  * SDK-114 - remove cert pinning
  * SDK-422 - replace MD5 with SHA256 for caching objects. Prevents security scanner false alarms.
  * INTENG-8758 - restore previous behavior of always returning on main

- v0.31.4
* _*Master Release*_ - Feb 3, 2020
  * INTENG-8456 Sharesheet placeholder URL override.  Allows more customization of iOS 13 sharesheet preview header.

- v0.31.3
* _*Master Release*_ - Dec 30, 2019
  * SDK-720 Critical fix regarding session initialization when app starts from background.

- v0.31.2
* _*Master Release*_ - Dec 18, 2019
  * SDK-717 Critical fix for breaking server side change. 0.31.0 and 0.31.1 are affected.

- v0.31.1
* _*Master Release*_ - Dec 17, 2019
  * SDK-716 Fix first run issue with logEvent

- v0.31.0
* _*Master Release*_ - Dec 11, 2019
  * SDK-562 Add fields for Tune compatibility.  Carrier name, connection type, cpu type.
  * SDK-667 Add fallback for disabled module support.  C++ compatibility.
  * SDK-696 BranchEvent safety improvement.  Thanks bryanmontz!
  * SDK-104 Add APIs for plugin support.

- v0.30.1
* _*Master Release*_ - Dec 3, 2019
  * SDK-679 Call FB SDK on the main thread

- v0.30.0
* _*Master Release*_ - Nov 13, 2019
  * SDK-513 update Apple Search Ads behavior and API
  * SDK-614 last attributed touch API now accepts attribution window
  * SDK-605 add blacklist url configuration
  * SDK-608 remove deprecated Safari cookie matching
  * SDK-598 fix potential race condition on SDK init
  * SDK-603 fix Carthage build from source
  * SDK-554 fix Swift getInstance nullability
  * SDK-450 fix object serialization error

- v0.29.3
* _*Master Release*_ - Oct 16, 2019
  * SDK-594 fix Tune data check

- v0.29.2
* _*Master Release*_ - Oct 16, 2019
  * SDK-550 add Tune data check

- v0.29.1
* _*Master Release*_ - Oct 4, 2019
  * SDK-517 fix nullability warnings

- v0.29.0
* _*Master Release*_ - Sept 26, 2019
  * SDK-479 CPID and LATD support
  * INTENG-7291 fix potential keychain deadlock
  * INTENG-7729 fix race condition on slow startup

- v0.28.1
* _*Master Release*_ - Sept 06, 2019
  * Fix release script merge failure.

- v0.28.0
* _*Master Release*_ - Sept 06, 2019
  * SDK-238 Add Standard Event alias
  * INTENG-7505 Remove UIWebView and replace with WebKit
  * SDK-495 Cocoapods includes iAd by default
  * SDK-261 Remove optional Fabric integration
  * SDK-301 Remove redundant Apple Search Ads Debug
  * SDK-208 Collect install receipt
  * SDK-399 Fix for proxies
  * SDK-415 Fix for network retries

- v0.27.1
* _*Master Release*_ - June 03, 2019
  * INTENG-6187 Fix potential crash due to unexpected key type

- v0.27.0
* _*Master Release*_ - April 24, 2019
  * SDK-270 Allow short link creation while privacy is enabled
  * Fix swift example and cleanup release scripts

- v0.26.0
* _*Master Release*_ - March 26, 2019
  * SDK-175, SDK-176 new standard events for FB and TUNE
  * SDK-234 Improve handling of non-branch links while app is in foreground
  * SDK-150 circleCI support
  * Carthage prebuilt binary is now built with Xcode 10 and is no longer compatible with old Xcodes.

- v0.25.11
* _*Master Release*_ - January 18, 2019
  * DOCS-420 improve referral documentation
  * SDK-92 disable certificate pinning by default

- v0.25.10
* _*Master Release*_ - December 12, 2018
  * SDK-76 Fix exception on SDK misconfiguration.
  * Fix Validator Error (#892)

- v0.25.9  
* _*Master Release*_ - November 29, 2018
  * DEVEX-826 Fix Unit Tests
    - Fix blacklist unit test.
    - Removed Swift 3 reference.
  * Update project for Xcode 10.1
  * Updated header doc and README for openURL:options: use. (#889)

- v0.25.8
  * _*Master Release*_ - October 25, 2018
  * GH-873-Make-BranchCSSearchableItemAttributeSet-Public (#888)
    - Made the BranchCSSearchableItemAttributeSet header public.
  * DEVEX-808 Change the api.branch.io endpoint to api2.branch.io (#884)

- v0.25.7
  * _*Master Release*_ - October 22, 2018
  * DEVEX-861 Fix inconsistent unit tests. (#882)
    - Fixed tests that were intermittently failing due to presumed app state.
  * DEVEX-850 iOS 12 Background Networking Change (#881)
    - Handle new iOS network error that can happen when the app is activated but not fully in foreground yet.
  * DEVEX-837 Updated the SDK to use secure coding.
    - The SDK now conforms to NSSecureCoding everywhere.
  * Add include BranchCSSearchableItemAttributeSet to Branch.h closing GitHub issue #873 (#877).
  * INTENG-4289 Fixed crash on validateSDKIntegration() (#874).
    - This crash could occur only when using the `validateSDKIntegration` method.
    - A null server response could cause a crash.

- v0.25.6
  * _*Master Release*_ - October 1, 2018
  * Fixed a case when a session call back could happen with empty data.
  * DEVEX-816: Fixed JSON encoding of special characters. This could prevent sessions that were
    associated with a Facebook login from working correctly.
  * Fixed some unit test failures largely due to iOS 12 threading.

- v0.25.5
  * _*Master Release*_ - September 14, 2018
  * Added Apple Reminders as a scraper to prevent deferred linking (DEVEX-775).
  * Fixed some Infer code analyzer warnings (DEVEX-774).
  * iOS 12 Preparation (DEVEX-739).
    - Updated project for iOS 12 / Xcode 10.
    - Updated the keychain test.
    - Use pods for OCMock instead of frameworks for compatibility.
  * Fix potential crash bug with activity string.
  * Made the session callback block publicly settable for more flexible app integrations.
  * Updated the documentation as needed.

- v0.25.4
  * Release preparation - September 11, 2018

- v0.25.3
  * _*Master Release*_ - August 13, 2018
  * Fixed an occasional double app open from being sent to Branch.
  * Warning: Fabric no longer distributes third party kits like Branch. If you used Fabric to
    integrate and update the Branch SDK, use one of the other methods for integrating Branch
    as described [here, in our online documentation.](https://docs.branch.io/pages/apps/ios/#install-branch)

- v0.25.2
  * _*Master Release*_ - August 3, 2018
  * IDFA is no longer sent when in debug mode for v2/events. DEVEX-685
  * Some tests were updated for spotlight and v2/events.

- v0.25.1
  * _*Master Release*_ - July 12, 2018
  * Fixed some documentation inconsistencies, fixed some compile warnings, and updated the unit tests.
  * Send instrumentation times for Apple Search Ads (DEVEX-594).
  * Prevent strong match controller crash on iOS 10 (DEVEX-515).
  * Added a Branch SDK integration validator.
    - See usage instructions in the README file: [Integration Validator](https://github.com/BranchMetrics/ios-branch-deep-linking/blob/master/README.md#test-your-branch-integration).
  * Clean up source for sharing between projects (DEVEX-332).
  * Updated the podspec to add SafariServices for `without-IDFA` subspec.
  * Updated unit and UITests to simplify testing.

- v0.25.0
  * _*Master Release*_ - May 3, 2018
  * Reorganized project as minimally as possible to make using unit and functional test apps much easier.
    - Simplified the Branch-TestBed project by removing CocoaPods dependencies needed for unit tests.
      * The Branch-TestBed now has just a .xcodeproj file now, the .xcworkspace has been deleted.
    - Moved the unit tests to ./Branch-SDK-Tests so they can be easily included in other projects.
      * The testing framework dependencies are now included as regular frameworks located in
        Branch-SDK-Tests/Vendor.
  * Added an example of Adjust revenue event tracking in TestBed-Swift.

- v0.24.2
  * _*Master Release*_ - April 21, 2018
  * Fixed a bug where a opening a blacklisted URI scheme would cause an HTTP status 400 for each
    Branch open until the app was opened with a universal link (DEVEX-341).
    - After opening a blacklisted scheme, the app would not open other schemes until a https URL was opened.
    - Added code that clears the blacklisted URL after sending the regex pattern to the server.
    - The matching regex is now sent in `external_intent_uri` rather than `universal_link_url`.
    - Removed an old NSLog from debugging.
  * Added `BNCProductCategoryAllCategories(void)` and `BNCCurrencyAllCurrencies(void)` convenience functions.
  * Updated the Info.plist URI scheme filter and clarified documentation (DEVEX-343).
    - Updated our URI scheme filter that finds the URI scheme for the app.
    - Updated the documentation to clarify that the partner's app URI should be the first URI.
    - This clarifies GitHub issue #825.
  * Added code snippets that demonstrate Adjust reattribution in the Swift-TestBed demo app (ATAN-523).
  * Made sure that Foundation/Foundation.h is always imported first (DEVEX-333).
  * Fixed a crash bug in the Swift-TestBed example app (DEVEX-327).

- v0.24.1
  * _*Master Release*_ - April 5, 2018
  * Updated the SDK for Xcode 9.3 and Swift 4.1.
  * Fixed the new warnings.

- v0.24.0
  * _*Master Release*_ - April 3, 2018
  * Added the ability to disable user tracking (#794, DEVEX-242). This is useful for GDPR compliance.
    - Added `setTrackingDisabled` and `trackingDisabled` methods to the Branch class to set and query the tracking state.
    - Added the `BNCTrackingDisabledError` error code that's returned to callbacks when tracking is disabled.
    - Added a 'Do not track' option to UITestBed.
    - Updated the SDK so that deep links can be opened even when 'no tracking' is set.
    - Updated documentation.
  * Fixed some code analyzer warnings.
  * Added SMS as a link scraper when sharing.
  * Fixed some unit tests and updated pods.

- v0.23.5
  * _*Master Release*_ - March 27, 2018
  * Added a field to set an email subject without adding it as a link parameter.
    - The field is BranchShareLink.emailSubject.
    - This is analogous to the similar Android option.
    - Updated the Branch code to use the newer `activityViewController:subjectForActivityType:`
      delegate as well as support the old style set-undocumented-option-on-view-controller way.
    - Setting an email subject for Gmail is still broken. This is a Gmail problem and I've
      filed an issue with Gmail (GitHub #789).
  * After sharing a link in Skype, the link would open in the app as if a deferred deep linking had
    happened (DEVEX-278, GitHub #793).
    - Fixed this so that Skype content scraping doesn't trigger a deferred deep link.
  * Don't print expected HTTP status 404 error pages because it looks like an error (GitHub #800).
  * Fixed Airdrop of a URL scheme link open (INTENG-4106).
  * Fixed a Fabric share content event bug.

- v0.23.4
  * _*Master Release*_ - March 16, 2018
  * Made sure v2 events for sharing and content view were being sent.
  * Added rewards testing to the UITestBed app.
  * Made sure that `BNCNetworkService` network sessions are deallocated.
  * Silenced some code analyzer warnings GH-#795, #796.

- v0.23.3
  * _*Master Release*_ - March 13, 2018
  * Prevent a recursive call when locating the Branch preferences directory.

- v0.23.2
  * _*Master Release*_ - March 7, 2018
  * Updated the CocoaPod podspec for compatibility with frameworks when Branch is used as a dependency.

- v0.23.1
  * _*Master Release*_ - March 6, 2018
  * Removed test features.
  * Added more URL black list tests.
  * Added more analyzer checks.

- v0.23.0
  * Added URL Black List for sensitive URLs (DEVEX-164).

    Set this property to prevent URLs with sensitive content such as oauth tokens,
    passwords, login data, and other data from being transmitted to Branch.

    The Branch SDK already ignores login URLs for Facebook, Twitter, Google, and most oauth
    security URLs, so it's usually unnecessary to set this parameter yourself.

    Set this parameter with any additional URLs that should be ignored by Branch.

  * Added an SDK integration validator.

    Use the SDK integration validator to check that you've added the Branch SDK and handle
    deep links correctly when you first integrate Branch into your app.

    To check your integration, add the line:

    ```
    [[Branch getInstance] validateSDKIntegration];
    ```

    in your `application:didFinishLaunchingWithOptions:` method in your app delegate. Then run your
    app and follow the instructions.

    This is for testing in development only! Make sure you remove or comment out this line of code in
    your release versions.

    See [SDK Integration Validator](https://docs.branch.io/pages/resources/validation-tools/#overview_1) for more information.

  * Added a Deeplink Routing Validator

    Append validate=true to your Branch links to test and verify if they route the user
    to the correct content.

    See [Deeplink Validator](https://docs.branch.io/pages/resources/validation-tools/#overview_1) for more information.

  * Updated TestBed-Swift icons to differentiate it from the other test apps.
  * Updated PodSpec for new CocoaPod static frameworks flag (GH-782).
  * Added Crashlytics to TestBed-Swift (DEVEX-114).
  * Robustly read `identity_id` as a string to prevent a crash (GH-783).
  * Transmit app install/update dates to server for app install/open attribution (DEVEX-58).
  * Create the Branch directory in a more thread safe way (INTENG-4097).

- v0.22.5
  * _*Master Release*_ - January 12, 2018
  * Added the `rating` field to the `BranchUniversalObject`.

- v0.22.4
  * _*Master Release*_ - January 3, 2018
  * Fix for crash when the application delegate does not have a window variable.

- v0.22.3
  * _*Master Release*_ - December 29, 2017
  * Fixed the static library build.

- v0.22.2
  * _*Master Release*_ - December 29, 2017

- v0.22.1
  * Flattened the Branch Universal Object dictionary to be fully compatible with Android.

- v0.22.0
  * Apple search ads weren't timing out on iPad during initialization.
    - This could block Branch initialization when Search Ad attribution was turned on.
  * Fixed a deadlock found in iOS 9.3 / iPhone 5s.
  * Added the `[UIViewController bnc_currentViewController]` as a category.

- v0.21.16
  * _*Master Release*_ - December 18, 2017
  * Fixed the BranchUniversalObject for v2-events & updated the UITestBed. (#768)
  * Fixed update / install tracking when app installed but not run for a while. (#763)
  * Added some code for Will's AppsFlyer integration in the Swift test bed. (#767)
  * Added `limit_facebook_tracking` to allow developers to opt-out of Facebook app tracking (AIS-417).
  * Moved the forward declaration of `[NSLocal countryCode]` so that it doesn't interfere with
    newer Swift compilations.

- v0.21.14
  * _*Master Release*_ - December 8, 2017
  * Added a unit test for correct app dates for update / install checking.
  * Fixed an incorrect deprecation message for BranchUniversalObject indexing.
  * Updated the documentation for BranchUniversalObjects and BranchEvents.
  * Updated link sharing for iOS 11.2 notepad.

- v0.21.13
  * Fixed the Carthage library build.

- v0.21.12
  * Fixed a crash bug in TestBed-Swift due to a renamed storyboard (AIS-430).

- v0.21.11
  * Fix CoreSpotlight defines for old iOS version support.

- v0.21.10
  * _*Master Release*_ - November 20, 2017
  * Fixed a public header for the static library.

- v0.21.9
  * _*Master Release*_ - November 20, 2017
  * Fixed some merge conflicts.

- v0.21.8
  * _*Master Release*_ - November 20, 2017

- v0.21.5
  * NOTE: There is a known crash bug when sharing a Branch link via the Slack activity.
    - Slack is aware of this crash and is working to fix it. It is an intermittent crash in iOS 11.
    - The crash is in `-[NSExtension _completeRequestReturningItems:forExtensionContextWithUUID:completion:]_block_invoke ()`
  * Updated comments.
  * Fixed a race condition in the preference helper.
  * Added a deep link key to the Testbed example to be more compatible with the Android version.

- v0.21.3
  * Fixed an occasional crash when sharing a Branch link to Slack. The crash only occurred on some versions of iOS.
  * Updated TestBed-Swift to Swift 4 and added a bunch of third party integrations.
  * Added BranchWillStartSessionNotification / BranchDidStartSessionNotification Branch session notifications.
  * Added a Branch delegate with optional delegate methods.
  * Better Spotlight: Added a better interface to listing your application's content on Spotlight.
    [See the updated Spotlight documentation.](https://github.com/BranchMetrics/ios-branch-deep-linking#list-content-on-spotlight)

- v0.21.2
  * Update README.md to use proper Swift syntax.
  * Better debugging messages for requests.
  * Added an event picker for v2-event testing in the TestBed.

- v0.21.1
  * Fixed some annoying compile warnings.
  * Made module support optional.

- v0.21.0
  * Added v2-event support.
  * Updated readme.md to include instructions for building a project withBranch as a sub-project.
  * Suppressed more unnecessary compatibility warnings.
  * Testbed-Swift now has many more third party integrations.

- v0.20.3
  * _*Master Release*_ - November 9, 2017
  * Logging not persisted.

- v0.20.2
  * _*Master Release*_ - October 18, 2017
  * Fixed Carthage build for the new version of Carthage.
  * Added the `BNC_API_PINNED` flag to disable cert pinning. Not recommended.
  * Added pragmas to silence availability warnings (GH #733, #735).
  * Share sheet fixes:
    - Allow UIBarButtonItem or UIView as share presentation anchor (AIS-360 AIS-376).
    - When a share sheet is cancelled, it now correctly doesn't report as completed (AIS-395, GH-#736).
  * Bug fix for automatic deeplinking controller:
    - To support old and new API for automatic deeplinking Controller, there are two types of value
      existed in deepLinkControllers dictionary: BNCDeepLinkViewControllerInstance and UIViewController.
      The variable `branchSharingController.deepLinkingCompletionDelegate = self` was set before
      checking type of the `deepLinkControllers`' value.

- v0.19.5
  * _*Master Release*_ - September 29, 2017

- v0.19.0
  * Fixed duplicate URL being copied when a link is copied to the clipboard in iOS 11.
  * Changed the use of `typeof` to `__typeof`, for stricter compiler options.
  * The SDK now send the Apple Search Ad attribution only when it changes (DLA-969, #723).
  * Add local ip address to returned device info (AIS-341).
  * Added `UITestBed`, a test app more suited to automated UI tests.
  * WebviewExample updates. The example now shows:
    - How to deep link from a web page in a WKWebView back into the app.
    - How to navigate forward and back with a Branch link in a WebView.
    - How to use Fastlane with the Branch SDK.
    - The code is updated for Swift 4.0 / Xcode 9.0.
  * Fixed a number of warnings generated from strict compiler checking (GH-#719).
  * Branch when generating a Branch link with an alias, identityID is included in the params (INTENG-3725).
    - This makes Branch link referrals work.
    - Generating an aliased Branch link may result in a long link being generated where a short link
      was generated before.
  * The SDK now uses modules instead of a module map for better Swift integration.

- v0.18.8
  * _*Master Release*_ - September 13, 2017

- v0.18.6
  * Fixed TestBed-Swift for Xcode 9 (but not upgraded to Swift 4 yet).
  * Fixed some thread safety and iOS 11 bugs.

- v0.18.3
  * Fixed query string parsing for iOS 7 and added more tests.

- v0.18.2
  * Language and locale were reported wrong (GH-#707).
  * Getting the user agent in iOS 7 would stall initialization sometimes.

- v0.18.1
  * Update Apple search ads mock-up for testing and backend (GH-#682,#706).
    - Fixed and tested encoding JSON boolean true as 'true' vs. '1'.
    - Updated Apple search ad dictionary for testing.

- v0.18.0
  * Branch links opened via Air Drop now open correctly (GH-#699,#701).
  * Fixed remote push notification handling (GH-#703,#704).
  * Fixed a race condition on startup while getting the browser string (GH-#700,#702).
  * Removed vestigial CoreTelephony references (GH-#689).
  * Updated project for Xcode 9 compatibility.
  * Update the BranchShareLink.shareURL member field correctly after share event (#696).
  * Added ability to turn logging on and off via links / Info.plist (GH-#697).

- v0.17.10
  * _*Master Release*_ - August 23, 2017
  * Don't do cookie based matching in iOS 11 (AIS-307, GH-#681).
  * Fix an initialization problem in iOS 8.
    Logging was calling a protocol method which would lock up initialization on iOS 8 (GH-#694).

- v0.17.9
  * _*Master Release*_ - August 15, 2017
  * Fixed the Branch.framework static library build. How long was this broken? A year? Since 12.2?
    Good grief.

- v0.17.7
  * _*Master Release*_ - August 14, 2017
  * Fixed some header inclusion and the framework upload.

- v0.17.6
  * _*Master Release*_ - August 11, 2017
  * Added a check for buffer length before reading a pointer.

- v0.17.5
  * _*Master Release*_ - August 8, 2017
  * Fixed Carthage build.

- v0.17.3
  * _*Master Release*_ - August 8, 2017

- v0.17.2
  * _*Beta Release*_ - August 4, 2017
  * Support de-duping our NSUserActivity-based indexed Spotlight search items (With caveats. See
    GitHub PR #668).
  * Added a guard to prevent a crash bug from when bad data was accidentally passed back from the
    Branch servers (GitHub #672).
  * Fixed a crash bug that sometimes occurred when logging to the Branch log file (GitHub #661).
  * Added 'com.googleusercontent.apps' as an o-auth scheme (GitHub #678).
  * Used address sanitizer & thread sanitizer to find and fix several thread and memory errors.
  * Escape extra html tags in dynamic Branch links (INTENG-3466).

- v0.17.1
  * _*Beta Release*_ - August 1, 2017
  * Added support for using a provided network stack instead of the standard Branch SDK network calls.
    See the documentation in the `BNCNetworkServiceProtocol.h` file for details.
  * Added certificate pining for branch.io server calls.
  * Removed support for iOS 6 networking.
  * The iOS Security.framework is now required for linking with the Branch SDK.
  * Cleaned up NSError error messages.
  * Added support for localization of error messages. Send us your localizations!
  * Added Russian translation of user facing SDK messages and errors.

- v0.17.0
  * _*Beta Release*_ - July 24, 2017
  * Added Crashlytics reporting enhancements (#653)
    - The Branch SDK version number is now recorded in Crashlytics logs.
    - The Branch deviceFingerprintId is also recorded in Crashlytics by default. This is optional.
    - Added BNCCrashlyticsWrapper.
    - Added and updated unit tests.
  * BNCDeviceInfo thread safety to prevent crash during initialization (GitHub #654 & #656).
    - Updated all instance properties on BNCDeviceInfo to be totally thread-safe.
    - Made all BNCDeviceInfo properties readonly. Lazy initialization of vendorId due to idiosyncrasy
      of UIDevice.identifierForVendor.
    - Separated messages to deviceInfo from messages to self in a troublesome stack frame.

- v0.16.2
  * *Master Release* - July 13, 2017
  * Decoupled logic for determining app language and app country code.
  * Updated the project for Xcode 9 beta and iOS 11 beta.
  * Removed the dependency on the CoreTelephony framework.
  * Fixed an occasional crash when retrieving country code and language.
  * Made SafariServices an optional CocoaPod podspec.

- v0.16.1
  * *QA Release* - July 5, 2017
  * Added a new method to the API for registering a deep link controller. The API adds presentation
    options for showing the deep link controller:
```
        - (void)registerDeepLinkController:(UIViewController <BranchDeepLinkingController> *)controller
                                    forKey:(NSString *)key
                          withPresentation:(BNCViewControllerPresentationOption)option;
```

    and depreciated the old API:

```
        - (void)registerDeepLinkController:(UIViewController <BranchDeepLinkingController> *)
                controller forKey:(NSString *)key;

```

    See [Registering a view controller to handle deep linking" in the documentation.](https://dev.branch.io/getting-started/deep-link-routing/advanced/ios/#register-view-controller-for-deep-link-routing)

  * Added a WebViewExample-Test schema to illustrate how to use custom configurations and schemas
    to select the Branch environment.
  * Make it easier to use the Branch test key.
    - Added the Branch class methods `useTestBranchKey` and `branchKey` to set the Branch key to use.
    - If `useTestBranchKey` is set to true, Branch will attempt to use the `test` key from the
      Info.plist.
   * Updated the docs to show BranchShareLink usage, especially how the use the BranchShareLink
     delegate to change the share text based on user selection.

- v0.16.0
  * *QA Release* - June 14, 2017
  * Branch support for opening Branch links inside an app once a session is already started (like AppBoy) (AIS-264).
  * Updated logging. Logging is more robust and consistant. Fixed the punctuation and grammer for logging messages.
  * Added a standard `BNCCurrency` type for commerce events.
  * Stop sending the Apple search ad data after attribution has been found or 30 days (AIS-267).
  * Added a deprecation warning added for older BranchActivityItems in BranchUniversalObject.h (#631).

- v0.15.3
  * *Master Release*

- v0.15.2
  * *QA Release*
  * Updated BNCStrongMatchHelper to handle UISplitViewController (#625).

- v0.15.1
  * *Beta Release*
  * Master release candidate.
  * Added an example of opening a Branch link in-app. (#621)

- v0.15.0
  * *Beta Release*
  * Added 'The Planets' WebView example.
    - This example demonstrates how to use Branch links in an app that has table view and web view.
  * Added unit tests and fixed bugs as needed.
    - Changed the NSTimer to a dispatch_timer.  NSTimers only fire in certain run modes.
    - Added environment parameters to control the test cases without re-compiling.
    - Standardized test cases.
    - All tests pass.
  * Updated README.md SDK integration documentation to include the new
    `[Branch application:openURL:sourceApplication:annotation:annotation]` method.
  * Added Email HTML support to BranchActivityItemProvider.
  * Added logging functions for Swift.

- v0.14.12
  * Fixed headers for Swift compatibility AIS-242 (#615).

- v0.14.11
  * *Master Release*
  * Added `BranchShareLink.h` to public headers.

- v0.14.10
  * *Master Release*
  * Fixed a crash bug in `[BNCSystemObserver appBuildDate]`.
  * Added a date in the sharing text for the testbed apps (AIS-228).

- v0.14.9
  * *Master Release*
  * Updated the Branch-TestBed Branch-TestBed-Swift examples.
  * Verified Xcode 8.3 and iOS 10.3 compatibility.

- v0.14.5
  * *Beta Release*
  * Added two new Branch methods for handling opening scheme-based URLs from an app delegate.
    These methods match the corresponding UIApplicationDelegate methods and allow the Branch SDK
    more flexibility when handling scheme-based URLs.  The methods are:

```
        - (BOOL)application:(UIApplication *)application
                    openURL:(NSURL *)url
          sourceApplication:(NSString *)sourceApplication
                 annotation:(id)annotation;
```
    and
```
        - (BOOL)application:(UIApplication *)application
                    openURL:(NSURL *)url
                    options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options;
```

- v0.14.4
  * *Beta Release*
  * Fixed `getUpdateState` so it works on enterprise distribution. INTENG-3189 (#601)
  * Added light-weight logging. AIS-193 (#591)

- v0.14.1
  * *Beta Release*
  * Added a new Branch class, `BranchShareLink`, that encapsulates a `BranchUniversalObject`,
    `BranchLinkProperties`, and sharing interaction for easier and more flexible Branch link
    sharing. The class can provide `UIActivityItemProvider` items or present an Apple Activity View
    Controller.
  * Added an example of sharing with the `BranchShareLink` in the Testbed-Swift example app.
  * Added a new BranchUniversalObject method `[BranchUniversalObject userCompletedAction:withState:]`.
  * Minor bug fixes and unit test updates.
  * Updated `transaction_id` for commerce events.
  * Fixed a crash bug when adding Branch identity to Fabric answers.

- v0.13.5
  * Updated Xcode 7 example project to work on iOS 7.
  * Added iAd framework to Swift example so that the Apple Search Ad query works.

- v0.13.1
  * *Beta Release*
  * Version strings are now displayed in the testbed apps.
  * Made sure that Branch callbacks happen on the main thread.
  * Fixed the Xcode 7 example to work with unit tests.
  * Fixed content discovery to work consistently.
  * Updated the Apple Search Ad debug mode campaign name to 'DebugAppleSearchAdsCampaignName'.

- v0.13.0
  * *Beta Release*
  * All the unit tests now compile, run, and pass.
  * Added the `branchAPIURL` property to `BNCPreferenceHelper` instances.
      This property can be set when testing with mocking frameworks like WireMock, where canned
      server responses are needed for functional testing scenarios.

      This property can be set before Branch is initialized.  For example:
      ```objc
      [BNCPreferenceHelper preferenceHelper].branchAPIURL = @"http://localhost/branch-mock";
      [[Branch getInstance] initSessionWithLaunchOptions:launchOptions];
      ```

      Be sure to use the Branch production API URL in production apps!

- v0.12.30
  * Fixed some rare app crashes in BranchOpenRequest due to a race condition.
  * Prevent a crash by making a deep copy of dictionary before merging entries. (#573)
  * Removed NSLog statements added for debugging. (#572)
  * Content Discovery Updates (#571)
    - Adding referred link from response.
      Adding referred link from response in case available.
      Support non-app links click with content discovery.
    - Fixed unnecessary "-" char appended to the CD keys.
    - Fixed a race condition that caused a rare app crash.

- v0.12.29
  * *Beta Release*
  * The browser user agent string is now cached for faster SDK startup (AIS-197).

- v0.12.28
  * *Beta Release*
  * Added the `getLatestReferringParamsSynchronous` method AIS-8 (#536).
    - For details see [`getLatestReferringParamsSynchronous`](https://github.com/BranchMetrics/ios-branch-deep-linking#retrieve-session-install-or-open-parameters)
      in the README.md documentation.
  * Improved the SDK responsiveness when getting the browserUserAgentString.

- v0.12.27
  * Fixed a bug were Facebook and Apple Search Ad attribution weren't checked correctly.
    Facebook would get checked first, and Apple Search Ads wouldn't get checked (INTENG-3137).
  * Fixed a bug were Apple Search Ad attribution would get stuck on (INTENG-3133).
  * Suppressed some compiler deprecation warnings.
  * Removed CocoaPods from the Swift TestBed example since it needlessly complicated building the
    example (AIS-188).

- v0.12.26
  * Updated project and include files for Xcode 8.3.

- v0.12.25
  * *Beta Release*
  * Added a deployment script for beta releases.
  * Fixed crashes related to nil values being inserted into a dictionary (GH #551 & #552).
  * Made callback block properties atomic/copy to prevent a possible crashes due to race conditions.
  * In the BNCServerInterface code, the code blocks for NSURLSessionCompletionHandler and
    NSURLConnectionCompletionHandler are now copied blocks rather global static blocks.
    This prevents a crash when the block is deallocated or reallocated (GH #548).
  * Added a Swift example for the new Branch commerce event, `BNCCommerceEvent`, in the
    TestBed-Swift project.

- v0.12.24
  * Updated Fabric files.
  * Made the release script more robust.
  * Made changes to the Safari Strong Match Helper to ensure that:
    - Safari doesn't steal the firstResponder status.
    - The hidden Safari view is inserted correctly into the ViewController / View hierarchy.

- v0.12.23
  * Updated the public headers for Carthage to include BNCCommerceEvent.h.

- v0.12.22
  * Fixed a crash when the root view controller is UINavigationController during strong matching (#539).
  * Updated documentation.
  * Warn when a user purchase event conflicts with a commerce event DANA-77 (#538).
  * Added product categories DANA-75 (#537).
  * Fixed a potential initialization race condition (#535).
  * Updated the Branch-TestBed-Swift example.
  * Fixed problem where getLatestReferringParams was sometimes returning the wrong params (#532).

- v0.12.21
  * *Beta Release*
  * Fixed iOS 10.2.2 app install/update reporting (INFRA-1484).
  * Don't add 'type' or 'duration' to link data if they're 0 (AIS-97).
  * Made UIApplication use optional so that iMessage extensions could build (GH-#521).
  * Return faster from the Branch initialization call (GH-#520).
    - Cached the browserUserAgentString in BNCDeviceInfo.
    - Made post requests start asynchronously.
  * Changed SDK_VERSION to BNC_SDK_VERSION (GH-#523).
  * Added a 'commerce' event for tracking in-app purchases (DANA-39).
    - Added BNCCommerceEvent.
    - Added test methods for BNCCommerceEvent use.

- v0.12.20
  * Started the SDK beta program. A beta version of the SDK is now available.
    - See the Github info here: https://branch.app.link/5HMUVrQeYy
  * Updated the build script.
  * Merge pull request #517 from brianmichel/bsm/call-javascript-from-main-thread.
  * Fixed and re-applied patches from v0.12.18. These are:
    - Updated share channel names for some older iOS app versions.
    - Updated how the SFSafariViewController window is handled when finding a strong match.
      * The keyWindow and firstResponder will no longer lose focus at app start up (#484, AIS-122).
      * Branch now plays nicely with the Facebook login controller (AIS-122).
    - Improved handling of queued link opens. (#491, #503, AIS-128)
    - Made the preference helper more robust to prevent crashes (#514)
    - Updated nullability of callback parameters for Swift (#509, #507, AIS-149).
    - Fixed some nil reference errors found by static analysis.
    - Fixed a small memory leak.

- v0.12.19
  * Reverted changes from release 0.12.18.

- v0.12.18
  * Updated share channel names for some older iOS app versions.
  * Updated how the SFSafariViewController window is handled when finding a strong match.
    - The keyWindow and firstResponder will no longer lose focus at app start up (#484, AIS-122).
    - Branch now plays nicely with the Facebook login controller (AIS-122).
  * Improved handling of queued link opens. (#491, #503, AIS-128)
  * Made the preference helper more robust to prevent crashes (#514)
  * Updated nullability of callback parameters for Swift (#509, #507, AIS-149).
  * Fixed some nil reference errors found by static analysis.
  * Fixed a small memory leak.

- v0.12.17
  * Made the preference file creation more robust and fault tolerant.

- v0.12.16
  * Branch can now optionally track Apple Search Ad campaign attribution.
  * Sharing channels have been updated to be human readable and match the Android names.
  * Cleaned up some warnings in the system log.
  * Updated TestBed for running devices that run iOS 7.

- v0.12.15
  * Fixed a potential crash bug: Added a nil checks when moving the preferences file.
  * Check for older versions of the Fabric SDK instead of just crashing (AIS-102).
    - Testing note:  This is a pretty contrived problem that isn't easily testable.
      I stepped through the code with the debugger and it worked.
  * Changed the share activity channel from "com.tinyspeck.chatlyio.share" to "Slack"
    to prevent confusion (AIS-59).

- v0.12.14
  * This release fixes a compile error with Xcode 7.

- v0.12.13
  * AIS-106: Included user_agent in device POST parameters.
  * AIS-109: Included language & country in device POST parameters.
  * INT-2882: Moved Branch support files from Documents directory to Application Support directory.
  * Github #487: Updated documentation to mention that application:willFinishLaunchingWithOptions:
    also has to return YES on app launch.
  * Merged the Swift 3.0 Test-Bed.

- v0.12.12
  * Updated Swift example to Swift 3.0
  * Updated Update README.md Documentation Syntax for Swift
  * Removed an initSession option
  * Fixed instrumentation data property types
  * Stopped sending instrumentation data in GET requests
  * Fixed Spotlight content discovery
  * Fixed crash that sometimes occurred when a user completed a Branch action
  * Added email subject to share action
  * Added 'Notes' to the list of sharing channels

- v0.12.11
  * Support for Carthage sub modules
  * Fix for few swift compatibility issues

- v0.12.10
  * Fix for issue causing initSession hang on cold start from universal link
  * Adding few crash protection
  * Removing BUO nullable fields

- v0.12.9
  * Fixing the time delay for strong match check using SVC

- v0.12.8
  * Changes for supporting latest xcode updates
  * Content Discovery feature
  * Fix for an iOS 7 crash issue

- v0.12.7
  * iOS 10 Spotlight indexing support
  * iMessage extensions support for deep linking and BUO
  * retrieve content type in BUO from dictionary

- v0.12.6
  * Remove debug gesture
  * Better instrumentation on retries
  * Add checksumming to the release procedure
  * Fix Branch & Mopub Fabric header conflict
  * Nullability and nonnull support for Swift
  * Add campaign to link properties
  * iOS 10 optimizations

- v0.12.5
  * New Testbed App!
  * fix module.map path on Carthage project
  * ability to whitelist URI schemes

- v0.12.4
  * setDebug must be called on getInstance. It's no longer a static method.
  * referral code and promo code methods are no longer available
  * action count methods are no longer available
  * getReferralUrl removed - please migrate to BUO
  * getContentUrl removed - please migrate to BUO
  * BUO showShareSheet andCallback method deprecated - migrate to showShareSheet callback.
  * App ID removed - please migrate to using Branch Key
  * Handle iOS 10 returning all-zeros IDFA when limiting ad tracking

- v0.12.3
  * Fabric Answers integration
  * Swift Testbed
  * Retry in poor network conditions
  * Fix for Facebook calling openUrl from within the app
  * Fix Fabric headers conflict
  * Simplify Carthage project
  * Fix framework headers visibility issue with BranchView

- v0.12.2
  * better error handling for 500s
  * check for Facebook deferred app links on the client
  * sanity checks for strong_match url
  * send vendor_id in requests
  * provide .podspec to install SDK without AdSupport framework

- v0.12.1
  * removed unnecessary device info
  * error handling for Branch Views
  * support for new Branch domains

- v0.12.0
  * ability to suppress warning logs
  * fix NSURLSession checks
  * add SDK support for application landing pages
  * Fabric integration
  * TestBed app cleanup

- v0.11.18
  * prevent against future crashes on wrong installParams format

- v0.11.17
  * Carthage support
  * account for different anchors on iPad for share sheet
  * add canonical ID and URL to spotlight index
  * change matchDuration parameter sent to the backend
  * fix unit tests
  * URL encoding for iOS 6

- v0.11.16
  * increased timeout for SFSafariViewController
  * removed init session methods that do not use launchOptions

- v0.11.15
  * improvements on share sheet
  * Slack bug fix
  * new completion handler for share sheet

- v0.11.14
  * include channel when generating spotlight link
  * push notification support
  * workaround for Facebook sometimes returning NO from didFinishLaunching
  * spotlight IDs optionally returned in indexing callbacks
  * added ability to have custom parameters appear in deeplink data for debugging
  * removed fftl
  * added externalIntentURI to capture referrals

- v0.11.13
  * fixed race condition when Universal Link is clicked (introduced in 0.11.12 only)
  * updated TestBed app to use Branch Universal Object
  * made cookie-based matching safer (thanks to @joshuafeldman)

- v0.11.12
  * After initsession, close the app if now in background
  * Add support for setting email subject when using BranchUniversalObject
  * Client network timeouts increased
  * Pass content expiration date through to spotlight index
  * Warn if easy deeplinking view controllerdoes not implement configure ControlWithData:
  * Set email subject on share sheet
  * 100% matching prototype. Woo!
  * BRanchUniversalObject with only canonical url allowed
  * Update register-view call so it's no longer a flat object
  * Fix debug tests
  * Fix setUserUrl capitalization
  * TeamID can be gotten from plist or original way
  * allow users to specify branch_universal_link_domains

- v0.11.11
  * fixed dashboard debug mode for iOS 9
  * fixed default value of userIdentity
  * fixed race condition in PrefererencesHelper
  * fixed race condition in initSession
  * added check for non-nil sessionID

- v0.11.10
  * revert fix for race condition until we can test with more partners

- v0.11.9
  * updated BNCServerInterface tests
  * deprecated promo/referral codes
  * added logoutWithCallback method
  * small change to update session id if necessary
  * fixed race condition if SDK methods are invoked while initSession is in progress
  * updated license
  * added missing headers to framework
  * made BUO share sheet method safe for iPads

- v0.11.8
  * added support for the brand new BranchUniversalObject
    * easy tracking of views on content
    * easy creation of links
    * easy sharing
    * easy listing for Spotlight search
  * fixed bugs / made additions for debug mode
  * squashed annoying warnings that some users saw
  * safer unarchiving of saved info (BNCPreferenceHelper)

- v0.11.6
  * fix race condition if certain methods are invoked before initSession

- v0.11.5
  * makes cookie-based matching using SFSafariViewController opt-in
  * BranchActivityItemProvider now provides link even if initSession fails multiple times
  * BranchDeepLinkingController now includes a check for modal already presented
  * Fixed small memory leaks created by NSURLSession
  * Changed podspec to remove optional links to iOS 9 frameworks
  * Fixed race conditions caused by initializing the SDK on framework load

- v0.11.4
  * removes the need to include CoreSpotlight
  * addresses issues where SDK would not compile against iOS 8.x base SDKs

- v0.11.3
  * fixed more compatibility issues with older iOS versions

- v0.11.2
  * fixes issue for compiling against iOS 6 and iOS 7

- v0.11.1
  * fixed issue where Universal Links are not handled on cold launch
  * removed deprecated methods
  * podspec allows iOS 6

- v0.11.0
  * iOS 9 compatibility. Makes use of CoreSpotlight, SafariServices, etc.
  * Universal Links
  * Indexing content with Spotlight
  * Various improvements

- v0.10.9
  * Renaming `completionDelegate` to `deepLinkingCompletionDelegate` to avoid conflicts with Apple internals.
  * Changing behavior of `isReferrable` to default to true, unless otherwise specified.

- v0.10.8
  * Thanks @allenhsu for noticing and fixing our character encoding length issues!
  * Less verbose logging for queue processing failures.

- v0.10.7
  * Updating debugging requests so they aren't persisted (and aren't loaded) from the queue.

- v0.10.6
  * Fix queue handling for any future issues with requests.
  * Allow for NSTimeInterval instead of NSInteger timeout / retry, for subsequent preferences.
  * Fix missing symbols on iOS 6.
  * Fix an issue with the fallback url creation for shortUrl.
  * Added a ton of tests around the new requests.
  * Fixing deployment target for Branch library.

- v0.10.5
  * Added back BranchGetAppListRequest class too

- v0.10.4
  * Added back BranchUpdateAppListRequest class to fix crashes

- v0.10.3
  * Removing the AppListing functionality, as it is explicitly disallowed on iOS 9.
  * Updating behavior for when installParams / getFirstReferringParams are set. Specifically, it will now only happen when
    * If isReferrable is false, it will not be set.
    * If the session data returned from the API call is empty, it will not be set.
    * If the session data is not from a link click, it will not be set.
    * If the request is an open request, it will only be set if install params are empty.

- v0.10.2
  * Fixing potential for bad types to come through in UserIdentity (number rather than string).

- v0.10.1
  * Fixing a bad key check in the CreditHistory callback, allowing NSNulls through.

- v0.10.0
  * Adding an automatic deep linking feature, allowing devs to register a controller to be displayed based on keys in the open dictionary.
  * Adding a delegate to the `BranchActivityItemProvider`, allowing devs to override link items based on selected sharing network.
  * Fixed a potential crash w/ the persistence item if modified while saving.
  * Deprecated some additional functions for the `getActivityItem:` methods, trying to move away from using "and" in method naming.
  * Adding a check to prevent requests from being made when the SDK is in a bad state (missing device fingerprint or session).
  * Exposed the `BNCConfig` header in the framework.

- v0.9.3
  * Clearing the Link Cache on logout; links shouldn't be shared between users.

- v0.9.2
  * Fixing check for isReferrable. No longer automatically setting to true for `handleDeepLink:`, and checking against `@0` since `nil` isn't possible.
  * Making PreferenceHelper and non-singleton, and saving to file instead of using NSUserDefaults which made us prone to having our info wiped out from under us. Also keeping objects in memory, so that they don't need to be retrieved for each reference.

- v0.9.1
  * Fixing an issue with archiving requests when requests are allocated too early.
  * Fixing a potential crash while calling close without a session.
  * Lots of readme updates.

- v0.9.0
  * Renaming Referral Codes to Promo Codes.

- v0.8.4
  * Fixing an issue with getShortUrl.

- v0.8.3
  * Fixing an issue with Open / Install requests losing their callbacks, but not being dequeued.
  * Updating default config values (timeout: 5, retries: 1, sleep: 0).
  * Cleaning up the Link Cache.
  * Adding Bundle ID to Open / Install requests.
  * Fixing an issue causing double escaped params.

- v0.8.2
  * Fix issue with callbacks being lost on some of the internal requests.
  * Fix issue with old requests not fitting the new request format, causing crashes.

- v0.8.1
  * Fix potential for bad reference when no callback is provided to `redeemRewards` call.

- v0.8.0
  * Split up all requests into their own classes to make them unit testable.
  * Replace base64 implementation which could potentially crash.
  * Remove most logic from the PreferenceHelper.

- v0.7.8
  * Removing source attribute from `encodeDictionaryToJsonString`, only added to short url generation now.
  * Fixing bad content type in `prepareGetRequest`.
  * Creating scripts for an automated release process.
  * Fixing a bad callback in `processNextQueueItem`, potentially causing a crash.
  * Adding and documenting all of the new constants added in the Branch initSession callback.

- v0.7.7 Changing the time for update state checks to give better install attribution.

- v0.7.6
  * Exposing `isUserIdentified` to allow devs to understand if Branch has a User Identity set.
  * Removing all instances of `bnc_no_value` from the SDK.
  * Creating a separate error code for Branch being down vs a request failing
  * Fixing a bug where and error would cause queue processing to stop, and pending request to be failed.

- v0.7.5 Prefixing constants to avoid collisions with other frameworks.

- v0.7.4
  * Fixing key usage throughout the SDK. When you call `getTestInstance` or `getInstance:`, the proper key will now make it through to requests.
  * Cleaning up debug logic internally. The static usage of `setDebug` is now deprecated, please move toward using the instance method.

- v0.7.3
  * Fixing Branch down check (>= 500 instead of > 500).
  * Removing tag from all BNCServerInterface methods.
  * Moving request retry delay off the main thread.
  * Removing committed CocoaPod files.

- v0.7.2
  * Added docs to the header, compatible with [AppleDoc](https://github.com/tomaz/appledoc) and available on [cocoadocs.org](cocoadocs.org).
  * De-coupling all of the Branch dependencies to make them injectable. This will significantly improve test stability.
  * Clearing all Branch related items when the Branch key being used in the app changes. This prevents invalid items from making it to the server.

- v0.7.1 Adding a missing item to the pod spec headers.

- v0.7.0
  * Large rewrite of the internals of Branch.m to make things more stable, predictable, readable, and maintainable.
  * Added callbacks to the `redeemRewards` methods.
  * Updating Queue persistence to be non-immediate. Rather than persisting to disk on every change, it persists after time has elapsed to prevent hanging issues when in a loop.
  * Making errors more specific -- now you actually get the error message back, instead of a generic one.
  * Fixing issue with BranchActivityItemProvider when using the Twitter share sheet.
  * Removing temporary backwards compat typedefs.

- v0.6.3:
  * Addressing an issue identified by iHeartRadio where decoding a JSON string could cause crashes.
  * Adding the ability to opt out of the app list check.

- v0.6.2:
  * Fixing an issue with the newest Facebook app not working with the ShareSheet unless an NSURL is present.
  * Fixing user url generation for `getShortUrl` failure callbacks.
  * Fixing a couple issues with `setDebug`.
  * Using NS_ENUMs.
  * Removing remaining internal `setUriScheme` code.
  * Cleaning up update state logic.

- v0.6.1: Issue with requests in the queue having their data updated when they were immutable. Updating BNCServerRequest interface to prevent this from happening in the future.

- v0.6.0: We have deprecated the use of `bnc_app_key` and are now using `branch_key`, which can be obtained in the settings page of your Dashboard. The replacement in the SDK should happen in the plist, as well as in `+(Branch *)getInstance:(NSString *)branchKey;` if necessary.

- v0.5.9: Revert of the URI Scheme updates.

- v0.5.8:
  * Fixing an issue with the creation of NSError userInfo dictionaries.
  * Updating behavior of URI Scheme detection -- you should now name the scheme you want to use "io.branch.sdk." The previous behavior will be maintained for some time.
  * You can additionally specify which scheme to use via `[[Branch getInstance] setUriScheme:@"myapp://"]`

- v0.5.7: Adding handling around the Facebook share sheet to prevent incorrect link clicks. Removing `branch_key` warning message.

- v0.5.6: Issue sending proper update to server if isReferrable not set

- v0.5.5: Reverting branch_key change until server component is updated. Fixing an issue with getShortUrl failures causing crashes.

- v0.5.4: A large number of changes have been included in this version, but all are backwards compatibile.
  * Retry Number has been added to all requests, so that the server is able to differentiate.
  * Organization of some of the encoding methods in the repository has been centralized.
  * Fixed an encoding bug with empty param dictionaries and arrays.
  * A couple of encoding issues were fixed, and a large number of tests have been added.
  * Perhaps most importantly, the `branch_key` is now replacing the `bnc_app_key` and `app_id` items. For now, both will continue to work, but the non-`branch_key` items are deprecated, and will be removed with `0.6.0`.
  * The presence of `app_id` and `branch_key` has been ensured across all requests, no longer piecemeal.

- v0.5.3: Follow up to 0.5.2, now looks at Documents directory creation date and considers this to be the original app install date

- v0.5.2: Recent iOS update resets bundle file creation date on update, messing with our update/install detection method

- v0.5.1: Fixed request black hole after initSession failed

- V0.5.0: Removed Default URL argument from BranchActivityItemProvider, and replaced with an automatically generated long URL placeholder

- v0.4.8: Fixed hashing issue on very long NSString in link caching

- v0.4.7: Rework of `BNCServerInterface encodePostToUniversalString:needSource:`

- v0.4.6.2: Added unit tests

- V0.4.6.1: Exposed duration in getShortUrl for tuning link click match duration

- V0.4.6: Added API Key to GET requests; Fixed iOS 6 issue in UIActivityItemProvider

- v0.4.5: Double check all delegates when switching to main queue

- v0.4.4: Fixed potential deadlock issue

- v0.4.3: Added app listing

- v0.4.2: Added API's for getShortURL Synchrnously

- v0.4.1: Added BranchActivityItemProvider

- v0.4.0: Made CoreTelephony framework optional, Added UIActivityView item provider, Make debug clear device fingerprint

- v0.3.102: Caching short url's for the same parameters

- v0.3.101: Completely fixed nil sessionparamLoadCallback issue

- v0.3.100: Fixed nilling sessionparamLoadCallback in initSession

- v0.3.99: Restored old way to specify app key in app delegate as an alternative to plist

- v0.3.98: Removed swizzling for debugger

- v0.3.97: Moved app key to plist

- v0.3.96: Added adTrackingSafe

- v0.3.95: Added BNCDebugging category to framework

- v0.3.91: Added getters/setters for API timeout, retryInterval and retryCount

- v0.3.90: Added more info to debug connect

- v0.3.81: Fixed encoding exception in BNCServerRequestQueue

- v0.3.80: Better handling of incorrect keys; only queue requests if init succeeded

- v0.3.7: Added handleFailure for non init

- v0.3.6: Added Branch remote debug feature

- v0.3.5: Fixed race condition

- v0.3.4: Added BranchLinkType to getShortURL

- v0.3.3: Reimplemented apply referral code

- v0.3.2: Added API for referral code

- v0.3.1: Fixed synchronization issue in queue persistence

- v0.3.0: Added NSError to callbacks
