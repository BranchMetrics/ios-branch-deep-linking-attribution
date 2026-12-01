//
//  AppDelegate.m
//  Branch-TestBed
//
//  Created by Alex Austin on 6/5/14.
//  Copyright (c) 2014 Branch Metrics. All rights reserved.
//

#import "AppDelegate.h"
#import "LogOutputViewController.h"
#import "NavigationController.h"
#import "ViewController.h"
#import "TestBedDeepLinkTestHook.h"
#import "TestBedSpotlightSceneTestHook.h"
@import BranchSDK;
#import <UserNotifications/UserNotifications.h>

/// Set to 1 to compile the exhaustive `BranchConfiguration` example in
/// `-application:didFinishLaunchingWithOptions:`.
///
/// Off by default, and it must stay off for normal use: that block sets every
/// field away from its default, and several of those values break the TestBed
/// and the integration tests. `euEndpoint` routes to EU hosts this key is not
/// provisioned for, `cdnBaseUrl` points at a host that does not exist,
/// `addAllowedScheme:` narrows tracking from "all schemes" to one,
/// `urlPatternsToIgnore` suppresses any URL matching its patterns before the
/// request is built, `appClipAppGroup` names a group absent from the
/// entitlements, and `deepLinkDebugParams` injects keys into every deep-link
/// response the tests assert on.
#define BRANCH_TESTBED_FULL_CONFIG_EXAMPLE 0

/// Set to 1 to run the `BranchLinkBuilder` example at the end of
/// `-application:didFinishLaunchingWithOptions:`.
///
/// Off by default because it creates real links on every launch: four of the
/// five terminals are network calls against the TestBed's live key, and the
/// resulting links show up in the dashboard. The long-URL terminal is offline
/// and harmless.
#define BRANCH_TESTBED_LINK_BUILDER_EXAMPLE 1

@interface AppDelegate() <UNUserNotificationCenterDelegate>
- (void)logBranchMessage:(NSString *)message level:(BranchLogLevel)level error:(NSError *)error;
- (void)logBranchRequest:(NSString *)url
                  request:(NSDictionary *)request
                 response:(NSDictionary *)response
                    error:(NSError *)error
        requestServiceURL:(NSString *)requestServiceURL;
/// The key window, for `handleDeepLinkParams:error:` and `handleDeepLinkObject:linkProperties:error:` below.
@property (nonatomic, readonly) UIWindow *bnc_keyWindow;
@end

