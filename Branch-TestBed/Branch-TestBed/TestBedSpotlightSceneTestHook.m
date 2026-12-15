//
//  TestBedSpotlightSceneTestHook.m
//  Branch-TestBed
//

#import "TestBedSpotlightSceneTestHook.h"
#import "TestBedDeepLinkTestHook.h"
@import BranchSDK;
@import CoreSpotlight;

@implementation TestBedSpotlightSceneTestHook

+ (void)installIfRequested:(UIApplication *)application {
#if DEBUG
    [self installWarmIfRequestedForApplication:application];
    [self installColdIfRequestedForApplication:application];
#endif
}

#if DEBUG

+ (NSUserActivity *)spotlightActivityWithIdentifier:(NSString *)identifierURL {
    NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:CSSearchableItemActionType];
    activity.userInfo = @{ CSSearchableItemActivityIdentifier: identifierURL };
    return activity;
}

+ (void)installWarmIfRequestedForApplication:(UIApplication *)application {
    NSString *urlString = [[NSUserDefaults standardUserDefaults] stringForKey:@"testSpotlightWarmURL"];
    if (urlString.length == 0) {
        return;
    }

    NSLog(@"[TestHook] -testSpotlightWarmURL received: %@", urlString);
    NSUserActivity *activity = [self spotlightActivityWithIdentifier:urlString];

    [TestBedDeepLinkTestHook deliverAfterSessionStart:^{
        UIWindowScene *scene = [TestBedDeepLinkTestHook connectedWindowScene];
        id<UISceneDelegate> sceneDelegate = (id<UISceneDelegate>)scene.delegate;
        if (scene == nil || ![sceneDelegate respondsToSelector:@selector(scene:continueUserActivity:)]) {
            NSLog(@"[TestHook] No connected scene delegate implementing scene:continueUserActivity:");
            return;
        }
        NSLog(@"[TestHook] Delivering synthetic scene:continueUserActivity: (warm): %@", urlString);
        [sceneDelegate scene:scene continueUserActivity:activity];
    } fallbackAfter:10.0];
}

+ (void)installColdIfRequestedForApplication:(UIApplication *)application {
    NSString *urlString = [[NSUserDefaults standardUserDefaults] stringForKey:@"testSpotlightColdURL"];
    if (urlString.length == 0) {
        return;
    }

    NSLog(@"[TestHook] -testSpotlightColdURL received: %@", urlString);
    NSUserActivity *activity = [self spotlightActivityWithIdentifier:urlString];

    [TestBedDeepLinkTestHook deliverAfterSessionStart:^{
        UIWindowScene *scene = [TestBedDeepLinkTestHook connectedWindowScene];
        if (scene == nil) {
            NSLog(@"[TestHook] No connected scene to deliver the synthetic connection options to");
            return;
        }

        TestBedFakeSceneConnectionOptions *fakeOptions = [TestBedFakeSceneConnectionOptions alloc];
        fakeOptions.stubbedUserActivities = [NSSet setWithObject:activity];

        NSLog(@"[TestHook] Delivering synthetic requestDeepLinkDataWithSceneOptions:scene:callback: (cold): %@", urlString);
        [[Branch sharedInstance] requestDeepLinkDataWithSceneOptions:fakeOptions
                                                                scene:scene
                                                             callback:^(NSDictionary *params, NSError *error, UIScene *callbackScene) {
            NSLog(@"[TestHook] Cold Spotlight callback params: %@ error: %@", params, error);
        }];
    } fallbackAfter:10.0];
}

#endif

@end
