//
//  TestBedDeepLinkTestHook.m
//  Branch-TestBed
//

#import "TestBedDeepLinkTestHook.h"
@import BranchSDK;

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

+ (void)installLateDeliveryIfRequested {
#if DEBUG
    NSString *urlString = [[NSUserDefaults standardUserDefaults] stringForKey:@"testLateDeepLinkURL"];
    if (urlString.length == 0) {
        return;
    }
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) {
        NSLog(@"[TestHook] -testLateDeepLinkURL is not a valid URL: %@", urlString);
        return;
    }
    NSLog(@"[TestHook] -testLateDeepLinkURL received: %@", url);

    __block id observer = nil;
    observer = [[NSNotificationCenter defaultCenter]
        addObserverForName:BranchDidStartSessionNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    [[NSNotificationCenter defaultCenter] removeObserver:observer];
                    observer = nil;

                    UIWindowScene *scene = nil;
                    for (UIScene *candidate in [UIApplication sharedApplication].connectedScenes) {
                        if ([candidate isKindOfClass:[UIWindowScene class]]) {
                            scene = (UIWindowScene *)candidate;
                            break;
                        }
                    }
                    id<UISceneDelegate> sceneDelegate = scene.delegate;
                    if (scene == nil || ![sceneDelegate respondsToSelector:@selector(scene:continueUserActivity:)]) {
                        NSLog(@"[TestHook] No connected scene delegate implementing scene:continueUserActivity:");
                        return;
                    }

                    NSUserActivity *activity =
                        [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
                    activity.webpageURL = url;
                    NSLog(@"[TestHook] Delivering the late link through scene:continueUserActivity: %@", url);
                    [sceneDelegate scene:scene continueUserActivity:activity];
                }];
#endif
}

@end