AppDelegate* appDelegate = nil;
void APPLogHookFunction(NSDate*_Nonnull timestamp, BranchLogLevel level, NSString*_Nullable message);

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {

    [self setBranchLogFile];

    appDelegate = self;
    [UNUserNotificationCenter currentNotificationCenter].delegate = self;

    // Debug Branch Init example
    // BranchConfiguration *config = [BranchConfiguration debug:@"key_live_xxx"];

    // production Branch Init example
    // BranchConfiguration *config = [BranchConfiguration production:@"key_live_xxx"];

    // Compliance Branch Init example
    // BranchConfiguration *config = [BranchConfiguration compliance:@"key_live_xxx"];

    // ── Build the configuration ──────────────────────────────────────────
    // Objective-C has no chained builder, so create the config with the key, set the properties you
    // care about, then pass it to `+[Branch initialize:]`.
    BranchConfiguration *config =
        [[BranchConfiguration alloc] initWithKey:@"key_live_hcnegAumkH7Kv18M8AOHhfgiohpXq5tB"];

    // Logging  (defaults: logLevel Error, callbacks nil)
    // The TestBed's log view is driven by these callbacks, so they are always set.
    config.logLevel = BranchLogLevelDebug;
    config.loggingCallback = ^(NSString *message, BranchLogLevel level, NSError *error) {
        [appDelegate logBranchMessage:message level:level error:error];
    };
    config.requestTracingCallback = ^(NSString *url,
                                      NSDictionary *request,
                                      NSDictionary *response,
                                      NSError *error,
                                      NSString *requestServiceURL) {
        [appDelegate logBranchRequest:url request:request response:response error:error requestServiceURL:requestServiceURL];
    };

#if BRANCH_TESTBED_FULL_CONFIG_EXAMPLE
    // Reference only — every settable field changed from its default.
    // Compiled out by default; see the comment on.
    // BRANCH_TESTBED_FULL_CONFIG_EXAMPLE at the top of this file for why.

    // Identity & environment  (defaults: apiUrl nil, safeTrackAPIUrl nil, cdnBaseUrl nil,
    //                          euEndpoint NO). Test vs. live comes from the key prefix.
    config.apiUrl          = @"https://api2.branch.io";   // optional API base-URL override
    config.safeTrackAPIUrl = @"https://api2.branch.io";   // optional safe-track base-URL override
    config.cdnBaseUrl      = @"https://cdn.example.com";   // optional CDN pattern-list override
    config.euEndpoint      = YES;                          // route to Branch's EU endpoints

    // Network  (defaults: networkTimeout 5.5s, retryCount 3, retryInterval 0s, thirdPartyAPIsWaitTime 0.5s)
    // NOTE: iOS uses SECONDS (NSTimeInterval), unlike Android's milliseconds.
    config.networkTimeout        = 10.0;                 // 10s   (Android 10_000ms)
    config.retryCount            = 5;
    config.retryInterval         = 1.0;                  // 1s    (Android 1_000ms)
    config.thirdPartyAPIsWaitTime = 2.0;                 // wait up to 2s for ODM / Apple attribution token
    // config.remoteInterface = [MyCustomNetworkService class]; // must conform to BNCNetworkServiceProtocol

    // Privacy & attribution  (defaults: attributionLevel nil, DMA params unset)
    config.attributionLevel = BranchAttributionLevelFull;
    config.dmaParameters = [BranchDMAParameters eeaRegion:YES
                                adPersonalizationConsent:NO
                                  adUserDataUsageConsent:YES];

    // URL collection  (default: allowedSchemes empty == all schemes allowed)
    [config addAllowedScheme:@"myapp"];                  // ← Android addWhitelistedScheme
    // Each collection takes one entry at a time via the `add…` methods, or the whole collection at
    // once by assigning the property. Assignment REPLACES — it discards anything added earlier, so
    // the line below would drop the @"myapp" added above rather than appending to it:
    // config.allowedSchemes = @[@"myapp", @"myapp-alt"];
    // Assigning nil clears the list back to empty (== all schemes allowed again):
    // config.allowedSchemes = nil;

    // URLs Branch should never transmit  (default: empty). Regex patterns, not globs — these are
    // matched against the full URL string. Same replace-on-assign semantics as above.
    config.urlPatternsToIgnore = @[ @"^myapp://reset-password", @"\\?.*token=" ];

    // Request metadata  (default: empty) — no direct Android builder analog
    [config addMetadataWithKey:@"store" value:@"app_store"];
    // Or set every pair at once. Again REPLACES, so this would drop @"store" above:
    // config.requestMetadata = @{ @"store": @"app_store", @"tier": @"premium" };
    // And nil clears it:
    // config.requestMetadata = nil;

    // Open tracking  (default: automaticOpenEvents YES)
    config.automaticOpenEvents = YES;   // Branch sends opens automatically; NO holds a resolved
                                         // link's open for a manual -sendOpen call (see example below)

    // Manual send example — set automaticOpenEvents = NO above, then send the held open yourself
    // once any metadata from other SDKs is attached. See -handleDeepLinkParams:error: below for
    // where the sendOpen call goes.
    // config.automaticOpenEvents = NO;

    // Pasteboard  (default: checkPasteboardOnInstall NO)
    config.checkPasteboardOnInstall = YES;   // check the clipboard for a Branch Link on install

    // App Clip  (default: appClipAppGroup nil) — share data between an App Clip and the full app
    config.appClipAppGroup = @"group.com.example.myapp";

    // Debugging  (default: deepLinkDebugParams nil) — constant params merged into every deep-link response.
    // Not for production use.
    config.deepLinkDebugParams = @{ @"debug_key": @"debug_value" };
#endif

    // ── Initialize ───────────────────────────────────────────────────────
    [Branch initialize:config];

    // The launch's deep link request is made by SceneDelegate's
    // requestDeepLinkDataWithSceneOptions:scene:callback:.

#if DEBUG
    [self applyTestAttributionLevel];
    [TestBedDeepLinkTestHook installLateDeliveryIfRequested];
    [TestBedSpotlightSceneTestHook installIfRequested:application];
#endif

#if BRANCH_TESTBED_LINK_BUILDER_EXAMPLE
    [self branchLinkBuilderExample];
#endif

    return YES;
}

