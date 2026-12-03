//
//  TestBedDeepLinkTestHook.h
//  Branch-TestBed
//
//  Test-only hook that simulates a Universal Link arrival, so the
//  ColdLink*WireValidationTest cases and the no_stickiness driver can drive a
//  deep link without the system routing one.
//  DEBUG builds only.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#if DEBUG
/// A `UISceneConnectionOptions` stand-in for handing a synthetic launch to the SDK.
/// `UISceneConnectionOptions` has no public initializer (`+new` and `-init` are both
/// NS_UNAVAILABLE), so an instance is made with `+alloc` alone and never sent `-init`. Both
/// accessors the SDK reads are overridden, so nothing reads the superclass's state.
@interface TestBedFakeSceneConnectionOptions : UISceneConnectionOptions
/// Returned by `-userActivities`; an empty set when nil.
@property (nonatomic, strong, nullable) NSSet<NSUserActivity *> *stubbedUserActivities;
@end
#endif

@interface TestBedDeepLinkTestHook : NSObject

#if DEBUG
/// The first connected `UIWindowScene`, or nil when none is connected.
+ (nullable UIWindowScene *)connectedWindowScene;

/// Runs `deliver` once on the main queue, when `BranchDidStartSessionNotification` first fires. The SDK
/// posts it when the launch's `/v3/events/open` completes. With `fallback` above zero, runs `deliver`
/// after that many seconds if the notification has not fired by then; with zero, only on the notification.
+ (void)deliverAfterSessionStart:(dispatch_block_t)deliver fallbackAfter:(NSTimeInterval)fallback;
#endif

/// Returns `connectionOptions` with the `-testDeepLinkURL` link added as a web-browsing user
/// activity, the way iOS hands a cold Universal Link to a scene-based app. Returns the input
/// unchanged when the argument is absent or not a valid URL, and in release builds.
///
/// Pass the result to `requestDeepLinkDataWithSceneOptions:scene:callback:`. With the link in the
/// connection options the launch sends one `/v3/deeplink` carrying the link and no
/// `/v3/deeplink` without a URL.
///
/// Exercises the SDK's handling of a link, not the OS delivering one (no LaunchServices or
/// associated-domains routing). The argument is read only at launch, so a running process must
/// be relaunched to receive a link.
+ (nullable UISceneConnectionOptions *)connectionOptionsByAddingTestLink:(nullable UISceneConnectionOptions *)connectionOptions;

/// Delivers a synthetic Universal Link late if the app was launched with
/// `-testLateDeepLinkURL <url>`, and does nothing otherwise. Once the first
/// `BranchDidStartSessionNotification` fires, which the SDK posts when the launch's
/// `/v3/events/open` completes, the URL is wrapped in a web-browsing `NSUserActivity` and passed to
/// the connected scene delegate's `scene:continueUserActivity:`, the method UIKit calls for a
/// Universal Link that reaches a running app. There is no timed fallback: if the notification
/// never fires, nothing is delivered.
+ (void)installLateDeliveryIfRequested;

@end

NS_ASSUME_NONNULL_END
