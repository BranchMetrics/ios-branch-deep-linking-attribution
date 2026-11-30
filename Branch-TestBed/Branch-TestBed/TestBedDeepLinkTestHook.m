//
//  TestBedDeepLinkTestHook.m
//  Branch-TestBed
//

#import "TestBedDeepLinkTestHook.h"

#if DEBUG
@implementation TestBedFakeSceneConnectionOptions
- (NSSet<NSUserActivity *> *)userActivities {
    return self.stubbedUserActivities ?: [NSSet set];
}
- (NSSet<UIOpenURLContext *> *)URLContexts {
    return [NSSet set];
}
@end
#endif

@implementation TestBedDeepLinkTestHook

#if DEBUG
/// The `-testDeepLinkURL` launch argument as a URL, or nil when it is absent or invalid.
+ (nullable NSURL *)testLinkURL {
    NSString *testDeepLinkURL =
        [[NSUserDefaults standardUserDefaults] stringForKey:@"testDeepLinkURL"];
    if (testDeepLinkURL.length == 0) {
        return nil;
    }

    NSURL *url = [NSURL URLWithString:testDeepLinkURL];
    if (url == nil) {
        NSLog(@"[TestHook] -testDeepLinkURL is not a valid URL: %@", testDeepLinkURL);
    }
    return url;
}
#endif

+ (nullable UISceneConnectionOptions *)connectionOptionsByAddingTestLink:(nullable UISceneConnectionOptions *)connectionOptions {
#if DEBUG
    NSURL *url = [self testLinkURL];
    if (url == nil) {
        return connectionOptions;
    }

    NSLog(@"[TestHook] -testDeepLinkURL received: %@", url);

    NSUserActivity *activity =
        [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
    activity.webpageURL = url;

    TestBedFakeSceneConnectionOptions *options = [TestBedFakeSceneConnectionOptions alloc];
    options.stubbedUserActivities = [NSSet setWithObject:activity];

    NSLog(@"[TestHook] Delivering the link in the scene connection options: %@", url);
    return options;
#else
    return connectionOptions;
#endif
}

@end