#if DEBUG
/// Sets the consumer-protection attribution level named by the `-testAttributionLevel` launch
/// argument (FULL, REDUCED, MINIMAL or NONE), so the scene delegate's launch call goes out at
/// that level. Passes the SDK's own constant, which the SDK compares by pointer, and no session
/// reset, so the launch call sends the launch's only open. Does nothing when the argument is
/// absent or names no level.
- (void)applyTestAttributionLevel {
    NSString *name = [[NSUserDefaults standardUserDefaults] stringForKey:@"testAttributionLevel"];
    if (name.length == 0) {
        return;
    }
    NSDictionary<NSString *, BranchAttributionLevel> *levels = @{
        BranchAttributionLevelFull: BranchAttributionLevelFull,
        BranchAttributionLevelReduced: BranchAttributionLevelReduced,
        BranchAttributionLevelMinimal: BranchAttributionLevelMinimal,
        BranchAttributionLevelNone: BranchAttributionLevelNone,
    };
    BranchAttributionLevel level = levels[name.uppercaseString];
    if (level == nil) {
        NSLog(@"[TestHook] -testAttributionLevel names no level: %@", name);
        return;
    }
    NSLog(@"[TestHook] -testAttributionLevel: %@", level);
    [[Branch sharedInstance] setConsumerProtectionAttributionLevel:level resetSession:NO];
}
#endif

#pragma mark - Creating links

/// Working example of `BranchLinkBuilder`
///
/// You do not need a `Branch` reference to make a link; the builder resolves the SDK when a
/// terminal runs. `+[Branch initialize:]` must have run first.
- (void)branchLinkBuilderExample {
    // Link content and behavior travel as a BranchLinkProperties, which every terminal takes as an
    // argument. The same properties object can be reused for as many links as you like.
    BranchLinkProperties *linkProperties = [[BranchLinkProperties alloc] init];
    linkProperties.channel = @"testbed";
    linkProperties.feature = @"share";
    linkProperties.stage = @"launch";
    linkProperties.tags = @[@"example"];

    // `controlParams` is the link's data payload. It carries both Branch-reserved keys, which
    // control how the link behaves, and your own keys, which come back to you in the deep-link
    // callback.
    linkProperties.controlParams = @{
        @"$og_title": @"Branch TestBed",
        @"$og_description": @"A link made with BranchLinkBuilder",
        @"deeplink_text": @"Opened from a builder-generated link",
    };

    BranchLinkBuilder *builder = [[BranchLinkBuilder alloc] init];

    // ── getLongURLWithLinkProperties:useAppLinkDomain: ───────────────────
    // Offline and synchronous. `controlParams` are JSON-encoded and base64'd into the URL itself,
    // so this needs no network and returns immediately.
    NSString *longURL = [builder getLongURLWithLinkProperties:linkProperties useAppLinkDomain:NO];
    NSLog(@"Branch TestBed: long URL: %@", longURL);

    // Pass YES for useAppLinkDomain to build against the app.link domain instead of the default
    // link domain.
    NSString *appLinkURL = [builder getLongURLWithLinkProperties:linkProperties
                                               useAppLinkDomain:YES];
    NSLog(@"Branch TestBed: long URL (app.link domain): %@", appLinkURL);

    // ── getShortURLWithLinkProperties:callback: ──────────────────────────
    // Network, non-blocking, and the terminal to prefer everywhere. The callback is delivered on
    // the main queue, so it is safe to update UI from it directly.
    //
    // Check `error`, not `url`. On a server error the SDK still hands back a URL — a long-link
    // fallback — so `if (url)` would read a failed request as a success.
    [builder getShortURLWithLinkProperties:linkProperties
                                  callback:^(NSString * _Nullable url, NSError * _Nullable error) {
        if (error) {
            NSLog(@"Branch TestBed: could not create a short link: %@", error.localizedDescription);
            return;
        }
        NSLog(@"Branch TestBed: short URL: %@", url);
    }];

    // ── getSpotlightURLWithParams:callback: ──────────────────────────────
    // Network, non-blocking, and the terminal behind Core Spotlight indexing. It takes its params
    // directly rather than a BranchLinkProperties, because a Spotlight link's shape is fixed — the
    // channel is always `spotlight`. It also calls back with the server's whole link payload, not
    // just a URL, since Core Spotlight needs the accompanying fields; the URL is under `url`.
    //
    // Results are not cached here, unlike the short-URL terminals, so every call reaches the
    // network. On a server error the callback receives an empty dictionary plus the error.
    [builder getSpotlightURLWithParams:@{
        @"$og_title": @"Branch TestBed",
        @"$og_description": @"A Spotlight link made with BranchLinkBuilder",
        @"deeplink_text": @"Opened from a Spotlight-indexed link",
    }
                              callback:^(NSDictionary * _Nullable params, NSError * _Nullable error) {
        if (error) {
            NSLog(@"Branch TestBed: could not create a Spotlight link: %@", error.localizedDescription);
            return;
        }
        NSLog(@"Branch TestBed: Spotlight URL: %@ (full payload: %@)", params[@"url"], params);
    }];

    // ── The blocking terminals ───────────────────────────────────────────
    // Both of these perform a synchronous network round trip, so on the main thread they freeze the
    // UI until the server answers — or for the full request timeout on a bad connection. They are
    // shown here on a background queue for that reason; prefer the callback form above.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // getShortURLWithLinkProperties: — equivalent to passing a nil ignoreUAString below.
        // Same long-link fallback on a server error, and with no error to check there is no way to
        // tell a fallback from a real short link.
        NSString *shortURL = [builder getShortURLWithLinkProperties:linkProperties];
        NSLog(@"Branch TestBed: short URL (blocking): %@", shortURL);

        // getShortURLWithLinkProperties:ignoreUAString: — names a User-Agent the Branch backend
        // should ignore, so a link-preview scrape is not counted as a click. Passing one also
        // bypasses the link cache read, so this call always reaches the network even though the
        // link options match the request above.
        NSString *ignoredUAURL =
            [builder getShortURLWithLinkProperties:linkProperties
                                    ignoreUAString:@"Mozilla/5.0 (compatible; TestBedScraper/1.0)"];
        NSLog(@"Branch TestBed: short URL (blocking, ignored UA): %@", ignoredUAURL);
    });
}

