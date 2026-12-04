//
//  Branch_SDK.m
//  Branch-SDK
//
//  Created by Alex Austin on 6/5/14.
//  Copyright (c) 2014 Branch Metrics. All rights reserved.
//

#import "Branch.h"
#import "BranchConfiguration.h"
#import "BranchConfiguration+Private.h"
#import "BNCConfig.h"
#import "BNCCrashlyticsWrapper.h"
#import "BNCDeepLinkViewControllerInstance.h"
#import "BNCEncodingUtils.h"
#import "BNCLinkData.h"
#import "BNCNetworkService.h"
#import "BNCPreferenceHelper.h"
#import "BNCServerRequest.h"
#import "BNCServerRequestQueue.h"
#import "BNCServerResponse.h"
#import "BNCSystemObserver.h"
#import "BranchConstants.h"
#import "BranchInstallRequest.h"
#import "BranchJsonConfig.h"
#import "BranchOpenRequest.h"
#import "BranchUniversalObject.h"
#import "NSMutableDictionary+Branch.h"
#import "NSString+Branch.h"
#import "Branch+Validator.h"
#import "BNCApplication.h"
#import "BNCURLFilter.h"
#import "BNCDeviceInfo.h"
#import "BNCCallbackMap.h"
#import "BNCSKAdNetwork.h"
#import "BNCAppGroupsData.h"
#import "BNCPartnerParameters.h"
#import "BranchEvent.h"
#import "BNCPasteboard.h"
#import "NSError+Branch.h"
#import "BranchLogger.h"
#import "UIViewController+Branch.h"
#import "BNCReferringURLUtility.h"
#import "BNCServerAPI.h"
#import "BranchPluginSupport.h"
#import "BranchLogger.h"
#import "Private/BranchConfigurationController.h"
#import "BranchRequestOpen.h"
#import "BranchRequestDeepLink.h"

#if !TARGET_OS_TV
#import "BNCUserAgentCollector.h"
#import "BNCSpotlightService.h"
#import "BNCContentDiscoveryManager.h"
#import "BranchContentDiscoverer.h"
#import "BNCODMInfoCollector.h"
#endif

NSString * const BRANCH_FEATURE_TAG_SHARE = @"share";
NSString * const BRANCH_FEATURE_TAG_REFERRAL = @"referral";
NSString * const BRANCH_FEATURE_TAG_INVITE = @"invite";
NSString * const BRANCH_FEATURE_TAG_DEAL = @"deal";
NSString * const BRANCH_FEATURE_TAG_GIFT = @"gift";

NSString * const BRANCH_INIT_KEY_CHANNEL = @"~channel";
NSString * const BRANCH_INIT_KEY_FEATURE = @"~feature";
NSString * const BRANCH_INIT_KEY_TAGS = @"~tags";
NSString * const BRANCH_INIT_KEY_CAMPAIGN = @"~campaign";
NSString * const BRANCH_INIT_KEY_STAGE = @"~stage";
NSString * const BRANCH_INIT_KEY_CREATION_SOURCE = @"~creation_source";
NSString * const BRANCH_INIT_KEY_REFERRER = @"+referrer";
NSString * const BRANCH_INIT_KEY_PHONE_NUMBER = @"+phone_number";
NSString * const BRANCH_INIT_KEY_IS_FIRST_SESSION = @"+is_first_session";
NSString * const BRANCH_INIT_KEY_CLICKED_BRANCH_LINK = @"+clicked_branch_link";
static NSString * const BRANCH_PUSH_NOTIFICATION_PAYLOAD_KEY = @"branch";
static NSString * const BRANCH_DEFER_INIT_FOR_PLUGIN_RUNTIME_KEY = @"deferInitForPluginRuntime";

NSString * const BNCCanonicalIdList = @"$canonical_identifier_list";
NSString * const BNCPurchaseAmount = @"$amount";
NSString * const BNCPurchaseCurrency = @"$currency";
NSString * const BNCRegisterViewEvent = @"View";
NSString * const BNCAddToWishlistEvent = @"Add to Wishlist";
NSString * const BNCAddToCartEvent = @"Add to Cart";
NSString * const BNCPurchaseInitiatedEvent = @"Purchase Started";
NSString * const BNCPurchasedEvent = @"Purchased";
NSString * const BNCShareInitiatedEvent = @"Share Started";
NSString * const BNCShareCompletedEvent = @"Share Completed";

NSString * const BNCSpotlightFeature = @"spotlight";

BranchAttributionLevel const BranchAttributionLevelFull = @"FULL";
BranchAttributionLevel const BranchAttributionLevelReduced = @"REDUCED";
BranchAttributionLevel const BranchAttributionLevelMinimal = @"MINIMAL";
BranchAttributionLevel const BranchAttributionLevelNone = @"NONE";

#ifndef CSSearchableItemActivityIdentifier
#define CSSearchableItemActivityIdentifier @"kCSSearchableItemActivityIdentifier"
#endif

#pragma mark - Load Categories

// Depending on linker settings, static compilation can omit ObjC categories leading to a runtime error.
// These no-op static initializers force the category to load.
void ForceCategoriesToLoad(void);
void ForceCategoriesToLoad(void) {
    BNCForceNSErrorCategoryToLoad();
    BNCForceNSStringCategoryToLoad();
    BNCForceNSMutableDictionaryCategoryToLoad();
    BNCForceBranchValidatorCategoryToLoad();
    BNCForceUIViewControllerCategoryToLoad();
}

#pragma mark - BranchLink

@implementation BranchLink

+ (BranchLink*) linkWithUniversalObject:(BranchUniversalObject*)universalObject
                             properties:(BranchLinkProperties*)linkProperties {
    BranchLink *link = [[BranchLink alloc] init];
    link.universalObject = universalObject;
    link.linkProperties = linkProperties;
    return link;
}

@end

#pragma mark - Branch

@interface BNCServerRequestQueue (DeferredForegroundOpen)
- (BOOL)addDeferredForegroundOpenCheck:(dispatch_block_t)block;
- (BOOL)hasUnfinishedInitRequest;
- (BOOL)hasUnfinishedInstallOrOpen;
- (BOOL)hasUnfinishedDeepLinkRequest;
- (void)cancelPendingDeepLinkRequestsForSceneIdentifier:(NSString *)sceneIdentifier;
- (BOOL)hasPendingManualOpen;
- (NSOperation *)enqueue:(BNCServerRequest *)request afterUnfinishedDeepLinkRequests:(NSOperationQueuePriority)priority;
@end

@interface Branch() <BranchDeepLinkingControllerCompletionDelegate> {
    NSInteger _networkCount;
    BOOL _openSentThisForegroundPeriod;
    BOOL _resignedSinceActivation;
    NSDictionary *_heldAttributedOpenResponse;
    BOOL _openOwedAtOptIn;
    BOOL _automaticOpenEvents;
}

// This isolation queue protects branch initialization and ensures things are processed in order.
@property (nonatomic, strong, readwrite) dispatch_queue_t isolationQueue;

@property (strong, nonatomic) BNCServerInterface *serverInterface;
@property (strong, nonatomic) BNCServerRequestQueue *requestQueue;
@property (strong, nonatomic) dispatch_semaphore_t processing_sema;
@property (assign, nonatomic) NSInteger networkCount;
@property (strong, nonatomic) BNCLinkCache *linkCache;
@property (strong, nonatomic) BNCPreferenceHelper *preferenceHelper;
@property (strong, nonatomic) NSMutableDictionary *deepLinkControllers;
@property (weak,   nonatomic) UIViewController *deepLinkPresentingController;
@property (strong, nonatomic) NSDictionary *deepLinkDebugParams;
@property (strong, nonatomic) NSMutableArray *allowedSchemeList;
@property (strong, nonatomic) BNCURLFilter *urlFilter;
@property (strong, nonatomic, readwrite) BNCURLFilter *userURLFilter;
// Test seam for the application state; nil reads UIApplication.sharedApplication.
@property (strong, nonatomic, nullable) id application;

@property (strong, nonatomic) BNCServerAPI *serverAPI;

#if !TARGET_OS_TV
@property (strong, nonatomic) BNCContentDiscoveryManager *contentDiscoveryManager;
#endif

// Whether the SDK sends opens automatically, mirrored from BranchConfiguration.
@property (nonatomic, assign) BOOL automaticOpenEvents;

// Set by every open enqueue. Reset by the first activation after a resign and by
// -applicationDidEnterBackground; it does not gate ordering.
@property (nonatomic, assign) BOOL openSentThisForegroundPeriod;

// Set by -applicationWillResignActive; consumed by the next -applicationDidBecomeActive or by a link
// the system delivers before it.
@property (nonatomic, assign) BOOL resignedSinceActivation;

// Set when an open was requested while attribution was NONE; sent when attribution leaves NONE.
@property (nonatomic, assign) BOOL openOwedAtOptIn;

// Support for deferred SDK initialization. Used to support slow plugin runtime startup.
// This is enabled by setting deferInitForPluginRuntime to true in branch.json
@property (nonatomic, assign, readwrite) BOOL deferInitForPluginRuntime;
@property (nonatomic, copy, nullable) void (^cachedInitBlock)(void);
@property (nonatomic, copy, readwrite) NSString *cachedURLString;

@property (nonatomic, copy, nullable) callbackWithParamsAndScene deepLinkHandler;
@property (nonatomic, strong) NSMutableDictionary<NSString *, callbackWithParamsAndScene> *sceneDeepLinkHandlers;
// Keys of sceneDeepLinkHandlers, oldest registration first.
@property (nonatomic, strong) NSMutableArray<NSString *> *sceneDeepLinkHandlerOrder;

// Private method used internally
- (void)clearLinkIdentifiers;
- (void)requestDeepLinkData:(nullable NSString *)branchLink;
- (void)requestDeepLinkData:(nullable NSString *)branchLink sceneIdentifier:(nullable NSString *)sceneIdentifier;
- (void)enqueueUnattributedOpen;
- (void)enqueueAttributedOpenWithResponseData:(NSDictionary *)responseData;
- (BOOL)shouldSendAutomaticUnattributedOpen;
- (void)sendAutomaticUnattributedOpen;
- (void)handleResolvedLinkResponse:(NSDictionary *)responseData;
- (BOOL)hasHeldAttributedOpenResponse;
- (void)sendHeldAttributedOpen;
- (void)sendOpenAtBackground;
- (void)warnIfOpenWaitsForSendOpen;

@end

@implementation Branch

#pragma mark - Public methods

#pragma mark - Shared Instance Accessor

// Tracks whether +initialize: has already created and configured the singleton, so a second call
// warns and no-ops rather than re-applying setter side-effects to a running SDK.
static BOOL bnc_didInitializeWithConfiguration = NO;
static BOOL bnc_useTestBranchKey = NO;
static NSString *bnc_branchKey = nil;

+ (instancetype)sharedInstance {
    // The singleton must be configured exactly once at launch via +initialize:. Accessing it before
    // then is a programming error: there is no key/configuration to build the instance from, and any
    // deep link handling would silently drop attribution.
    @synchronized ([Branch class]) {
        if (!bnc_didInitializeWithConfiguration) {
            NSString *errorMessage = @"[Branch sharedInstance] was called before [Branch initialize:]. "
                                      "Call +[Branch initialize:] with a BranchConfiguration in your "
                                      "application:didFinishLaunchingWithOptions: before accessing the "
                                      "shared instance.";
            NSError *initError = [NSError branchErrorWithCode:BNCInitError localizedMessage:errorMessage];
            [[BranchLogger shared] logError:errorMessage error:initError];
            return nil;
        }
    }
    return [Branch getInstanceInternal:self.class.branchKey];
}

// Test-only: clears the reinitialization guard so a subsequent +initialize: runs its side-effects
// again. Not declared in the public header; exposed to tests via a category.
+ (void)resetInitializationGuardForTesting {
    @synchronized ([Branch class]) {
        bnc_didInitializeWithConfiguration = NO;
    }
}

+ (Branch *)initialize:(BranchConfiguration *)configuration {
    if (!configuration) {
        NSString *errorMessage = @"A BranchConfiguration is required to initialize Branch.";
        NSError *configurationError = [NSError branchErrorWithCode:BNCInvalidConfigurationError localizedMessage:errorMessage];
        [[BranchLogger shared] logError:errorMessage error:configurationError];
        [[BranchLogger shared] logError:@"Failed to initialize Branch" error:nil];
        return nil;
    }

    // Logging is applied before validation: a rejected configuration is reported only through the
    // logger, so the caller's logLevel/loggingCallback must be live before anything can be rejected.
    [Branch applyLoggingConfiguration:configuration];

    // Logs an actionable message naming the first invalid field.
    if (![configuration validate:NULL]) {
        [[BranchLogger shared] logError:@"Failed to initialize Branch" error:nil];
        return nil;
    }

    // Single canonical initialization entry point. Guard against reinitializing the singleton:
    // once created, re-running the setter side-effects below would mutate a running SDK.

    Branch *branch = nil;
    @synchronized ([Branch class]) {
        if (bnc_didInitializeWithConfiguration) {
            [[BranchLogger shared] logWarning:@"Warning, attempted to reinitialize Branch SDK singleton!" error:nil];
            return [Branch getInstanceInternal:self.class.branchKey];
        }
        bnc_didInitializeWithConfiguration = YES;

        // --- Settings that must be applied before the singleton is created ---

        // Custom network service class is set-once and must precede singleton creation.
        if (configuration.remoteInterface) {
            [Branch setNetworkServiceClass:configuration.remoteInterface];
        }

        // Set the branch key. -validate: has checked its prefix, which selects test or live.
        bnc_branchKey = [configuration.branchKey copy];
        bnc_useTestBranchKey = [bnc_branchKey hasPrefix:@"key_test_"];
        if (bnc_useTestBranchKey) {
            [[BranchLogger shared] logWarning:@"You are using your test app's Branch Key. Remember to change it to live Branch Key for production deployment." error:nil];
        }
        [BranchConfigurationController sharedInstance].branchKeySource = BRANCH_KEY_SOURCE_INIT_FUNCTION;

        // --- Create (or fetch) the singleton ---
        // Note: the constructor applies branch.json values (apiUrl, logging, cppLevel). Caller-supplied
        // settings that overlap with branch.json are (re)applied AFTER this so the caller wins and
        // branch.json serves only as a fallback.
        branch = [Branch getInstanceInternal:self.branchKey];

        // --- Settings applied to the instance / shared preference helper (caller wins) ---
        [Branch applyConfiguration:configuration toBranch:branch];
    }

    return branch;
}