// pre init support is meant for extensions, for example, when Adobe axtension needs to pass in Adobe IDs
// before init session is called. This method will block the queue used by open/install requests until the
// the passsed in block completes
- (void)testDispatchToIsolationQueue:(Branch *)branch {
    [branch dispatchToIsolationQueue:^{
        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [branch setRequestMetadataKey:@"keykey" value:@"valuevalue"];
            dispatch_semaphore_signal(semaphore);
        });
        dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    }];
}

- (UIWindow *)bnc_keyWindow {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *window in windowScene.windows) {
                if (window.isKeyWindow) {
                    return window;
                }
            }
        }
    }
    return nil;
}

- (void) handleDeepLinkParams:(NSDictionary*)params error:(NSError*)error {
    if (error) {
        NSLog(@"Branch TestBed: Error deep linking: %@.", error.localizedDescription);
        return;
    }

    // Manual send example — pairs with "config.automaticOpenEvents = NO;" above. The link params
    // are already delivered here; add metadata from other SDKs, then send the held open yourself.
    // [[Branch sharedInstance] setRequestMetadataKey:@"adobe_id" value:[AdobeSDK getID]];
    // [[Branch sharedInstance] sendOpen];

    NSLog(@"Deep linked with params: %@", params);
    NSString *deeplinkText = [params objectForKey:@"deeplink_text"];
    if ([params[BRANCH_INIT_KEY_CLICKED_BRANCH_LINK] boolValue]) {

        UINavigationController *navigationController =
            (UINavigationController *)self.bnc_keyWindow.rootViewController;
        UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"Main" bundle:nil];
        LogOutputViewController *logOutputViewController =
            [storyboard instantiateViewControllerWithIdentifier:@"LogOutputViewController"];
        [navigationController pushViewController:logOutputViewController animated:YES];
        NSString *logOutput =
            [NSString stringWithFormat:@"Successfully Deeplinked:\n\n%@\nSession Details:\n\n%@",
                deeplinkText, [[[Branch sharedInstance] getLatestReferringParams] description]];
        logOutputViewController.logOutput = logOutput;

    } else {
        NSLog(@"Branch TestBed: Finished init with params\n%@", params.description);
    }
}

- (void) handleDeepLinkObject:(BranchUniversalObject*)object
               linkProperties:(BranchLinkProperties*)linkProperties
                        error:(NSError*)error {
    if (error) {
        NSLog(@"Branch TestBed: Error deep linking: %@.", error.localizedDescription);
        return;
    }

    NSLog(@"Deep linked with object: %@.", object);
    NSString *deeplinkText = object.contentMetadata.customMetadata[@"deeplink_text"];
    if (object.contentMetadata.customMetadata[BRANCH_INIT_KEY_CLICKED_BRANCH_LINK].boolValue) {
        UINavigationController *navigationController =
            (UINavigationController *)self.bnc_keyWindow.rootViewController;
        UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"Main" bundle:nil];
        LogOutputViewController *logOutputViewController =
            [storyboard instantiateViewControllerWithIdentifier:@"LogOutputViewController"];
        [navigationController pushViewController:logOutputViewController animated:YES];
        NSString *logOutput =
            [NSString stringWithFormat:@"Successfully Deeplinked!\n\nCustom Metadata Deeplink Text: %@\n\nSession Details:\n\n%@",
                deeplinkText, [[[Branch sharedInstance] getLatestReferringParams] description]];
        logOutputViewController.logOutput = logOutput;
    }
}

- (BOOL)application:(UIApplication *)application
continueUserActivity:(NSUserActivity *)userActivity
 restorationHandler:(void(^)(NSArray<id<UIUserActivityRestoring>>*restorableObjects))restorationHandler {

    NSLog(@"application:continueUserActivity:restorationHandler: invoked.\n"
           "ActivityType: %@ userActivity.webpageURL: %@",
           userActivity.activityType,
           userActivity.webpageURL.absoluteString);

    // Required. Returns YES if Branch Universal Link, else returns NO.
    // Add `branch_universal_link_domains` to .plist (String or Array) for custom domain(s).


    [self logLifecycleMarker:@"continueUserActivity"];
    [[Branch sharedInstance] requestDeepLinkDataWithUserActivity:userActivity];

    // Process non-Branch userActivities here...
    return YES;
}

- (void)applicationWillResignActive:(UIApplication *)application { [self logLifecycleMarker:@"applicationWillResignActive"]; }
- (void)applicationDidEnterBackground:(UIApplication *)application {
    [self logLifecycleMarker:@"applicationDidEnterBackground"];
    // Two main-queue hops land after the SDK's background clear; UIKit calls this delegate before posting the notification the SDK clears on, so one hop is not enough.
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [self logLatestReferringParams];
        });
    });
}
- (void)applicationDidBecomeActive:(UIApplication *)application {
    [self logLifecycleMarker:@"applicationDidBecomeActive"];
    [self logLatestReferringParams];
}

// Writes an L1 lifecycle marker to branchlogs.txt; the leading newline ends an unterminated SDK log entry.
- (void)logLifecycleMarker:(NSString *)name { [self processLogMessage:[NSString stringWithFormat:@"\n[TestBedLifecycle] %@\n", name]]; }

// Writes the accessor's current value to branchlogs.txt as compact single-line JSON.
- (void)logLatestReferringParams {
    NSDictionary *params = [[Branch sharedInstance] getLatestReferringParams] ?: @{};
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:params options:NSJSONWritingSortedKeys error:nil];
    NSString *jsonString = jsonData ? [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding] : @"{}";
    [self processLogMessage:[NSString stringWithFormat:@"\n[TestBedLifecycle] latestReferringParams %@\n", jsonString]];
}

- (void)setBranchLogFile {
    NSString *documentsDirectory = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *logFilePath = [documentsDirectory stringByAppendingPathComponent:@"branchlogs.txt"];

    // If the log file already exists, remove it to start fresh
    if ([[NSFileManager defaultManager] fileExistsAtPath:logFilePath]) {
        [[NSFileManager defaultManager] removeItemAtPath:logFilePath error:nil];
    }

    self.logFileName = logFilePath;
}


#pragma mark - Push Notifications (Optional)
/*
// Helper method
- (void)registerForPushNotifications:(UIApplication *)application {
    if ([[[UIDevice currentDevice] systemVersion] doubleValue] >= 8.0) {
        [application registerUserNotificationSettings:[UIUserNotificationSettings settingsForTypes:
            (UIUserNotificationTypeSound | UIUserNotificationTypeAlert | UIUserNotificationTypeBadge)
                categories:nil]];
        [application registerForRemoteNotifications];
    } else {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [application registerForRemoteNotificationTypes:
            (UIRemoteNotificationTypeNewsstandContentAvailability| UIRemoteNotificationTypeBadge |
                UIRemoteNotificationTypeSound | UIRemoteNotificationTypeAlert)];
        #pragma clang diagnostic pop
    }
}

- (void)application:(UIApplication *)application
didRegisterForRemoteNotificationsWithDeviceToken:(NSData*)deviceToken {
    NSString *tokenString = [BNCEncodingUtils hexStringFromData:deviceToken];
    NSLog(@"Registered for remote notifications with APN device token: '%@'.", tokenString);
}

- (void)application:(UIApplication *)application didReceiveRemoteNotification:(NSDictionary *)userInfo {
    [[Branch sharedInstance] requestDeepLinkDataWithUserInfo:userInfo];
    // process your non-Branch notification payload items here...
}

-(void)application:(UIApplication *)application
didFailToRegisterForRemoteNotificationsWithError:(NSError *)error {
    NSLog(@"Error registering for remote notifications: %@", error);
}
 */