// A caller who supplied a callback or assigned logLevel owns the logger state. Called twice: once
// before validation, so a rejected configuration still reports through the caller's own logger, and
// again from applyConfiguration: after singleton creation, so the branch.json enableLogging toggle
// cannot override an explicit choice. Both paths are plain assignments, so the repeat is a no-op.
+ (void)applyLoggingConfiguration:(BranchConfiguration *)configuration {
    [Branch applyLoggingConfiguration:configuration onlyAssignedValues:NO];
}

// When onlyAssigned is YES and logLevel is unassigned, a new loggingCallback keeps the current
// threshold if logging is already enabled.
+ (void)applyLoggingConfiguration:(BranchConfiguration *)configuration onlyAssignedValues:(BOOL)onlyAssigned {
    if (configuration.loggingCallback) {
        BranchLogger *logger = [BranchLogger shared];
        BOOL keepThreshold = onlyAssigned && !configuration.logLevelWasSet && logger.loggingEnabled;
        BranchLogLevel level = keepThreshold ? logger.logLevelThreshold : configuration.logLevel;
        [Branch enableLoggingAtLevel:level withCallback:configuration.loggingCallback];
    } else if (configuration.logLevelWasSet) {
        BranchLogger *logger = [BranchLogger shared];
        logger.loggingEnabled = YES;
        logger.logLevelThreshold = configuration.logLevel;
    }
}

// Applies every configuration value that depends on the singleton already existing.
+ (void)applyConfiguration:(BranchConfiguration *)configuration toBranch:(Branch *)branch {
    // Pasteboard
    if (configuration.checkPasteboardOnInstall) {
        [branch checkPasteboardOnInstall];
    }

    // App Clip
    if (configuration.appClipAppGroup) {
        [branch setAppClipAppGroup:configuration.appClipAppGroup];
    }

    [Branch applyUpdatableConfiguration:configuration toBranch:branch onlyAssignedValues:NO];

    if (configuration.attributionLevel) {
        branch.openOwedAtOptIn = NO;
        @synchronized (branch) {
            branch->_heldAttributedOpenResponse = nil;
        }
        [branch setConsumerProtectionAttributionLevel:configuration.attributionLevel resetSession:NO];
    }

    // A configured Branch has sent nothing yet, so the foreground-period marker starts clear. A no-op
    // in production, where this runs once per process; it matters when a test reconfigures the singleton.
    branch.openSentThisForegroundPeriod = NO;
    branch.resignedSinceActivation = NO;
    branch.openOwedAtOptIn = NO;
}

// Returns whether a value should be applied. Always YES when onlyAssigned is NO. Otherwise YES only
// for an assigned value with no validationMessage; an invalid value logs a warning and returns NO.
+ (BOOL)shouldApplyValueWasSet:(BOOL)wasSet
             validationMessage:(nullable NSString *)validationMessage
            onlyAssignedValues:(BOOL)onlyAssigned {
    if (!onlyAssigned) {
        return YES;
    }
    if (!wasSet) {
        return NO;
    }
    if (validationMessage) {
        [[BranchLogger shared] logWarning:[NSString stringWithFormat:@"%@ Ignoring the updated value.", validationMessage] error:nil];
        return NO;
    }
    return YES;
}

// Applies the configuration values that +updateConfiguration: may change after initialization.
// When onlyAssigned is YES, unassigned and invalid values are skipped. Attribution level is applied
// by each caller.
+ (void)applyUpdatableConfiguration:(BranchConfiguration *)configuration toBranch:(Branch *)branch onlyAssignedValues:(BOOL)onlyAssigned {
    [Branch applyLoggingConfiguration:configuration onlyAssignedValues:onlyAssigned];

    // Request tracing & custom endpoints. On an update, an assigned nil or empty value clears.
    if (onlyAssigned ? configuration.requestTracingCallbackWasSet : configuration.requestTracingCallback != nil) {
        [Branch setCallbackForTracingRequests:configuration.requestTracingCallback];
    }
    if (configuration.apiUrl &&
        [Branch shouldApplyValueWasSet:YES validationMessage:[configuration apiUrlValidationMessage] onlyAssignedValues:onlyAssigned]) {
        [Branch setAPIUrl:configuration.apiUrl];
    }
    if (configuration.safeTrackAPIUrl &&
        [Branch shouldApplyValueWasSet:YES validationMessage:[configuration safeTrackAPIUrlValidationMessage] onlyAssignedValues:onlyAssigned]) {
        [Branch setSafetrackAPIURL:configuration.safeTrackAPIUrl];
    }

    // Identity & environment. These mutate the BNCServerAPI / BNCPreferenceHelper singletons, whose
    // values are read lazily at request time, so they don't need to precede singleton creation.
    // Assigned rather than only turned on, so `euEndpoint = NO` can undo a prior EU routing choice.
    // A configuration that never touches euEndpoint leaves the current routing alone.
    if (configuration.euEndpointWasSet) {
        [BNCServerAPI sharedInstance].useEUServers = configuration.euEndpoint;
    }
    if (configuration.cdnBaseUrl) {
        [BranchPluginSupport setCDNBaseUrl:configuration.cdnBaseUrl];
    }

    // Network
    if ([Branch shouldApplyValueWasSet:configuration.networkTimeoutWasSet
                     validationMessage:[configuration networkTimeoutValidationMessage]
                    onlyAssignedValues:onlyAssigned]) {
        [branch setNetworkTimeout:configuration.networkTimeout];
    }
    if ([Branch shouldApplyValueWasSet:configuration.retryCountWasSet
                     validationMessage:[configuration retryCountValidationMessage]
                    onlyAssignedValues:onlyAssigned]) {
        [branch setMaxRetries:configuration.retryCount];
    }
    if ([Branch shouldApplyValueWasSet:configuration.retryIntervalWasSet
                     validationMessage:[configuration retryIntervalValidationMessage]
                    onlyAssignedValues:onlyAssigned]) {
        [branch setRetryInterval:configuration.retryInterval];
    }
    if ([Branch shouldApplyValueWasSet:configuration.thirdPartyAPIsWaitTimeWasSet
                     validationMessage:[configuration thirdPartyAPIsWaitTimeValidationMessage]
                    onlyAssignedValues:onlyAssigned]) {
        [Branch setSDKWaitTimeForThirdPartyAPIs:configuration.thirdPartyAPIsWaitTime];
    }

    // Privacy & attribution
    if (configuration.dmaParameters) {
        [branch setDMAParameters:configuration.dmaParameters];
    }

    // URL collection
    if (onlyAssigned ? configuration.allowedSchemesWasSet : configuration.allowedSchemes.count > 0) {
        [branch setAllowedSchemes:configuration.allowedSchemes];
    }
    if (onlyAssigned ? configuration.urlPatternsToIgnoreWasSet : configuration.urlPatternsToIgnore.count > 0) {
        [branch setUrlPatternsToIgnore:configuration.urlPatternsToIgnore];
    }

    // Request metadata
    for (NSString *key in configuration.requestMetadata) {
        [branch setRequestMetadataKey:key value:configuration.requestMetadata[key]];
    }

    // Debugging
    if (onlyAssigned ? configuration.deepLinkDebugParamsWasSet : configuration.deepLinkDebugParams != nil) {
        [branch setDeepLinkDebugMode:configuration.deepLinkDebugParams];
    }

    // Open tracking: when automatic open tracking is disabled the developer is responsible for -sendOpen.
    if ([Branch shouldApplyValueWasSet:configuration.automaticOpenEventsWasSet validationMessage:nil onlyAssignedValues:onlyAssigned]) {
        branch.automaticOpenEvents = configuration.automaticOpenEvents;
    }
}

+ (void)updateConfiguration:(BranchConfiguration *)configuration {
    if (!configuration) {
        NSString *errorMessage = @"A BranchConfiguration is required to update Branch.";
        NSError *configurationError = [NSError branchErrorWithCode:BNCInvalidConfigurationError localizedMessage:errorMessage];
        [[BranchLogger shared] logError:errorMessage error:configurationError];
        return;
    }

    Branch *branch = nil;
    BOOL wasAutomaticOpenEvents = NO;
    @synchronized ([Branch class]) {
        if (!bnc_didInitializeWithConfiguration) {
            NSString *errorMessage = @"+[Branch updateConfiguration:] was called before +[Branch initialize:].";
            NSError *initError = [NSError branchErrorWithCode:BNCInitError localizedMessage:errorMessage];
            [[BranchLogger shared] logError:errorMessage error:initError];
            return;
        }

        [Branch warnOnInitOnlyFieldsInConfiguration:configuration];

        branch = [Branch getInstanceInternal:self.branchKey];
        wasAutomaticOpenEvents = branch.automaticOpenEvents;
        [Branch applyUpdatableConfiguration:configuration toBranch:branch onlyAssignedValues:YES];
    }

    // Applies a changed attribution level, starting a new session only when leaving NONE.
    BranchAttributionLevel level = configuration.attributionLevel;
    if (level && ![level isEqualToString:[BNCPreferenceHelper sharedInstance].attributionLevel]) {
        [branch setConsumerProtectionAttributionLevel:level resetSession:[Branch attributionLevelNone]];
    }

    // Sends any held attributed open when automatic open tracking was just turned on.
    if (!wasAutomaticOpenEvents && branch.automaticOpenEvents) {
        [branch sendHeldAttributedOpen];
    }
}

// Logs a warning for each initialization-only field that differs from the running SDK. None of
// these fields are applied by +updateConfiguration:.
+ (void)warnOnInitOnlyFieldsInConfiguration:(BranchConfiguration *)configuration {
    if (![configuration.branchKey isEqualToString:self.branchKey]) {
        [[BranchLogger shared] logWarning:@"branchKey is set once by +[Branch initialize:]. Ignoring the updated value." error:nil];
    }
    if (configuration.remoteInterface && configuration.remoteInterface != [Branch networkServiceClass]) {
        [[BranchLogger shared] logWarning:@"remoteInterface is set once by +[Branch initialize:]. Ignoring the updated value." error:nil];
    }
    if (configuration.appClipAppGroup && ![configuration.appClipAppGroup isEqualToString:[BNCAppGroupsData shared].appGroup]) {
        [[BranchLogger shared] logWarning:@"appClipAppGroup is set once by +[Branch initialize:]. Ignoring the updated value." error:nil];
    }
    if (configuration.checkPasteboardOnInstall && ![BNCPasteboard sharedInstance].checkOnInstall) {
        [[BranchLogger shared] logWarning:@"checkPasteboardOnInstall is set once by +[Branch initialize:]. Ignoring the updated value." error:nil];
    }
}

- (id)initWithInterface:(BNCServerInterface *)interface
                  queue:(BNCServerRequestQueue *)queue
                  cache:(BNCLinkCache *)cache
       preferenceHelper:(BNCPreferenceHelper *)preferenceHelper
                    key:(NSString *)key {

    self = [super init];
    if (!self) return self;

    // Initialize instance variables
    self.isolationQueue = dispatch_queue_create([@"branchIsolationQueue" UTF8String], DISPATCH_QUEUE_SERIAL);

    _serverInterface = interface;
    _serverInterface.preferenceHelper = preferenceHelper;
    _requestQueue = queue;
    _linkCache = cache;
    _preferenceHelper = preferenceHelper;
    _processing_sema = dispatch_semaphore_create(1);
    _networkCount = 0;
    _automaticOpenEvents = YES;
    _deepLinkControllers = [[NSMutableDictionary alloc] init];
    _sceneDeepLinkHandlers = [[NSMutableDictionary alloc] init];
    _sceneDeepLinkHandlerOrder = [[NSMutableArray alloc] init];
    _allowedSchemeList = [[NSMutableArray alloc] init];
    _serverAPI = [BNCServerAPI sharedInstance];

    #if !TARGET_OS_TV
    _contentDiscoveryManager = [[BNCContentDiscoveryManager alloc] init];
    #endif

    self.urlFilter = [BNCURLFilter new];
    [self.urlFilter useSavedPatternList];
    self.userURLFilter = nil;

    [BranchOpenRequest setWaitNeededForOpenResponseLock];

    // Register for notifications
    NSNotificationCenter *notificationCenter = [NSNotificationCenter defaultCenter];
    [notificationCenter
        addObserver:self
        selector:@selector(applicationWillResignActive)
        name:UIApplicationWillResignActiveNotification
        object:nil];

    [notificationCenter
        addObserver:self
        selector:@selector(applicationDidEnterBackground)
        name:UIApplicationDidEnterBackgroundNotification
        object:nil];

    [notificationCenter
        addObserver:self
        selector:@selector(applicationDidBecomeActive)
        name:UIApplicationDidBecomeActiveNotification
        object:nil];

    #if !TARGET_OS_TV
    [notificationCenter
        addObserver:self
        selector:@selector(sceneDidDisconnect:)
        name:UISceneDidDisconnectNotification
        object:nil];
    #endif

    // queue up async data loading
    [self loadApplicationData];
    [self loadUserAgent];

    BranchJsonConfig *config = BranchJsonConfig.instance;
    self.deferInitForPluginRuntime = config.deferInitForPluginRuntime;
    [BranchConfigurationController sharedInstance].deferInitForPluginRuntime = self.deferInitForPluginRuntime;


    if (config.apiUrl) {
        [Branch setAPIUrl:config.apiUrl];
    }

    if (config.enableLogging) {
        [Branch enableLogging];
    }

    if (config.checkPasteboardOnInstall) {
        [self checkPasteboardOnInstall];
    }

    if (config.cppLevel) {
        // Runs during singleton construction, so route through self rather than the shared accessor
        // (which would re-enter this constructor's dispatch_once).
        if ([config.cppLevel caseInsensitiveCompare:@"FULL"] == NSOrderedSame) {
            [self setConsumerProtectionAttributionLevel:BranchAttributionLevelFull];
        } else if ([config.cppLevel caseInsensitiveCompare:@"REDUCED"] == NSOrderedSame) {
            [self setConsumerProtectionAttributionLevel:BranchAttributionLevelReduced];
        } else if ([config.cppLevel caseInsensitiveCompare:@"MINIMAL"] == NSOrderedSame) {
            [self setConsumerProtectionAttributionLevel:BranchAttributionLevelMinimal];
        } else if ([config.cppLevel caseInsensitiveCompare:@"NONE"] == NSOrderedSame) {
            [self setConsumerProtectionAttributionLevel:BranchAttributionLevelNone];
        } else {
            NSLog(@"Invalid CPP Level set in branch.json: %@", config.cppLevel);
        }
    }

    [self.requestQueue configureWithServerInterface:_serverInterface branchKey:key preferenceHelper:preferenceHelper];
    return self;
}

static Class bnc_networkServiceClass = NULL;
static callbackForTracingRequests bnc_tracingCallback = nil;

+ (void)setNetworkServiceClass:(Class)networkServiceClass {
    @synchronized ([Branch class]) {
        if (bnc_networkServiceClass) {
            [[BranchLogger shared] logError:@"The Branch network service class is already set. Ignoring attempt to set it again." error:nil];
            return;
        }
        if (![networkServiceClass conformsToProtocol:@protocol(BNCNetworkServiceProtocol)]) {
            [[BranchLogger shared] logError:[NSString stringWithFormat:@"Class '%@' doesn't conform to protocol '%@'.",
                                             NSStringFromClass(networkServiceClass),
                                             NSStringFromProtocol(@protocol(BNCNetworkServiceProtocol))] error:nil];

            return;
        }
        bnc_networkServiceClass = networkServiceClass;
    }
}

+ (Class)networkServiceClass {
    @synchronized ([Branch class]) {
        if (!bnc_networkServiceClass) bnc_networkServiceClass = [BNCNetworkService class];
        return bnc_networkServiceClass;
    }
}

#pragma mark - BrachActivityItemProvider methods
#if !TARGET_OS_TV

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:nil feature:nil stage:nil campaign:nil alias:nil delegate:nil];
}

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params feature:(NSString *)feature {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:nil feature:feature stage:nil campaign:nil alias:nil delegate:nil];
}

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params feature:(NSString *)feature stage:(NSString *)stage {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:nil feature:feature stage:stage campaign:nil alias:nil delegate:nil];
}

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params feature:(NSString *)feature stage:(NSString *)stage tags:(NSArray *)tags {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:tags feature:feature stage:stage campaign:nil alias:nil delegate:nil];
}

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params feature:(NSString *)feature stage:(NSString *)stage campaign:(NSString *)campaign tags:(NSArray *)tags alias:(NSString *)alias {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:tags feature:feature stage:stage campaign:campaign alias:alias delegate:nil];
}

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params feature:(NSString *)feature stage:(NSString *)stage tags:(NSArray *)tags alias:(NSString *)alias {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:tags feature:feature stage:stage campaign:nil alias:alias delegate:nil];
}

+ (BranchActivityItemProvider *)getBranchActivityItemWithParams:(NSDictionary *)params feature:(NSString *)feature stage:(NSString *)stage tags:(NSArray *)tags alias:(NSString *)alias delegate:(id <BranchActivityItemProviderDelegate>)delegate {
    return [[BranchActivityItemProvider alloc] initWithParams:params tags:tags feature:feature stage:stage campaign:nil alias:alias delegate:delegate];
}

#endif

#pragma mark - Configuration methods

+ (void)resetBranchKey {
    bnc_branchKey = nil;
}

+ (BOOL)useTestBranchKey {
    @synchronized (self) {
        return bnc_useTestBranchKey;
    }
}

+ (NSString *)branchKey {
    @synchronized (self) {
        return bnc_branchKey;
    }
}

+ (BOOL)branchKeyIsSet {
    @synchronized (self) {
        return (bnc_branchKey.length) ? YES : NO;
    }
}

- (void)enableLogging {
    [Branch enableLogging];
}

- (void)enableLoggingAtLevel:(BranchLogLevel)logLevel withCallback:(nullable BranchLogCallback)callback {
    [Branch enableLoggingAtLevel:logLevel withCallback:callback];
}

+ (void)enableLogging {
    BranchLogger *logger = [BranchLogger shared];
    logger.loggingEnabled = YES;
    logger.logLevelThreshold = BranchLogLevelDebug;
}

+ (void)enableLoggingAtLevel:(BranchLogLevel)logLevel withCallback:(nullable BranchLogCallback)callback {
    BranchLogger *logger = [BranchLogger shared];
    logger.loggingEnabled = YES;
    logger.logLevelThreshold = logLevel;
    if (callback) {
        logger.logCallback = callback;
    }
}

+ (void)enableLoggingAtLevel:(BranchLogLevel)logLevel withAdvancedCallback:(BranchAdvancedLogCallback)callback {
    BranchLogger *logger = [BranchLogger shared];
    logger.loggingEnabled = YES;
    logger.logLevelThreshold = logLevel;
    if (callback) {
        logger.advancedLogCallback = callback;
    }
}

+ (void)setAPIUrl:(NSString *)url {
    if ([url hasPrefix:@"http://"] || [url hasPrefix:@"https://"] ){
        [BNCServerAPI sharedInstance].customAPIURL = url;
    } else {
        [[BranchLogger shared] logWarning:@"Ignoring invalid custom API URL" error:nil];
    }
}

+ (void)setSafetrackAPIURL:(NSString *)url {
    if ([url hasPrefix:@"http://"] || [url hasPrefix:@"https://"] ){
        [BNCServerAPI sharedInstance].customSafeTrackAPIURL = url;
    } else {
        [[BranchLogger shared] logWarning:@"Ignoring invalid custom Safe Track API URL" error:nil];
    }
}

- (void)validateSDKIntegration {
    [self validateSDKIntegrationCore];
}

- (BOOL)isUserIdentified {
    return self.preferenceHelper.userAlias != nil;
}

- (void)setNetworkTimeout:(NSTimeInterval)timeout {
    self.preferenceHelper.timeout = timeout;
}

- (void)setMaxRetries:(NSInteger)maxRetries {
    self.preferenceHelper.retryCount = maxRetries;
}

- (void)setRetryInterval:(NSTimeInterval)retryInterval {
    self.preferenceHelper.retryInterval = retryInterval;
}

+ (void)setSDKWaitTimeForThirdPartyAPIs:(NSTimeInterval)waitTime {
    @synchronized(self) {
        if (waitTime <= 0) {
            [[BranchLogger shared] logWarning:@"Invalid waitTime value. It must be greater than 0. Using default value." error:nil];
            return;
        }
        if (waitTime > 10) {
            [[BranchLogger shared] logWarning:@"Invalid waitTime value. It must not exceed 10 seconds. Using default value." error:nil];
            return;
        }
        [BNCPreferenceHelper sharedInstance].thirdPartyAPIsWaitTime = waitTime;
    }
}

- (void)setRequestMetadataKey:(NSString *)key value:(NSString *)value {
    [self.preferenceHelper setRequestMetadataKey:key value:value];
}

+ (BOOL)attributionLevelNone {
    @synchronized (self) {
        return [[BNCPreferenceHelper sharedInstance].attributionLevel isEqualToString:BranchAttributionLevelNone];
    }
}

+ (void)setReferrerGbraidValidityWindow:(NSTimeInterval)validityWindow{
    @synchronized(self) {
        [BNCPreferenceHelper sharedInstance].referringURLQueryParameters[BRANCH_REQUEST_KEY_REFERRER_GBRAID][BRANCH_URL_QUERY_PARAMETERS_VALIDITY_WINDOW_KEY] = @(validityWindow);
    }
}

+ (void)setODMInfo:(NSString *)odmInfo andFirstOpenTimestamp:(NSDate *) firstOpenTimestamp {
#if !TARGET_OS_TV
    @synchronized (self) {
        [[BNCPreferenceHelper sharedInstance] setOdmInfo:odmInfo];
        [BNCPreferenceHelper sharedInstance].odmInfoInitDate = firstOpenTimestamp;
    }
#else
    [[BranchLogger shared] logWarning:@"setODMInfo not supported on tvOS." error:nil];
#endif

}

+ (void)setAnonID:(NSString *)anonID {
    @synchronized (self) {
        if (anonID && [anonID isKindOfClass:[NSString class]]) {
            [BNCPreferenceHelper sharedInstance].anonID = anonID;
        } else {
            [[BranchLogger shared] logWarning:@"Invalid anonID provided. Must be a non-nil NSString." error:nil];
        }
    }
}