// hook Function for SDK - Its for taking control of Logging messages.
void APPLogHookFunction(NSDate*_Nonnull timestamp, BranchLogLevel level, NSString*_Nullable message) {
    NSString *formattedMessage = [NSString stringWithFormat:@"%@ [%lu] %@", timestamp, (unsigned long)level, message];
    [appDelegate processLogMessage:formattedMessage];
}

// Mirrors config.loggingCallback into branchlogs.txt via APPLogHookFunction.
- (void)logBranchMessage:(NSString *)message level:(BranchLogLevel)level error:(NSError *)error {
    NSLog(@"[Branch] %@", message);
    NSString *logEntry = error
        ? [NSString stringWithFormat:@"Level: %lu, Message: %@, Error: %@", (unsigned long)level, message, error.localizedDescription]
        : [NSString stringWithFormat:@"Level: %lu, Message: %@", (unsigned long)level, message];
    APPLogHookFunction([NSDate date], level, logEntry);
}

// Mirrors config.requestTracingCallback into branchlogs.txt in the
// `[BranchLog] Got <url> Request: <jsonBody>` shape scripts/validate_l1_logs.py
// parses. The newline terminator keeps each request on its own line even
// when several fire back-to-back.
- (void)logBranchRequest:(NSString *)url
                  request:(NSDictionary *)request
                 response:(NSDictionary *)response
                    error:(NSError *)error
        requestServiceURL:(NSString *)requestServiceURL {
    NSLog(@"[Branch trace] %@ -> %@", url, response);

    // `url` is the referring Branch link (nil for an organic open); the wire
    // endpoint the L1 validator keys off is `requestServiceURL`.
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:(request ?: @{}) options:0 error:nil];
    NSString *jsonString = jsonData ? [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding] : @"{}";
    NSString *requestLine = [NSString stringWithFormat:@"[BranchLog] Got %@ Request: %@", requestServiceURL, jsonString];
    [self processLogMessage:[requestLine stringByAppendingString:@"\n"]];

    if (response) {
        NSString *responseLine = [NSString stringWithFormat:@"[BranchLog] Got Response for request (%@): %@", requestServiceURL, response];
        [self processLogMessage:[responseLine stringByAppendingString:@"\n"]];
        [self logLatestReferringParams];
    }
}

// Writes message to Log File.
- (void) processLogMessage:(NSString *)message {

    if (!self.logFileName)
        return;

    @synchronized (self) {
        NSFileHandle *fileHandle = [NSFileHandle fileHandleForWritingAtPath:self.logFileName];
        if (fileHandle){
            [fileHandle seekToEndOfFile];
            [fileHandle writeData:[message dataUsingEncoding:NSUTF8StringEncoding]];
            [fileHandle closeFile];
        } else {
            [message writeToFile:self.logFileName
                      atomically:NO
                        encoding:NSStringEncodingConversionAllowLossy
                           error:nil];
        }
    }
}

// Set log File. If another file with the same name exits, delete it,
// Different log files can be set for each command. This will make parsing of log files(for Test Automation) easier
- (void) setLogFile:(NSString*)fileName {

    if (!fileName) {
        self.logFileName = nil;
        return;
    }

    NSString *documentsDirectory = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *pathForLog =  [[NSString alloc] initWithFormat:@"%@/%@.txt" , documentsDirectory, fileName];

    if ( [[NSFileManager defaultManager] fileExistsAtPath:pathForLog]) {
        [[NSFileManager defaultManager] removeItemAtPath:pathForLog error:nil];
    }
    if (!self.logFileName) {
        self.PrevCommandLogFileName = self.logFileName = pathForLog;
    } else {
        self.PrevCommandLogFileName = self.logFileName;
        self.logFileName = pathForLog;
    }
}

#pragma mark - UNUserNotificationCenterDelegate

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions options))completionHandler {
    completionHandler(UNNotificationPresentationOptionAlert | UNNotificationPresentationOptionSound);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))completionHandler {
    [[Branch sharedInstance] requestDeepLinkDataWithUserInfo:response.notification.request.content.userInfo];
    completionHandler();
}

@end