- (void)setDMAParameters:(BranchDMAParameters *)dmaParameters {
    if (!dmaParameters) {
        [[BranchLogger shared] logWarning:@"Invalid DMA parameters provided. Must be a non-nil BranchDMAParameters." error:nil];
        return;
    }

    self.preferenceHelper.eeaRegion = dmaParameters.eeaRegion;
    self.preferenceHelper.adPersonalizationConsent = dmaParameters.adPersonalizationConsent;
    self.preferenceHelper.adUserDataUsageConsent = dmaParameters.adUserDataUsageConsent;

    [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Setting DMA parameters to eeaRegion: %d, adPersonalizationConsent: %d, adUserDataUsageConsent: %d", dmaParameters.eeaRegion, dmaParameters.adPersonalizationConsent, dmaParameters.adUserDataUsageConsent] error:nil];
}

- (void)setConsumerProtectionAttributionLevel:(BranchAttributionLevel)level {
    [self setConsumerProtectionAttributionLevel:level resetSession:YES];
}

- (void)setConsumerProtectionAttributionLevel:(BranchAttributionLevel)level resetSession:(BOOL)resetSession {
    BOOL wasNone = [self.preferenceHelper.attributionLevel isEqualToString:BranchAttributionLevelNone];
    self.preferenceHelper.attributionLevel = level;

    [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Setting Consumer Protection Attribution Level to %@", level] error:nil];

    //Set tracking to disabled if consumer protection attribution level is changed to BranchAttributionLevelNone. Otherwise, keep tracking enabled.
    if (level == BranchAttributionLevelNone) {
        //Disable Tracking
        [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Disabling attribution events due to Consumer Protection Attribution Level being %@.", level] error:nil];

        // Clear partner parameters
        [[BNCPartnerParameters shared] clearAllParameters];

        // A manual open that has not started is about to be cancelled; remember that it is owed.
        if ([self.requestQueue hasPendingManualOpen]) {
            self.openOwedAtOptIn = YES;
        }

        // This is an instance method on the singleton, and it can run during singleton construction
        // (via the branch.json cppLevel path), so operate on self rather than re-entering the accessor.
        [self clearNetworkQueue];
        [self.linkCache clear];
        // Release the lock in case it's locked:
        [BranchOpenRequest releaseOpenResponseLock];
    } else {
        //Enable Tracking
        [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Enabling attribution events due to Consumer Protection Attribution Level being %@.", level] error:nil];

        BOOL openDue = wasNone && (self.openOwedAtOptIn || [self hasHeldAttributedOpenResponse]);
        if (openDue) {
            self.openOwedAtOptIn = NO;
            [self enqueueManualOpenNow];
        } else if (resetSession && self.automaticOpenEvents) {
            [self enqueueUnattributedOpen];
        }
    }
}

+ (void) setCallbackForTracingRequests: (callbackForTracingRequests) callback {
    bnc_tracingCallback = callback;
}

- (void)setDeepLinkDebugMode:(NSDictionary *)debugParams {
    self.deepLinkDebugParams = debugParams;
}

- (void)setAllowedSchemes:(NSArray *)schemes {
    self.allowedSchemeList = [schemes mutableCopy];
}

- (void)setUrlPatternsToIgnore:(NSArray<NSString*>*)urlsToIgnore {
    self.userURLFilter = [[BNCURLFilter alloc] init];
    [self.userURLFilter useCustomPatternList:urlsToIgnore];
}

// This is currently the same as handleDeeplink
- (BOOL)handleDeepLinkWithNewSession:(NSURL *)url {
    return [self handleDeepLink:url sceneIdentifier:nil];
}

- (BOOL)handleDeepLink:(NSURL *)url {
    return [self handleDeepLink:url sceneIdentifier:nil];
}

- (BOOL)handleDeepLink:(NSURL *)url sceneIdentifier:(NSString *)sceneIdentifier {
    BOOL filtered = NO;
    BOOL handled = [self processDeepLinkURL:url sceneIdentifier:sceneIdentifier filtered:&filtered];

    // processDeepLinkURL: only populates the preferenceHelper; the entry point owns the enqueue so
    // that the legacy handlers and the requestDeepLinkData* convenience methods each enqueue exactly
    // one request. A skiplisted URL is never sent to Branch.
    if (!filtered) {
        [self requestDeepLinkDataForDeliveredLink:url.absoluteString sceneIdentifier:sceneIdentifier];
    }

    return handled;
}

- (BOOL)processDeepLinkURL:(NSURL *)url sceneIdentifier:(NSString *)sceneIdentifier {
    return [self processDeepLinkURL:url sceneIdentifier:sceneIdentifier filtered:NULL];
}

// Populates the preferenceHelper with everything a deep link request needs from an incoming URL:
// referring-URL query parameters, URL skiplist / dropURLOpen handling, custom-scheme intent URIs and
// link_click_id extraction, and universal link URLs. This is the single source of truth shared by the
// legacy handleDeepLink: entry points and the requestDeepLinkData* convenience methods so that none of
// these checks are skipped regardless of which API the integrator adopts. It never enqueues a request
// itself — that is the caller's job.
// Returns YES if the URL was recognized as a Branch link. On return `filtered` is YES only when the
// URL matched the skiplist, which is the one case where the caller must not send the URL to Branch. A
// NO return on its own just means "not a Branch link", which still warrants a deferred data lookup.
- (BOOL)processDeepLinkURL:(NSURL *)url sceneIdentifier:(NSString *)sceneIdentifier filtered:(BOOL *)filtered {
    if (filtered) {
        *filtered = NO;
    }

    [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Handle deep link %@", url] error:nil];

    //Check the referring url/uri for query parameters and save them
    BNCReferringURLUtility *utility = [BNCReferringURLUtility new];
    [utility parseReferringURL:url];

    NSString *pattern = nil;
    pattern = [self.urlFilter patternMatchingURL:url];
    if (!pattern) {
        pattern = [self.userURLFilter patternMatchingURL:url];
    }
    if (pattern) {
        if (filtered) {
            *filtered = YES;
        }

        self.preferenceHelper.dropURLOpen = YES;

        NSString *urlString = [url absoluteString];
        self.preferenceHelper.externalIntentURI = urlString;
        self.preferenceHelper.referringURL = urlString;

        return NO;
    }

    NSString *scheme = [url scheme];
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
        return [self handleUniversalDeepLink_private:url.absoluteString sceneIdentifier:sceneIdentifier];
    } else {
        return [self handleSchemeDeepLink_private:url sceneIdentifier:sceneIdentifier];
    }
}

- (BOOL)handleSchemeDeepLink_private:(NSURL*)url sceneIdentifier:(NSString *)sceneIdentifier {
    BOOL handled = NO;
    self.preferenceHelper.referringURL = nil;
    [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Set referringURL to %@", self.preferenceHelper.referringURL] error:nil];

    if (url && ![url isEqual:[NSNull null]]) {

        NSString *urlScheme = [url scheme];

        // save the incoming url in the preferenceHelper in the externalIntentURI field
        if ([self.allowedSchemeList count]) {
            for (NSString *scheme in self.allowedSchemeList) {
                if (urlScheme && [scheme isEqualToString:urlScheme]) {
                    self.preferenceHelper.externalIntentURI = [url absoluteString];
                    self.preferenceHelper.referringURL = [url absoluteString];
                    [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Allowed scheme list, set externalIntentURI and referringURL to %@", [url absoluteString]] error:nil];
                    break;
                }
            }
        } else {
            self.preferenceHelper.externalIntentURI = [url absoluteString];
            self.preferenceHelper.referringURL = [url absoluteString];
            [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Set externalIntentURI and referringURL to %@", [url absoluteString]] error:nil];
        }

        NSString *query = [url fragment];
        if (!query) {
            query = [url query];
        }

        NSDictionary *params = [BNCEncodingUtils decodeQueryStringToDictionary:query];
        if (params[@"link_click_id"]) {
            handled = YES;
            self.preferenceHelper.linkClickIdentifier = params[@"link_click_id"];
        }

        // Check for _branch_referrer added to third-party/redirected links
        if (params[@"_branch_referrer"]) {
            handled = YES;
        }
    }

    return handled;
}


- (BOOL)application:(UIApplication *)application
            openURL:(NSURL *)url
  sourceApplication:(NSString *)sourceApplication
         annotation:(id)annotation {
    return [self handleDeepLink:url sceneIdentifier:nil];
}

- (BOOL)sceneIdentifier:(NSString *)sceneIdentifier
                openURL:(NSURL *)url
      sourceApplication:(NSString *)sourceApplication
             annotation:(id)annotation {
    return [self  handleDeepLink:url sceneIdentifier:sceneIdentifier];
}

- (BOOL)application:(UIApplication *)application
            openURL:(NSURL *)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    NSString *source = options[UIApplicationOpenURLOptionsSourceApplicationKey];
    NSString *annotation = options[UIApplicationOpenURLOptionsAnnotationKey];
    return [self application:application openURL:url sourceApplication:source annotation:annotation];
}

- (BOOL)handleUniversalDeepLink_private:(NSString*)urlString sceneIdentifier:(NSString *)sceneIdentifier {
    if (urlString.length) {
        self.preferenceHelper.universalLinkUrl = urlString;
        self.preferenceHelper.referringURL = urlString;
        [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"Set universalLinkUrl and referringURL to %@", urlString] error:nil];
    }

    return [Branch isBranchLink:urlString];
}

- (BOOL)continueUserActivity:(NSUserActivity *)userActivity {
    return [self continueUserActivity:userActivity sceneIdentifier:nil];
}

- (BOOL)continueUserActivity:(NSUserActivity *)userActivity sceneIdentifier:(NSString *)sceneIdentifier {
    BOOL filtered = NO;
    BOOL handled = [self processUserActivity:userActivity sceneIdentifier:sceneIdentifier filtered:&filtered];

    // As in handleDeepLink:sceneIdentifier:, the entry point owns the enqueue. nil only for a
    // non-Branch Spotlight identifier, which enqueues a deferred data lookup rather than resolving
    // a link.
    if (!filtered) {
        [self requestDeepLinkDataForDeliveredLink:[self deepLinkURLStringForUserActivity:userActivity] sceneIdentifier:sceneIdentifier];
    }

    return handled;
}

- (BOOL)processUserActivity:(NSUserActivity *)userActivity sceneIdentifier:(NSString *)sceneIdentifier {
    return [self processUserActivity:userActivity sceneIdentifier:sceneIdentifier filtered:NULL];
}

// Populates the preferenceHelper from an incoming NSUserActivity: the initial referrer, browsing-web
// universal links, and Spotlight identifiers (both Branch and non-Branch). URL-bearing activities are
// funneled through processDeepLinkURL: so the referring-URL, skiplist and link_click_id checks run
// on every path. This is the single source of truth shared by the legacy continueUserActivity: entry
// points and the requestDeepLinkData* convenience methods. It never enqueues a request itself — that
// is the caller's job.
// Returns YES if a Branch link or Spotlight identifier was recognized. `filtered` follows the same
// contract as processDeepLinkURL:sceneIdentifier:filtered:.
- (BOOL)processUserActivity:(NSUserActivity *)userActivity sceneIdentifier:(NSString *)sceneIdentifier filtered:(BOOL *)filtered {
    if (filtered) {
        *filtered = NO;
    }

    if (userActivity.referrerURL) {
        self.preferenceHelper.initialReferrer = userActivity.referrerURL.absoluteString;
    }

    [[BranchLogger shared] logVerbose:userActivity.debugDescription error:nil];
    // Check to see if a browser activity needs to be handled
    if ([userActivity.activityType isEqualToString:NSUserActivityTypeBrowsingWeb]) {
        return [self processDeepLinkURL:userActivity.webpageURL sceneIdentifier:sceneIdentifier filtered:filtered];
    }

    NSString *spotlightIdentifier = nil;

    #if !TARGET_OS_TV
    // Check to see if a spotlight activity needs to be handled
    spotlightIdentifier = [self.contentDiscoveryManager spotlightIdentifierFromActivity:userActivity];
    NSURL *webURL = userActivity.webpageURL;

    if ([Branch isBranchLink:userActivity.userInfo[CSSearchableItemActivityIdentifier]]) {
        return [self processDeepLinkURL:[NSURL URLWithString:userActivity.userInfo[CSSearchableItemActivityIdentifier]] sceneIdentifier:sceneIdentifier filtered:filtered];
    } else if (webURL != nil && [Branch isBranchLink:[webURL absoluteString]]) {
        return [self processDeepLinkURL:webURL sceneIdentifier:sceneIdentifier filtered:filtered];
    } else if (spotlightIdentifier) {
        self.preferenceHelper.spotlightIdentifier = spotlightIdentifier;
    } else {
        NSString *nonBranchSpotlightIdentifier = [self.contentDiscoveryManager standardSpotlightIdentifierFromActivity:userActivity];
        if (nonBranchSpotlightIdentifier) {
            self.preferenceHelper.spotlightIdentifier = nonBranchSpotlightIdentifier;
        }
    }
    #endif

    return spotlightIdentifier != nil;
}

// The URL string processUserActivity:sceneIdentifier:filtered: preprocessed for userActivity: the
// Spotlight identifier when it is itself a Branch link, otherwise the activity's webpageURL. A
// Spotlight activity never has webpageURL set, so a non-Branch Spotlight identifier still yields
// nil here, which enqueues a deferred data lookup rather than resolving a link.
- (nullable NSString *)deepLinkURLStringForUserActivity:(NSUserActivity *)userActivity {
    #if !TARGET_OS_TV
    NSString *spotlightIdentifier = userActivity.userInfo[CSSearchableItemActivityIdentifier];
    if ([Branch isBranchLink:spotlightIdentifier]) {
        return spotlightIdentifier;
    }
    #endif
    return userActivity.webpageURL.absoluteString;
}

// checks if URL string looks like a branch link
+ (BOOL)isBranchLink:(NSString *)urlString {
    // Callers pass values that are not guaranteed to be strings, e.g. an empty pasteboard yields
    // nil and userActivity.userInfo is untyped. containsString: raises on a non-string receiver
    // and NSURLComponents raises on a nil string.
    if ((urlString == nil) || ![urlString isKindOfClass:[NSString class]] || urlString.length == 0) {
        return NO;
    }

    id branchUniversalLinkDomains = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"branch_universal_link_domains"];

    // check url list in bundle
    if ([branchUniversalLinkDomains isKindOfClass:[NSString class]] && [urlString containsString:branchUniversalLinkDomains]) {
        return YES;
    } else if ([branchUniversalLinkDomains isKindOfClass:[NSArray class]]) {
        for (id oneDomain in branchUniversalLinkDomains) {
            if ([oneDomain isKindOfClass:[NSString class]] && [urlString containsString:oneDomain]) {
                return YES;
            }
        }
    }

    // check default urls
    NSString *userActivityURL = urlString;
    NSArray *branchDomains = [NSArray arrayWithObjects:@"bnc.lt", @"app.link", @"test-app.link", nil];
    for (NSString* domain in branchDomains) {
        if ([userActivityURL containsString:domain]) {
            return YES;
        }
    }

    // check for the Branch referrer param appended to third-party/redirected links
    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"_branch_referrer"]) {
            return YES;
        }
    }

    return NO;
}

#pragma mark - async data collection

- (void)loadUserAgent {
    #if !TARGET_OS_TV
    dispatch_async(self.isolationQueue, ^(){
        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
        [[BNCUserAgentCollector instance] loadUserAgentWithCompletion:^(NSString * _Nullable userAgent) {
            dispatch_semaphore_signal(semaphore);
        }];
        dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    });
    #endif
}

- (void)loadApplicationData {
    dispatch_async(self.isolationQueue, ^(){
        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
        [BNCApplication loadCurrentApplicationWithCompletion:^(BNCApplication *application) {
            dispatch_semaphore_signal(semaphore);
        }];
        dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    });
}


#pragma mark - Apple Search Ad Check

- (void)checkPasteboardOnInstall {
    [BNCPasteboard sharedInstance].checkOnInstall = YES;
    [BranchConfigurationController sharedInstance].checkPasteboardOnInstall = YES;
}

- (BOOL)willShowPasteboardToast {
    if (!self.preferenceHelper.randomizedBundleToken &&
        [BNCPasteboard sharedInstance].checkOnInstall &&
        [BNCPasteboard sharedInstance].isUrlOnPasteboard) {
        return YES;
    }
    return NO;
}

- (void)setAppClipAppGroup:(NSString *)appGroup {
    [BNCAppGroupsData shared].appGroup = appGroup;
}

- (void)handleATTAuthorizationStatus:(NSUInteger)status {
    // limits impact if the client fails to check that status = notDetermined before calling
    if ([BNCPreferenceHelper sharedInstance].hasCalledHandleATTAuthorizationStatus) {
        return;
    } else {
        [BNCPreferenceHelper sharedInstance].hasCalledHandleATTAuthorizationStatus = YES;
    }

    BranchEvent *event;
    switch (status) {
        case 2:
            // denied
            event = [BranchEvent standardEvent:BranchStandardEventOptOut];
            break;
        case 3:
            // authorized
            event = [BranchEvent standardEvent:BranchStandardEventOptIn];
            break;
        default:
            break;
    }
    if (event) {
        [event logEvent];
    }
}

- (void)setSKAdNetworkCalloutMaxTimeSinceInstall:(NSTimeInterval)maxTimeInterval {
    if (@available(iOS 16.1, macCatalyst 16.1, *)) {
        [[BranchLogger shared] logDebug:@"Not supported SKAN 4.0+, iOS 16.1+" error:nil];
    } else {
        [BNCSKAdNetwork sharedInstance].maxTimeSinceInstall = maxTimeInterval;
    }
}

#pragma mark - Partner Parameters

- (void)clearPartnerParameters {
    [[BNCPartnerParameters shared] clearAllParameters];
}

- (void)addFacebookPartnerParameterWithName:(NSString *)name value:(NSString *)value {
    if (![Branch attributionLevelNone]) {
        [[BNCPartnerParameters shared] addFacebookParameterWithName:name value:value];
    }
}

- (void)addSnapPartnerParameterWithName:(NSString *)name value:(NSString *)value {
    if (![Branch attributionLevelNone]) {
        [[BNCPartnerParameters shared] addSnapParameterWithName:name value:value];
    }
}

#pragma mark - Pre-initialization support

- (void) dispatchToIsolationQueue:(dispatch_block_t) initBlock {
    dispatch_async(self.isolationQueue, initBlock);
}

#pragma mark - Deep Link Controller methods

- (void)registerDeepLinkController:(UIViewController <BranchDeepLinkingController> *)controller forKey:(NSString *)key {
    self.deepLinkControllers[key] = controller;
}

- (void)registerDeepLinkController:(UIViewController <BranchDeepLinkingController> *)controller forKey:(NSString *)key withPresentation:(BNCViewControllerPresentationOption)option{

    BNCDeepLinkViewControllerInstance* deepLinkModal = [[BNCDeepLinkViewControllerInstance alloc] init];

    deepLinkModal.viewController = controller;
    deepLinkModal.option         = option;

    self.deepLinkControllers[key] = deepLinkModal;
}


#pragma mark - Identity methods

- (void)setUserAlias:(NSString *)userAlias completion:(callbackWithParams)completion {
    if (userAlias) {
        self.preferenceHelper.userAlias = userAlias;
    }
    if (completion) {
        completion([self getFirstReferringParams], nil);
    }
}

- (void)logout {
    [self logoutWithCallback:nil];
}

- (void)logoutWithCallback:(callbackWithStatus)callback {
    if ([Branch attributionLevelNone]) {
        NSError *error = [NSError branchErrorWithCode:BNCAttributionLevelNoneError];
        [[BranchLogger shared] logWarning:@"Branch attribution level is set to NONE, cannot logout." error:error];
        if (callback) {callback(NO, error);}
        return;
    }

    // Clear cached links in place. Replacing the cache would orphan any in-flight short-URL
    // request, which holds the instance it was constructed with and writes its result there.
    [self.linkCache clear];

    // Removed stored values
    self.preferenceHelper.userAlias = nil;

    if (callback) {
        callback(YES, nil);
    }
}

- (void)sendServerRequest:(BNCServerRequest*)request {
    [self warnIfOpenWaitsForSendOpen];
    dispatch_async(self.isolationQueue, ^(){
        [self.requestQueue enqueue:request];
    });
}

// deprecated, use sendServerRequest
- (void)sendServerRequestWithoutSession:(BNCServerRequest*)request {
    [self sendServerRequest:request];
}

- (BranchUniversalObject *)getFirstReferringBranchUniversalObject {
    NSDictionary *params = [self getFirstReferringParams];
    if ([[params objectForKey:BRANCH_INIT_KEY_CLICKED_BRANCH_LINK] isEqual:@1]) {
        return [BranchUniversalObject objectWithDictionary:params];
    }
    return nil;
}

- (BranchLinkProperties *)getFirstReferringBranchLinkProperties {
    NSDictionary *params = [self getFirstReferringParams];
    if ([[params objectForKey:BRANCH_INIT_KEY_CLICKED_BRANCH_LINK] isEqual:@1]) {
        return [BranchLinkProperties getBranchLinkPropertiesFromDictionary:params];
    }
    return nil;
}

- (NSDictionary *)getFirstReferringParams {
    NSDictionary *origInstallParams = [BNCEncodingUtils decodeJsonStringToDictionary:self.preferenceHelper.installParams];

    if (self.deepLinkDebugParams) {
        NSMutableDictionary* debugInstallParams =
            [[BNCEncodingUtils decodeJsonStringToDictionary:self.preferenceHelper.sessionParams]
                mutableCopy];
        [debugInstallParams addEntriesFromDictionary:self.deepLinkDebugParams];
        return debugInstallParams;
    }
    return origInstallParams;
}

- (NSDictionary *)getLatestReferringParams {
    NSDictionary *origSessionParams = [BNCEncodingUtils decodeJsonStringToDictionary:self.preferenceHelper.sessionParams];

    if (self.deepLinkDebugParams) {
        NSMutableDictionary* debugSessionParams = [origSessionParams mutableCopy];
        [debugSessionParams addEntriesFromDictionary:self.deepLinkDebugParams];
        return debugSessionParams;
    }
    return origSessionParams;
}

- (NSDictionary *)getLatestReferringParamsSynchronous {
    [BranchRequestDeepLink waitForDeepLinkResponseLock];
    [BranchRequestOpen waitForOpenResponseLock];
    NSDictionary *result = [self getLatestReferringParams];
    [BranchRequestDeepLink releaseDeepLinkResponseLock];
    [BranchRequestOpen releaseOpenResponseLock];
    return result;
}

- (BranchUniversalObject *)getLatestReferringBranchUniversalObject {
    NSDictionary *params = [self getLatestReferringParams];
    if ([[params objectForKey:BRANCH_INIT_KEY_CLICKED_BRANCH_LINK] isEqual:@1]) {
        return [BranchUniversalObject objectWithDictionary:params];
    }
    return nil;
}

- (BranchLinkProperties *)getLatestReferringBranchLinkProperties {
    NSDictionary *params = [self getLatestReferringParams];
    if ([[params objectForKey:BRANCH_INIT_KEY_CLICKED_BRANCH_LINK] boolValue]) {
        return [BranchLinkProperties getBranchLinkPropertiesFromDictionary:params];
    }
    return nil;
}

#pragma mark - Query methods

- (void)lastAttributedTouchDataWithAttributionWindow:(NSInteger)window completion:(void(^) (BranchLastAttributedTouchData * _Nullable latd, NSError * _Nullable error))completion {
    [self warnIfOpenWaitsForSendOpen];
    dispatch_async(self.isolationQueue, ^(){
        [BranchLastAttributedTouchData requestLastTouchAttributedData:self.serverInterface key:self.class.branchKey attributionWindow:window completion:completion];
    });
}

#pragma mark - Discoverable content methods
#if !TARGET_OS_TV

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description callback:callback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description publiclyIndexable:(BOOL)publiclyIndexable callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable callback:callback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type callback:callback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl callback:callback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords callback:callback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl linkParams:(NSDictionary *)linkParams publiclyIndexable:(BOOL)publiclyIndexable {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable thumbnailUrl:thumbnailUrl userInfo:linkParams];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl linkParams:(NSDictionary *)linkParams publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl linkParams:(NSDictionary *)linkParams type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl linkParams:(NSDictionary *)linkParams type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams callback:callback];
}
- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl linkParams:(NSDictionary *)linkParams type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords expirationDate:(NSDate *)expirationDate callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams expirationDate:expirationDate callback:callback];
}
- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl canonicalId:canonicalId linkParams:(NSDictionary *)linkParams type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords expirationDate:(NSDate *)expirationDate callback:(callbackWithUrl)callback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description canonicalId:canonicalId publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams expirationDate:expirationDate callback:callback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl linkParams:(NSDictionary *)linkParams type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords expirationDate:(NSDate *)expirationDate spotlightCallback:(callbackWithUrlAndSpotlightIdentifier)spotlightCallback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description canonicalId:nil publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams expirationDate:expirationDate callback:nil spotlightCallback:spotlightCallback];
}

- (void)createDiscoverableContentWithTitle:(NSString *)title description:(NSString *)description thumbnailUrl:(NSURL *)thumbnailUrl canonicalId:(NSString *)canonicalId linkParams:(NSDictionary *)linkParams type:(NSString *)type publiclyIndexable:(BOOL)publiclyIndexable keywords:(NSSet *)keywords expirationDate:(NSDate *)expirationDate spotlightCallback:(callbackWithUrlAndSpotlightIdentifier)spotlightCallback {
    [self.contentDiscoveryManager indexContentWithTitle:title description:description canonicalId:canonicalId publiclyIndexable:publiclyIndexable type:type thumbnailUrl:thumbnailUrl keywords:keywords userInfo:linkParams expirationDate:expirationDate callback:nil spotlightCallback:spotlightCallback];
}

- (void)indexOnSpotlightWithBranchUniversalObject:(BranchUniversalObject*)universalObject
                                   linkProperties:(BranchLinkProperties*)linkProperties
                                       completion:(void (^) (BranchUniversalObject *universalObject, NSString * url,NSError *error))completion {
    BNCSpotlightService *spotlightService = [[BNCSpotlightService alloc] init];

    if (!universalObject) {
        NSError* error = [NSError branchErrorWithCode:BNCInitError localizedMessage:@"Branch Universal Object is nil"];
        if (completion) completion(universalObject,nil,error);
        return;
    } else {
        [spotlightService indexWithBranchUniversalObject:universalObject
                                          linkProperties:linkProperties
                                                callback:^(BranchUniversalObject * _Nullable universalObject,
                                                           NSString * _Nullable url,
                                                           NSError * _Nullable error) {
                                              if (completion) completion(universalObject,url,error);
                                          }];
    }
}

/* Indexing of multiple BUOs
 * Content privately indexed irrestive of the value of contentIndexMode
 */


- (void)indexOnSpotlightUsingSearchableItems:(NSArray<BranchUniversalObject*>* )universalObjects
                                  completion:(void (^) (NSArray<BranchUniversalObject *>* universalObjects,
                                                        NSError* error))completion {

    BNCSpotlightService *spotlight = [[BNCSpotlightService alloc] init];
    [spotlight indexPrivatelyWithBranchUniversalObjects:universalObjects
                                             completion:^(NSArray<BranchUniversalObject *> * _Nullable universalObjects,
                                                          NSError * _Nullable error) {
                                                 if (completion) completion(universalObjects,error);
                                             }];
}

- (void)removeSearchableItemWithBranchUniversalObject:(BranchUniversalObject *)universalObject
                                             callback:(void (^_Nullable)(NSError * _Nullable error))completion {
    BNCSpotlightService *spotlight = [[BNCSpotlightService alloc] init];

    NSString *dynamicUrl = [universalObject getLongUrlWithChannel:nil
                                                          andTags:nil
                                                       andFeature:BNCSpotlightFeature
                                                         andStage:nil
                                                         andAlias:nil];
    [spotlight removeSearchableItemsWithIdentifier:dynamicUrl
                                          callback:^(NSError * _Nullable error) {
                                              if (completion) completion(error);
                                          }];
}


/* Only removes the indexing of BUOs indexed through CSSearchable item
 */
- (void)removeSearchableItemsWithBranchUniversalObjects:(NSArray<BranchUniversalObject*> *)universalObjects
                                               callback:(void (^)(NSError * error))completion {
    BNCSpotlightService *spotlight = [[BNCSpotlightService alloc] init];
    NSMutableArray<NSString *> *identifiers = [[NSMutableArray alloc] init];
    for (BranchUniversalObject* universalObject in universalObjects) {
        NSString *dynamicUrl = [universalObject getLongUrlWithChannel:nil
                                                              andTags:nil
                                                           andFeature:BNCSpotlightFeature
                                                             andStage:nil andAlias:nil];
        if (dynamicUrl) [identifiers addObject:dynamicUrl];
    }

    [spotlight removeSearchableItemsWithIdentifiers:identifiers
                                           callback:^(NSError * error) {
                                               if (completion)
                                                   completion(error);
                                           }];
}

/* Removes all content from spotlight indexed through CSSearchable item and has set the Domain identifier = "com.branch.io"
 */

- (void)removeAllPrivateContentFromSpotLightWithCallback:(void (^)(NSError * error))completion {
    BNCSpotlightService *spotlight = [[BNCSpotlightService alloc] init];
    [spotlight removeAllBranchSearchableItemsWithCallback:^(NSError * _Nullable error) {
        completion(error);
    }];
}
#endif

#if !TARGET_OS_TV
#pragma mark - UIPasteControl Support methods

- (void)passPasteItemProviders:(NSArray<NSItemProvider *> *)itemProviders {

   // 1. Extract URL from NSItemProvider arrary
    for (NSItemProvider* item in itemProviders){
        if ( [item hasItemConformingToTypeIdentifier: UTTypeURL.identifier] ) {
            // 2. Check if URL is branch URL and if yes -> store it.
            [item loadItemForTypeIdentifier:UTTypeURL.identifier options:NULL completionHandler:^(NSURL *url, NSError * _Null_unspecified error) {
                if (error) {
                    [[BranchLogger shared] logWarning:@"Failed to load URL from Pasteboard" error:error];
                }
                else if ([Branch isBranchLink:url.absoluteString]) {
                    [self.preferenceHelper setLocalUrl:[url absoluteString]];
                    // 3. Send Open Event
                    [[Branch sharedInstance] requestDeepLinkDataWithURL:url];
                }
            }];
        }
    }
}
#endif

#pragma mark - Private methods

+ (Branch *)getInstanceInternal:(NSString *)key {

    static Branch *branch = nil;
    @synchronized (self) {
        static dispatch_once_t onceToken = 0;
        dispatch_once(&onceToken, ^{
            BNCPreferenceHelper *preferenceHelper = [BNCPreferenceHelper sharedInstance];

            // If there was stored key and it isn't the same as the currently used (or doesn't exist), we need to clean up
            // Note: Link Click Identifier is not cleared because of the potential for that to mess up a deep link
            if (preferenceHelper.lastRunBranchKey && ![key isEqualToString:preferenceHelper.lastRunBranchKey]) {
                [[BranchLogger shared] logWarning:@"The Branch Key has changed, clearing relevant items." error:nil];
                preferenceHelper.appVersion = nil;
                preferenceHelper.randomizedDeviceToken = nil;
                preferenceHelper.randomizedBundleToken = nil;
                preferenceHelper.userUrl = nil;
                preferenceHelper.installParams = nil;

                [[BNCServerRequestQueue getInstance] clearQueue];
            }

            // Clears sessionParams once per process, before the first open, regardless of a key change.
            preferenceHelper.sessionParams = nil;

            if(!preferenceHelper.firstAppLaunchTime){
                preferenceHelper.firstAppLaunchTime = [NSDate date];
            }

            preferenceHelper.lastRunBranchKey = key;
            branch =
                [[Branch alloc] initWithInterface:[[BNCServerInterface alloc] init]
                    queue:[BNCServerRequestQueue getInstance]
                    cache:[[BNCLinkCache alloc] init]
                    preferenceHelper:preferenceHelper
                    key:key];

            // Workaround for testbed not linking BranchPluginSupport, which prevents unit tests from finding it
            [BranchPluginSupport instance];
        });
        return branch;
    }
}

- (void)clearLinkIdentifiers {
    // Clear link identifiers so they don't get reused on the next open
    // This matches the cleanup done in BranchRequestOpen.processResponse (lines 181-184)
    self.preferenceHelper.linkClickIdentifier = nil;
    self.preferenceHelper.spotlightIdentifier = nil;
    self.preferenceHelper.universalLinkUrl = nil;
    self.preferenceHelper.externalIntentURI = nil;
    self.preferenceHelper.referringURL = nil;
    self.preferenceHelper.initialReferrer = nil;
    self.preferenceHelper.dropURLOpen = NO;
    self.preferenceHelper.uxType = nil;
    self.preferenceHelper.urlLoadMs = nil;
}

#pragma mark - BranchUniversalObject methods

- (void)registerViewWithParams:(NSDictionary *)params andCallback:(callbackWithParams)callback {
    dispatch_async(self.isolationQueue, ^(){
        BranchUniversalObject *buo = [[BranchUniversalObject alloc] init];
        buo.contentMetadata.customMetadata = (id) params;
        [[BranchEvent standardEvent:BranchStandardEventViewItem withContentItem:buo] logEvent];
        if (callback) {
            // callback on main, this is generally what the client expects and maintains our previous behavior
            dispatch_async(dispatch_get_main_queue(), ^ {
                callback(@{}, nil);
            });
        }
    });
}

#pragma mark - Application State Change methods

- (void)applicationDidBecomeActive {
    [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"applicationDidBecomeActive"] error:nil];

    // An activation after a resign re-arms the open for this foreground period.
    // This covers dismissing the App Tracking Transparency prompt, whose second open carries the new opted_in_status.
    [self rearmForegroundPeriodIfResigned];

    if (!self.automaticOpenEvents) {
        [[BranchLogger shared] logVerbose:@"applicationDidBecomeActive: automatic open tracking is disabled, skipping" error:nil];
        return;
    }

    // A live nil-URL resolve may not chain an open; decide once it finishes.
    if ([self.requestQueue addDeferredForegroundOpenCheck:^{
        [self sendDeferredForegroundOpen];
    }]) {
        return;
    }

    dispatch_async(self.isolationQueue, ^(){
        //  if necessary, creates a new organic open
        BOOL installOrOpenInQueue = [self.requestQueue containsInstallOrOpen];
        BOOL shouldSend = [self shouldSendAutomaticUnattributedOpen] && !installOrOpenInQueue;

        [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"applicationDidBecomeActive installOrOpenInQueue %d shouldSend %d", installOrOpenInQueue, shouldSend] error:nil];

        if (shouldSend) {
            [self enqueueUnattributedOpen];
        }
    });
}

// Whether the automatic unattributed open is still due. Returns NO when automatic opens are off,
// attribution is NONE, an open already went out this activation, or an attributed open response is held.
- (BOOL)shouldSendAutomaticUnattributedOpen {
    if (!self.automaticOpenEvents) {
        return NO;
    }

    if ([Branch attributionLevelNone]) {
        return NO;
    }

    if (self.openSentThisForegroundPeriod) {
        return NO;
    }

    if ([self hasHeldAttributedOpenResponse]) {
        return NO;
    }

    return YES;
}

// Sends the organic open for a resolve that found no link. Re-reads on the isolation queue and
// backs off if an install or open is already queued, so a resolve racing a foreground activation
// cannot add a second open.
- (void)sendAutomaticUnattributedOpen {
    if (![self shouldSendAutomaticUnattributedOpen] || [self.requestQueue hasUnfinishedInstallOrOpen]) return;

    dispatch_async(self.isolationQueue, ^(){
        if (![self shouldSendAutomaticUnattributedOpen] || [self.requestQueue hasUnfinishedInstallOrOpen]) return;
        [self enqueueUnattributedOpen];
    });
}

// Sends the attributed open for a resolve that found a link, or holds it in memory for a later
// send. Holds while attribution is NONE, and in manual mode while the app is foregrounded or a
// manual open is waiting to take it; otherwise sends immediately.
- (void)handleResolvedLinkResponse:(NSDictionary *)responseData {
    if ([Branch attributionLevelNone]) {
        [self holdAttributedOpenResponse:responseData];
        return;
    }

    if (self.automaticOpenEvents) {
        [self enqueueAttributedOpenWithResponseData:responseData];
        return;
    }

    Class UIApplicationClass = NSClassFromString(@"UIApplication");
    UIApplication *application = self.application ?: [UIApplicationClass sharedApplication];
    if (application.applicationState == UIApplicationStateBackground &&
        ![self.requestQueue hasPendingManualOpen]) {
        [self enqueueAttributedOpenWithResponseData:responseData];
        return;
    }

    [self holdAttributedOpenResponse:responseData];
}

// Stores the response for the next open, replacing anything already held.
- (void)holdAttributedOpenResponse:(NSDictionary *)responseData {
    @synchronized (self) {
        if (_heldAttributedOpenResponse) {
            [[BranchLogger shared] logDebug:@"A newly resolved link replaced the attributed open already held." error:nil];
        }
        _heldAttributedOpenResponse = [responseData copy];
    }
}

- (BOOL)hasHeldAttributedOpenResponse {
    @synchronized (self) {
        return _heldAttributedOpenResponse != nil;
    }
}

// Sent from the isolation queue like the base open; both sides re-read.
- (void)sendDeferredForegroundOpen {
    if (![self shouldSendDeferredForegroundOpen]) return;

    dispatch_async(self.isolationQueue, ^(){
        if (![self shouldSendDeferredForegroundOpen]) return;
        [self enqueueUnattributedOpen];
    });
}

- (BOOL)shouldSendDeferredForegroundOpen {
    if (![self shouldSendAutomaticUnattributedOpen]) {
        [[BranchLogger shared] logVerbose:@"Deferred foreground open: no automatic unattributed open is due, skipping" error:nil];
        return NO;
    }

    if ([self.requestQueue hasUnfinishedInitRequest]) {
        [[BranchLogger shared] logVerbose:@"Deferred foreground open: init traffic is still in the queue, skipping" error:nil];
        return NO;
    }

    return YES;
}

- (void)applicationWillResignActive {
    [[BranchLogger shared] logVerbose:@"applicationWillResignActive" error:nil];

    self.resignedSinceActivation = YES;

    dispatch_async(self.isolationQueue, ^(){
        if (![Branch attributionLevelNone]) {
            [[BranchLogger shared] logVerbose:[NSString stringWithFormat:@"applicationWillResignActive"] error:nil];
            [BranchOpenRequest setWaitNeededForOpenResponseLock];
        }
    });
}

- (void)applicationDidEnterBackground {
    [[BranchLogger shared] logVerbose:@"applicationDidEnterBackground" error:nil];

    [self sendOpenAtBackground];

    // Each foreground period gets at most one automatic unattributed open; reset synchronously so
    // the next activation is armed again.
    self.openSentThisForegroundPeriod = NO;

    dispatch_async(dispatch_get_main_queue(), ^{
        Class UIApplicationClass = NSClassFromString(@"UIApplication");
        UIApplication *application = self.application ?: [UIApplicationClass sharedApplication];
        if (!self.automaticOpenEvents ||
            application.applicationState != UIApplicationStateBackground ||
            [self.requestQueue containsInstallOrOpen]) {
            return;
        }
        // Not mid-write: an operation stays in the queue until finishOperation, after its main-thread write.
        // Not before a callback: main-queue FIFO keeps this behind any callback a finished resolution queued.
        self.preferenceHelper.sessionParams = nil;
    });
}

#pragma mark - Queue management

- (NSInteger) networkCount {
    @synchronized (self) {
        return _networkCount;
    }
}

- (void)setNetworkCount:(NSInteger)networkCount {
    @synchronized (self) {
        _networkCount = networkCount;
    }
}

- (BOOL)openSentThisForegroundPeriod {
    @synchronized (self) {
        return _openSentThisForegroundPeriod;
    }
}

- (void)setOpenSentThisForegroundPeriod:(BOOL)openSentThisForegroundPeriod {
    @synchronized (self) {
        _openSentThisForegroundPeriod = openSentThisForegroundPeriod;
    }
}

// Starts a new foreground period when the app has resigned since its last activation: clears
// resignedSinceActivation and re-arms the automatic open.
- (void)rearmForegroundPeriodIfResigned {
    @synchronized (self) {
        if (_resignedSinceActivation) {
            _resignedSinceActivation = NO;
            _openSentThisForegroundPeriod = NO;
        }
    }
}

- (BOOL)resignedSinceActivation {
    @synchronized (self) {
        return _resignedSinceActivation;
    }
}

- (void)setResignedSinceActivation:(BOOL)resignedSinceActivation {
    @synchronized (self) {
        _resignedSinceActivation = resignedSinceActivation;
    }
}

- (BOOL)openOwedAtOptIn {
    @synchronized (self) {
        return _openOwedAtOptIn;
    }
}

- (void)setOpenOwedAtOptIn:(BOOL)openOwedAtOptIn {
    @synchronized (self) {
        _openOwedAtOptIn = openOwedAtOptIn;
    }
}

- (BOOL)automaticOpenEvents {
    @synchronized (self) {
        return _automaticOpenEvents;
    }
}

- (void)setAutomaticOpenEvents:(BOOL)automaticOpenEvents {
    @synchronized (self) {
        _automaticOpenEvents = automaticOpenEvents;
    }
}

static inline void BNCPerformBlockOnMainThreadSync(dispatch_block_t block) {
    if (block) {
        if ([NSThread isMainThread]) {
            block();
        } else {
            dispatch_sync(dispatch_get_main_queue(), block);
        }
    }
}

- (void)clearNetworkQueue {
    dispatch_semaphore_wait(self.processing_sema, DISPATCH_TIME_FOREVER);
    self.networkCount = 0;
    [[BNCServerRequestQueue getInstance] clearQueue];
    dispatch_semaphore_signal(self.processing_sema);
}

#pragma mark - Session Initialization

// Defers block until notifyNativeToInit is called.
- (BOOL)deferInitBlock:(void (^)(void))block {
    BOOL deferred = NO;
    @synchronized (self) {
        if (self.deferInitForPluginRuntime) {
            [[BranchLogger shared] logDebug:@"Deferring SDK init until notifyNativeToInit is called" error:nil];
            self.cachedInitBlock = block;
            deferred = YES;
        }
    }

    // handle default non-deferred state
    if (!deferred && block) {
        block();
    }
    return deferred;
}

// Releases deferred init block
- (void)notifyNativeToInit {
    @synchronized (self) {
        [[BranchLogger shared] logDebug:@"Unlocking Deferred SDK init" error:nil];
        self.deferInitForPluginRuntime = NO;
    }

    if (self.cachedInitBlock) {
        self.cachedInitBlock();
    }
    self.cachedInitBlock = nil;
}

- (void)handleInitSuccess {
    NSDictionary *latestReferringParams = [self getLatestReferringParams];

    if ([latestReferringParams[@"_branch_validate"] isEqualToString:@"060514"]) {
        [self validateDeeplinkRouting:latestReferringParams];
    }
    else if (([latestReferringParams[@"bnc_validate"] isEqualToString:@"true"])) {
        NSString* referringLink = [self.class returnNonUniversalLink:latestReferringParams[@"~referring_link"] ];
        NSURLComponents *comp = [NSURLComponents componentsWithURL:[NSURL URLWithString:referringLink]
                                           resolvingAgainstBaseURL:NO];

        Class applicationClass = NSClassFromString(@"UIApplication");
        id<NSObject> sharedApplication = [applicationClass performSelector:@selector(sharedApplication)];
        if ([sharedApplication respondsToSelector:@selector(openURL:)])
            [sharedApplication performSelector:@selector(openURL:) withObject:comp.URL];
    } else if ([latestReferringParams[@"validate_integration"] isEqualToString:@"true"]) {
        [self validateSDKIntegration];
    }

    [self sendOpenNotificationWithLinkParameters:latestReferringParams error:nil];

    [self.urlFilter updatePatternListFromServerWithCompletion:nil];
}

- (void)sendOpenNotificationWithLinkParameters:(NSDictionary*)linkParameters
                                         error:(NSError*)error {

    NSURL *originalURL =
        (self.preferenceHelper.referringURL.length)
        ? [NSURL URLWithString:self.preferenceHelper.referringURL]
        : nil;
    BranchLinkProperties *linkProperties = nil;
    BranchUniversalObject *universalObject = nil;

    NSNumber *isBranchLink = linkParameters[BRANCH_INIT_KEY_CLICKED_BRANCH_LINK];
    if ([isBranchLink boolValue]) {
        universalObject = [BranchUniversalObject objectWithDictionary:linkParameters];
        linkProperties = [BranchLinkProperties getBranchLinkPropertiesFromDictionary:linkParameters];
    }

    if (error) {

        if ([self.delegate respondsToSelector:@selector(branch:failedToStartSessionWithURL:error:)])
            [self.delegate branch:self failedToStartSessionWithURL:originalURL error:error];

    } else {

        BranchLink *branchLink = nil;
        if (universalObject) {
            branchLink = [BranchLink linkWithUniversalObject:universalObject properties:linkProperties];
        }
        if ([self.delegate respondsToSelector:@selector(branch:didStartSessionWithURL:branchLink:)])
            [self.delegate branch:self didStartSessionWithURL:originalURL branchLink:branchLink];

    }

    NSMutableDictionary *userInfo = [NSMutableDictionary new];
    userInfo[BranchErrorKey] = error;
    userInfo[BranchURLKey] = originalURL;
    userInfo[BranchUniversalObjectKey] = universalObject;
    userInfo[BranchLinkPropertiesKey] = linkProperties;
    [[NSNotificationCenter defaultCenter]
        postNotificationName:BranchDidStartSessionNotification
        object:self
        userInfo:userInfo];

    self.preferenceHelper.referringURL = nil;
}

- (void)removeViewControllerFromRootNavigationController:(UIViewController*)branchSharingController {

    NSMutableArray* viewControllers =
        [NSMutableArray arrayWithArray: [(UINavigationController*)self.deepLinkPresentingController viewControllers]];

    if ([viewControllers lastObject] == branchSharingController) {

        [(UINavigationController*)self.deepLinkPresentingController popViewControllerAnimated:YES];
    }else {
        [viewControllers removeObject:branchSharingController];
        ((UINavigationController*)self.deepLinkPresentingController).viewControllers = viewControllers;
    }
}

- (void)presentSharingViewController:(UIViewController <BranchDeepLinkingController> *)branchSharingController {
    if ([self.deepLinkPresentingController presentedViewController]) {
        [self.deepLinkPresentingController dismissViewControllerAnimated:NO completion:^{
            [self.deepLinkPresentingController presentViewController:branchSharingController animated:YES completion:NULL];
        }];
    }
    else {
        [self.deepLinkPresentingController presentViewController:branchSharingController animated:YES completion:NULL];
    }
}

- (void)handleInitFailure:(NSError *)error {
    [self sendOpenNotificationWithLinkParameters:@{} error:error];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)registerPluginName:(NSString *)name version:(NSString *)version {
    [[BNCDeviceInfo getInstance] registerPluginName:name version:version];
}

#pragma mark - BranchDeepLinkingControllerCompletionDelegate methods

- (void)deepLinkingControllerCompletedFrom:(UIViewController *)viewController {
    [self.deepLinkControllers enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {

        if([obj isKindOfClass:[BNCDeepLinkViewControllerInstance class]]) {
            BNCDeepLinkViewControllerInstance* deepLinkInstance = (BNCDeepLinkViewControllerInstance*) obj;

            if (deepLinkInstance.viewController == viewController) {

                switch (deepLinkInstance.option) {
                    case BNCViewControllerOptionPresent:
                        [viewController dismissViewControllerAnimated:YES completion:nil];
                        break;

                    default:
                        [self removeViewControllerFromRootNavigationController:viewController];
                        break;
                }
            }

        } else {
            //Support for old API
            if ((UIViewController*)obj == viewController)
                [self.deepLinkPresentingController dismissViewControllerAnimated:YES completion:nil];
        }

    }];
}

#pragma mark - Crashlytics reporting enhancements

+ (void)logLowMemoryToCrashlytics {
    [NSNotificationCenter.defaultCenter
        addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
        object:nil
        queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *notification) {
            BNCCrashlyticsWrapper *crashlytics = [BNCCrashlyticsWrapper wrapper];
            [crashlytics setCustomValue:@YES forKey:BRANCH_CRASHLYTICS_LOW_MEMORY_KEY];
        }
    ];
}

+ (void)addBranchSDKVersionToCrashlyticsReport {
    BNCCrashlyticsWrapper *crashlytics = [BNCCrashlyticsWrapper wrapper];
    [crashlytics setCustomValue:BNC_SDK_VERSION forKey:BRANCH_CRASHLYTICS_SDK_VERSION_KEY];
}

+ (void) clearAll {
    [[BNCServerRequestQueue getInstance] clearQueue];
    [BranchOpenRequest releaseOpenResponseLock];
    [BranchRequestDeepLink releaseDeepLinkResponseLock];
    [BranchRequestOpen releaseOpenResponseLock];
    [BNCPreferenceHelper clearAll];
}

#pragma mark - Branch Core Deep Linking Method

// Registers the launch options handler, which receives deep link results that have no callback of
// their own while no scene handler is registered.
- (void)setStoredDeepLinkHandler:(callbackWithParamsAndScene)handler {
    @synchronized (self) {
        self.deepLinkHandler = handler;
    }
}

// Returns the handler for deep link results that have no scene handler: the handler of the most
// recently registered scene that is still registered, or the launch options handler when no scene
// handler is registered.
- (callbackWithParamsAndScene)fallbackDeepLinkHandler {
    @synchronized (self) {
        for (NSString *sceneIdentifier in self.sceneDeepLinkHandlerOrder.reverseObjectEnumerator) {
            callbackWithParamsAndScene handler = self.sceneDeepLinkHandlers[sceneIdentifier];
            if (handler) {
                return handler;
            }
        }
        return self.deepLinkHandler;
    }
}

// Returns the handler registered for sceneIdentifier, or nil when the scene has none.
- (callbackWithParamsAndScene)sceneDeepLinkHandlerForSceneIdentifier:(NSString *)sceneIdentifier {
    if (!sceneIdentifier.length) return nil;
    @synchronized (self) {
        return self.sceneDeepLinkHandlers[sceneIdentifier];
    }
}

// Registers handler for the scene with persistent identifier sceneIdentifier as the most recently
// registered scene handler. A nil handler removes the scene's registration. When sceneIdentifier is
// empty, handler replaces the launch options handler.
- (void)setSceneDeepLinkHandler:(callbackWithParamsAndScene)handler forSceneIdentifier:(NSString *)sceneIdentifier {
    @synchronized (self) {
        if (!sceneIdentifier.length) {
            self.deepLinkHandler = handler;
            return;
        }

        [self.sceneDeepLinkHandlerOrder removeObject:sceneIdentifier];
        if (handler) {
            self.sceneDeepLinkHandlers[sceneIdentifier] = [handler copy];
            [self.sceneDeepLinkHandlerOrder addObject:sceneIdentifier];
        } else {
            [self.sceneDeepLinkHandlers removeObjectForKey:sceneIdentifier];
        }
    }
}

#if !TARGET_OS_TV
// Removes the handler registered for the scene in notification.object.
- (void)sceneDidDisconnect:(NSNotification *)notification {
    if (![notification.object isKindOfClass:[UIScene class]]) return;
    NSString *sceneIdentifier = ((UIScene *)notification.object).session.persistentIdentifier;
    if (!sceneIdentifier.length) return;

    [self setSceneDeepLinkHandler:nil forSceneIdentifier:sceneIdentifier];
}
#endif

// Returns a handler that calls callback without the scene, or nil when callback is nil.
- (callbackWithParamsAndScene)sceneHandlerForCallback:(callbackWithParams)callback {
    if (!callback) return nil;
    return ^(NSDictionary *params, NSError *error, UIScene *scene) {
        callback(params, error);
    };
}

// Returns the connected scene whose session has the persistent identifier sceneIdentifier, or nil.
// Call on the main thread.
- (UIScene *)connectedSceneForIdentifier:(NSString *)sceneIdentifier {
    if (!sceneIdentifier.length) return nil;

    Class UIApplicationClass = NSClassFromString(@"UIApplication");
    UIApplication *application = self.application ?: [UIApplicationClass sharedApplication];
    for (UIScene *scene in application.connectedScenes) {
        if ([sceneIdentifier isEqualToString:scene.session.persistentIdentifier]) {
            return scene;
        }
    }
    return nil;
}

// Delivers a deep link result to callback. When callback is nil, delivers it to the handler registered
// for sceneIdentifier together with the connected scene identified by sceneIdentifier, or, when that
// scene has no handler, to the fallback deep link handler with a nil scene. Call on the main thread.
- (void)deliverDeepLinkParams:(NSDictionary *)params
                        error:(NSError *)error
                     callback:(callbackWithParams)callback
              sceneIdentifier:(NSString *)sceneIdentifier {
    if (callback) {
        callback(params, error);
        return;
    }

    callbackWithParamsAndScene sceneHandler = [self sceneDeepLinkHandlerForSceneIdentifier:sceneIdentifier];
    if (sceneHandler) {
        sceneHandler(params, error, [self connectedSceneForIdentifier:sceneIdentifier]);
        return;
    }

    callbackWithParamsAndScene fallbackHandler = [self fallbackDeepLinkHandler];
    if (fallbackHandler) {
        fallbackHandler(params, error, nil);
    }
}

// Calls requestDeepLinkData:callback: with no callback.
// Resolves branchLink with no callback of its own; the result goes to the fallback deep link handler.
- (void)requestDeepLinkData:(nullable NSString *)branchLink {
    [self requestDeepLinkData:branchLink callback:nil sceneIdentifier:nil];
}

- (void) requestDeepLinkData:(NSString *)branchLink callback:(nullable callbackWithParams)callback {
    [self requestDeepLinkData:branchLink callback:callback sceneIdentifier:nil];
}

// Resolves branchLink with no callback of its own. The result goes to the handler registered for
// sceneIdentifier, or to the fallback deep link handler when that scene has none.
- (void)requestDeepLinkData:(nullable NSString *)branchLink sceneIdentifier:(nullable NSString *)sceneIdentifier {
    [self requestDeepLinkData:branchLink callback:nil sceneIdentifier:sceneIdentifier];
}

// Resolves branchLink, a link the system delivered to the app, with no callback of its own. A
// non-empty branchLink delivered while the app is not in the background first starts a new
// foreground period if the app has resigned since its last activation.
- (void)requestDeepLinkDataForDeliveredLink:(nullable NSString *)branchLink sceneIdentifier:(nullable NSString *)sceneIdentifier {
    Class UIApplicationClass = NSClassFromString(@"UIApplication");
    UIApplication *application = self.application ?: [UIApplicationClass sharedApplication];
    if (branchLink.length > 0 && application.applicationState != UIApplicationStateBackground) {
        [self rearmForegroundPeriodIfResigned];
    }
    [self requestDeepLinkData:branchLink callback:nil sceneIdentifier:sceneIdentifier];
}

// Resolves branchLink. callback receives the result; when it is nil, the handler registered for
// sceneIdentifier does, or the fallback deep link handler when that scene has none.
- (void)requestDeepLinkData:(NSString *)branchLink
                   callback:(nullable callbackWithParams)callback
            sceneIdentifier:(nullable NSString *)sceneIdentifier {
    [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"requestDeepLinkData called with branchLink: %@", branchLink] error:nil];

    // Same question handleDeepLink: asks, asked before anything is cancelled or enqueued: a URL
    // the skiplist or the host app told us to ignore must not reach /v3/deeplink. It is also
    // asked before -cancelPendingDeepLinkRequests, so an ignored URL cannot discard a resolution
    // already in flight for a link we are allowed to resolve.
    NSString *ignoredPattern = nil;
    if (branchLink.length > 0) {
        NSURL *url = [NSURL URLWithString:branchLink];
        ignoredPattern = [self.urlFilter patternMatchingURL:url];
        if (!ignoredPattern) {
            ignoredPattern = [self.userURLFilter patternMatchingURL:url];
        }
    }
    if (ignoredPattern) {
        [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"requestDeepLinkData will not resolve a URL matching ignored pattern %@", ignoredPattern] error:nil];

        // handleDeepLink: records the URL and completes the session unattributed rather than
        // dropping it silently. -sendOpen is how this line completes a session, so the SDK lands
        // in the same state whichever entry point the filtered URL arrived through.
        self.preferenceHelper.dropURLOpen = YES;
        self.preferenceHelper.externalIntentURI = branchLink;
        self.preferenceHelper.referringURL = branchLink;
        if (self.automaticOpenEvents) {
            [self enqueueUnattributedOpen];
        }

        // The caller asked whether this URL carries link data and is owed an answer. It carries
        // none, and nothing failed, so the answer is the SDK's own not-a-link payload rather than
        // an error or -getLatestReferringParams, which still reports the last link that did
        // resolve.
        dispatch_async(dispatch_get_main_queue(), ^ {
            [self deliverDeepLinkParams:@{ BRANCH_RESPONSE_KEY_CLICKED_BRANCH_LINK : @0 }
                                  error:nil
                               callback:callback
                        sceneIdentifier:sceneIdentifier];
        });
        return;
    }

    if (branchLink.length > 0) {
        [self.requestQueue cancelPendingDeepLinkRequestsForSceneIdentifier:sceneIdentifier];
    }

    // Prepare callback block that will be called when the deeplink request completes
    callbackWithStatus deepLinkCallback = ^(BOOL success, NSError *error) {
        // callback on main, this is generally what the client expects and maintains our previous behavior
        dispatch_async(dispatch_get_main_queue(), ^ {
            if (error) {
                [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"requestDeepLinkData failed with error: %@", error] error:error];
                [self deliverDeepLinkParams:@{} error:error callback:callback sceneIdentifier:sceneIdentifier];
            } else {
                // Get the session params (which should have the deeplink data)
                NSDictionary *params = [self getLatestReferringParams];
                [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"requestDeepLinkData completed with params: %@", params] error:nil];
                [self deliverDeepLinkParams:params ?: @{} error:nil callback:callback sceneIdentifier:sceneIdentifier];
            }
        });
    };

    BranchRequestDeepLink *deepLinkReq = [[BranchRequestDeepLink alloc] initWithCallback:deepLinkCallback];
    deepLinkReq.callback = deepLinkCallback;
    deepLinkReq.urlString = branchLink;
    deepLinkReq.uri = branchLink;
    deepLinkReq.sceneIdentifier = sceneIdentifier;
    deepLinkReq.traceCallback = bnc_tracingCallback;

    [self.requestQueue enqueue:deepLinkReq withPriority:NSOperationQueuePriorityHigh];
}

#pragma mark - Branch AppDelegate Deep Linking Convenience Methods

// Called from application:didFinishLaunchingWithOptions:
- (void)requestDeepLinkDataWithLaunchOptions:(NSDictionary *)options
                                    callback:(nullable callbackWithParams)callback {
    [[BranchLogger shared] logDebug:@"requestDeepLinkDataWithLaunchOptions called" error:nil];

    [self setStoredDeepLinkHandler:[self sceneHandlerForCallback:callback]];
    [self requestDeepLinkDataForLaunchOptions:options];
}

// Enqueues the launch-time request for options: the push notification link when there is one, a
// nil-URL request when there is no link at all. Enqueues nothing when a URL scheme or Universal Link
// is present, since that link arrives through its own call.
- (void)requestDeepLinkDataForLaunchOptions:(NSDictionary *)options {
    NSString *pushURL = nil;
#if !TARGET_OS_TV
    id branchUrlFromPush = [options objectForKey:UIApplicationLaunchOptionsRemoteNotificationKey][BRANCH_PUSH_NOTIFICATION_PAYLOAD_KEY];
    if ([branchUrlFromPush isKindOfClass:[NSString class]]) {
        pushURL = (NSString *)branchUrlFromPush;
    }
#endif

    // When opening via URL scheme or Universal Link, the URL-bearing call arrives separately
    // via application:openURL: or continueUserActivity: — skip here to avoid double enqueue.
    BOOL hasURLScheme = [options.allKeys containsObject:UIApplicationLaunchOptionsURLKey];
    BOOL hasUniversalLink = [options.allKeys containsObject:UIApplicationLaunchOptionsUserActivityDictionaryKey];
    if (!pushURL && (hasURLScheme || hasUniversalLink)) {
        return;
    }

    [self requestDeepLinkData:pushURL];
}

// Called from application:openURL:options:
// Supports URI Schemes
- (void)requestDeepLinkDataWithURL:(NSURL *)url {

    NSString *urlStr = url.absoluteString;

    if (!urlStr.length) return;

    // Run the same preprocessing as the legacy handleDeepLink: path so referring-URL query params,
    // the URL skiplist / dropURLOpen check, allowed-scheme filtering and link_click_id extraction are
    // applied before the request is enqueued.
    BOOL filtered = NO;
    [self processDeepLinkURL:url sceneIdentifier:nil filtered:&filtered];

    // The URL matched the skiplist. Preferences are recorded, but the URL itself is never sent.
    if (filtered) return;

    [self requestDeepLinkDataForDeliveredLink:urlStr sceneIdentifier:nil];
}

// Called from the older application:openURL:sourceApplication:annotation:
// Supports URI Schemes
- (void)requestDeepLinkDataWithURL:(NSURL *)url
                 sourceApplication:(NSString *)sourceApplication
                        annotation:(id)annotation {
    // sourceApplication and annotation are accepted for call-site parity with the AppDelegate method.
    // The legacy application:openURL:sourceApplication:annotation: did not use them either.
    [self requestDeepLinkDataWithURL:url];
}

// Called from application:continueUserActivity:restorationHandler:
// Supports Universal Links
- (void)requestDeepLinkDataWithUserActivity:(NSUserActivity *)userActivity {

    // Run the same preprocessing as the legacy continueUserActivity: path so the initial referrer,
    // universal link URL, referring-URL query params, skiplist and link_click_id checks are applied
    // before the request is enqueued. This runs before webpageURL is read because a Spotlight activity
    // carries its Branch link in userInfo, not in webpageURL.
    BOOL filtered = NO;
    [self processUserActivity:userActivity sceneIdentifier:nil filtered:&filtered];

    if (filtered) return;

    // nil only for a non-Branch Spotlight identifier, which enqueues a deferred data lookup rather
    // than resolving a link.
    NSString *urlStr = [self deepLinkURLStringForUserActivity:userActivity];

    [self requestDeepLinkDataForDeliveredLink:urlStr sceneIdentifier:nil];
}

// Called from application:didReceiveRemoteNotification:fetchCompletionHandler:
// Supports Push Notifications
- (void)requestDeepLinkDataWithUserInfo:(NSDictionary *)userInfo {

    NSString *urlStr = [userInfo objectForKey:BRANCH_PUSH_NOTIFICATION_PAYLOAD_KEY];

    if (!urlStr.length) return;

    NSURL *url = [NSURL URLWithString:urlStr];
    if (url) {
        BOOL filtered = NO;
        [self processDeepLinkURL:url sceneIdentifier:nil filtered:&filtered];

        if (filtered) return;
    }

    [self requestDeepLinkDataForDeliveredLink:urlStr sceneIdentifier:nil];
}

#pragma mark - Branch SceneDelegate Deep Linking Convenience Methods

#if !TARGET_OS_TV
// Called from scene:willConnectToSession:options:
- (void)requestDeepLinkDataWithSceneOptions:(nullable UISceneConnectionOptions *)connectionOptions
                                      scene:(UIScene *)scene
                                   callback:(nullable callbackWithParamsAndScene)callback {
    [[BranchLogger shared] logDebug:@"requestDeepLinkDataWithSceneOptions called" error:nil];

    [self setSceneDeepLinkHandler:callback forSceneIdentifier:scene.session.persistentIdentifier];

    // Resolves the connecting activity if there is one, else the connecting URL, else enqueues a
    // nil-URL request for the no-link cold start.
    NSUserActivity *activity = connectionOptions.userActivities.allObjects.firstObject;
    if (activity) {
        [self requestDeepLinkDataWithScene:scene continueUserActivity:activity];
    } else if (connectionOptions.URLContexts.count) {
        [self requestDeepLinkDataWithScene:scene openURLContexts:connectionOptions.URLContexts];
    } else {
        [self requestDeepLinkData:nil sceneIdentifier:scene.session.persistentIdentifier];
    }
}
#endif

// Called from scene:openURLContexts:
- (void)requestDeepLinkDataWithScene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)urlContexts {

    UIOpenURLContext *context = urlContexts.allObjects.firstObject;

    if (!context) return;

    // Run the same preprocessing as the legacy handleDeepLink: path before enqueueing.
    BOOL filtered = NO;
    [self processDeepLinkURL:context.URL sceneIdentifier:scene.session.persistentIdentifier filtered:&filtered];

    if (filtered) return;

    [self requestDeepLinkDataForDeliveredLink:context.URL.absoluteString sceneIdentifier:scene.session.persistentIdentifier];
}

// Called from scene:continueUserActivity:
- (void)requestDeepLinkDataWithScene:(UIScene *)scene continueUserActivity:(NSUserActivity *)userActivity {

    // Run the same preprocessing as the legacy continueUserActivity: path before enqueueing. This runs
    // before webpageURL is read because a Spotlight activity carries its Branch link in userInfo.
    BOOL filtered = NO;
    [self processUserActivity:userActivity sceneIdentifier:scene.session.persistentIdentifier filtered:&filtered];

    if (filtered) return;

    // nil only for a non-Branch Spotlight identifier, which enqueues a deferred data lookup rather
    // than resolving a link.
    NSString *urlStr = [self deepLinkURLStringForUserActivity:userActivity];

    [self requestDeepLinkDataForDeliveredLink:urlStr sceneIdentifier:scene.session.persistentIdentifier];
}


#pragma mark - Branch Attribution Methods

- (void) sendOpen {
    if (self.automaticOpenEvents) {
        [self enqueueUnattributedOpen];
        return;
    }

    if ([_preferenceHelper.attributionLevel isEqualToString:BranchAttributionLevelNone]) {
        [[BranchLogger shared] logDebug:@"Branch Attribution Level set to NONE. Branch sendOpen network request deferred until attribution is enabled." error:nil];
        self.openOwedAtOptIn = YES;
        return;
    }

    if ([self skipReasonForManualOpen]) {
        [[BranchLogger shared] logWarning:[self skipReasonForManualOpen] error:nil];
        return;
    }

    // Built outside the lock because it calls the delegate; the guards are checked again under the
    // lock so a concurrent background open cannot also take the held response.
    BranchRequestOpen *openReq = [self manualOpenRequest];
    @synchronized (self) {
        NSString *reason = [self skipReasonForManualOpen];
        if (reason) {
            [[BranchLogger shared] logWarning:reason error:nil];
            return;
        }
        [self enqueueManualOpenRequest:openReq];
    }
}

// Why a manual -sendOpen would be ignored right now, or nil when it should be sent.
- (NSString *)skipReasonForManualOpen {
    if ([self.requestQueue hasPendingManualOpen]) {
        return @"sendOpen is already pending; ignoring this call until it completes.";
    }

    if (![self hasHeldAttributedOpenResponse] &&
        ![self.requestQueue hasUnfinishedDeepLinkRequest] &&
        self.openSentThisForegroundPeriod) {
        return @"sendOpen already sent an open this foreground period; ignoring this call.";
    }

    return nil;
}

// Builds the open that takes the held link: a manual -sendOpen, the background open, or the open
// sent when attribution leaves NONE. Its link data is read when the request is built, not when it
// is enqueued, so a resolve still in flight can supply it.
- (BranchRequestOpen *)manualOpenRequest {
    BranchRequestOpen *openReq = [self openRequest];

    __weak Branch *weakSelf = self;
    openReq.linkDataResolver = ^NSDictionary * {
        Branch *strongSelf = weakSelf;
        if (!strongSelf) return nil;
        @synchronized (strongSelf) {
            NSDictionary *held = strongSelf->_heldAttributedOpenResponse;
            strongSelf->_heldAttributedOpenResponse = nil;
            return held;
        }
    };
    return openReq;
}

// Enqueues a manual open behind every unfinished deep-link resolve.
- (NSOperation *)enqueueManualOpenRequest:(BranchRequestOpen *)openReq {
    self.openSentThisForegroundPeriod = YES;
    [[BranchLogger shared] logDebug: @"Branch sendOpen network request queued." error:nil];
    return [self.requestQueue enqueue:openReq afterUnfinishedDeepLinkRequests:NSOperationQueuePriorityHigh];
}

- (void)enqueueManualOpenNow {
    BranchRequestOpen *openReq = [self manualOpenRequest];
    @synchronized (self) {
        [self enqueueManualOpenRequest:openReq];
    }
}

// Sends the held attributed open now. Does nothing at NONE, when nothing is held, or while a manual
// open is pending, since that open takes the held response.
- (void)sendHeldAttributedOpen {
    if ([Branch attributionLevelNone] ||
        ![self hasHeldAttributedOpenResponse] ||
        [self.requestQueue hasPendingManualOpen]) {
        return;
    }

    BranchRequestOpen *openReq = [self manualOpenRequest];
    @synchronized (self) {
        if (![self hasHeldAttributedOpenResponse] || [self.requestQueue hasPendingManualOpen]) {
            return;
        }
        [self enqueueManualOpenRequest:openReq];
    }
}

// Whether the background open is due: a response is held, or manual mode has sent no open this
// foreground period. Never due while a manual open is still waiting to start.
- (BOOL)openDueAtBackground {
    if ([self.requestQueue hasPendingManualOpen]) {
        return NO;
    }
    return [self hasHeldAttributedOpenResponse] ||
           (!self.automaticOpenEvents && !self.openSentThisForegroundPeriod);
}

// Sends the open for this foreground period before the app suspends, under a background task so the
// request can still finish. At NONE it records the open as owed instead.
- (void)sendOpenAtBackground {
    if (![self openDueAtBackground]) {
        @synchronized (self) {
            if (!self.automaticOpenEvents &&
                ![self.requestQueue hasPendingManualOpen] &&
                ![self.requestQueue hasUnfinishedInitRequest]) {
                [self clearLinkIdentifiers];
            }
        }
        return;
    }

    if ([Branch attributionLevelNone]) {
        self.openOwedAtOptIn = YES;
        return;
    }

    Class UIApplicationClass = NSClassFromString(@"UIApplication");
    UIApplication *application = self.application ?: [UIApplicationClass sharedApplication];

    NSObject *taskLock = [NSObject new];
    __block UIBackgroundTaskIdentifier backgroundTaskID = UIBackgroundTaskInvalid;
    dispatch_block_t endBackgroundTaskIfNeeded = ^{
        @synchronized (taskLock) {
            if (backgroundTaskID != UIBackgroundTaskInvalid && [application respondsToSelector:@selector(endBackgroundTask:)]) {
                [application endBackgroundTask:backgroundTaskID];
                backgroundTaskID = UIBackgroundTaskInvalid;
            }
        }
    };
    if ([application respondsToSelector:@selector(beginBackgroundTaskWithExpirationHandler:)]) {
        backgroundTaskID = [application beginBackgroundTaskWithExpirationHandler:endBackgroundTaskIfNeeded];
    }

    BranchRequestOpen *openReq = [self manualOpenRequest];
    NSOperation *operation = nil;
    @synchronized (self) {
        if ([self openDueAtBackground]) {
            operation = [self enqueueManualOpenRequest:openReq];
        }
    }

    if (!operation) {
        endBackgroundTaskIfNeeded();
        return;
    }

    operation.completionBlock = endBackgroundTaskIfNeeded;
    if (operation.isFinished) {
        endBackgroundTaskIfNeeded();
    }
}

static BOOL bnc_didWarnOpenWaitsForSendOpen = NO;

// Test-only: lets the once-per-process warning fire again.
+ (void)resetOpenWaitWarningForTesting {
    @synchronized ([Branch class]) {
        bnc_didWarnOpenWaitsForSendOpen = NO;
    }
}

// Logs once per process when manual mode requests an event, LATD or QR code before this period's open.
- (void)warnIfOpenWaitsForSendOpen {
    if (self.automaticOpenEvents || self.openSentThisForegroundPeriod ||
        [self.requestQueue hasPendingManualOpen]) {
        return;
    }

    @synchronized ([Branch class]) {
        if (bnc_didWarnOpenWaitsForSendOpen) return;
        bnc_didWarnOpenWaitsForSendOpen = YES;
    }

    [[BranchLogger shared] logWarning:@"Branch logEvent, LATD or QR code was requested before sendOpen. On the first launch after install, events fail with BNCInitError until the open is sent; later they reach Branch before the open." error:nil];
}

// Notifies the delegate and builds an open request with the shared completion handling.
- (BranchRequestOpen *)openRequest {
    NSURL *URL = (self.preferenceHelper.referringURL.length) ? [NSURL URLWithString:self.preferenceHelper.referringURL] : nil;
    if ([self.delegate respondsToSelector:@selector(branch:willStartSessionWithURL:)]) {
        [self.delegate branch:self willStartSessionWithURL:URL];
    }

    callbackWithStatus openCallback = ^(BOOL success, NSError *error) {
        // callback on main, this is generally what the client expects and maintains our previous behavior
        dispatch_async(dispatch_get_main_queue(), ^ {
            if (error) {
                [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"sendOpen failed with error: %@", error] error:error];
                [self handleInitFailure:error];
            } else {
                [self handleInitSuccess];
                NSDictionary *params = [self getLatestReferringParams];
                [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"sendOpen completed with params: %@", params] error:nil];
            }
        });
    };

    // A launch with no randomized bundle token has never completed an open, so it is a first
    // launch. This is the same criterion -initializeSessionAndCallCallback: uses to choose
    // between BranchOpenRequest and BranchInstallRequest.
    BOOL isInstall = !self.preferenceHelper.randomizedBundleToken;
    BranchRequestOpen *openReq = [[BranchRequestOpen alloc] initWithCallback:openCallback isInstall:isInstall];
    openReq.urlString = nil;
    openReq.traceCallback = bnc_tracingCallback;
    return openReq;
}

// Enqueues the organic open.
- (void)enqueueUnattributedOpen {
    [[BranchLogger shared] logDebug:@"sendOpen called" error:nil];

    if ([_preferenceHelper.attributionLevel isEqualToString:BranchAttributionLevelNone]) {
        [[BranchLogger shared] logDebug: @"Branch Attribution Level set to NONE. Branch sendOpen network request prevented. Clearing link identifiers to prevent reuse." error:nil];
        [self clearLinkIdentifiers];
        return;
    }

    BranchRequestOpen *openReq = [self openRequest];
    self.openSentThisForegroundPeriod = YES;
    [[BranchLogger shared] logDebug: @"Branch sendOpen network request queued." error:nil];
    [self.requestQueue enqueue:openReq withPriority:NSOperationQueuePriorityHigh];
}

// Sends the attributed open for a resolved link. An install reaches this path too: a first launch
// attributed to a clicked link resolves first and spawns its open here.
- (void)enqueueAttributedOpenWithResponseData:(NSDictionary *)responseData {
    [[BranchLogger shared] logDebug:[NSString stringWithFormat:@"sendOpen called with responseData: %@", responseData] error:nil];

    if ([_preferenceHelper.attributionLevel isEqualToString:BranchAttributionLevelNone]) {
        [[BranchLogger shared] logDebug: @"Branch Attribution Level set to NONE. Branch sendOpen network request deferred until attribution is enabled." error:nil];
        [self holdAttributedOpenResponse:responseData];
        return;
    }

    BranchRequestOpen *openReq = [self openRequest];
    openReq.linkData = responseData;

    self.openSentThisForegroundPeriod = YES;
    [[BranchLogger shared] logDebug: @"Branch sendOpen network request queued." error:nil];
    [self.requestQueue enqueue:openReq withPriority:NSOperationQueuePriorityHigh];
}

@end
