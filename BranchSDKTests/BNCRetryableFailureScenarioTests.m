//
//  BNCRetryableFailureScenarioTests.m
//  BranchSDKTests
//
//  Copyright © 2026 Branch, Inc. All rights reserved.
//
//  Drives each failure scenario from a public API through a real BNCServerInterface whose network
//  service is scripted per attempt, and checks the error domain, code, retryable flag, failure
//  reason and number of network attempts the caller sees.
//

#import <XCTest/XCTest.h>
#import <objc/runtime.h>
#import "Branch.h"
#import "BranchConfiguration.h"
#import "BranchEvent.h"
#import "BranchLinkBuilder.h"
#import "BranchLinkProperties.h"
#import "BNCPreferenceHelper.h"
#import "BNCReachability.h"
#import "BNCServerInterface.h"
#import "BNCServerRequestQueue.h"
#import "BNCNetworkServiceProtocol.h"
#import "BranchRequestOpen.h"
#import "BranchRequestDeepLink.h"
#import "BranchLifecycleTestIsolation.h"
#import "NSError+Branch.h"

static NSString * const kScenarioBranchKey = @"key_live_hcnegAumkH7Kv18M8AOHhfgiohpXq5tB";
static NSString * const kScenarioUserURL = @"https://example.app.link";
static NSInteger const kScenarioRetryCount = 3;

@interface Branch (RetryableFailureScenarioTests)
+ (void)resetInitializationGuardForTesting;
@end

@interface BNCServerRequestQueue (RetryableFailureScenarioTests)
@property (strong, nonatomic) NSOperationQueue *operationQueue;
@property (copy, nonatomic) NSString *branchKey;
@end

#pragma mark - Scripted network

// One scripted network attempt: an HTTP status with an optional JSON body, or a transport error.
@interface BNCScenarioStep : NSObject
@property (nonatomic, assign) NSInteger status;
@property (nonatomic, strong, nullable) NSData *body;
@property (nonatomic, strong, nullable) NSError *error;
@end

@implementation BNCScenarioStep
@end

@interface BNCScenarioOperation : NSObject <BNCNetworkOperationProtocol>
@property (nonatomic, readonly, copy) NSURLRequest *request;
@property (nonatomic, readonly, copy) NSHTTPURLResponse *response;
@property (nonatomic, readonly, strong) NSData *responseData;
@property (nonatomic, readonly, copy) NSError *error;
@property (nonatomic, readonly, copy) NSDate *startDate;
@property (nonatomic, readonly, copy) NSDate *timeoutDate;
@property (nonatomic, strong) NSDictionary *userInfo;
@property (nonatomic, copy) void (^completion)(id<BNCNetworkOperationProtocol>);
@end

@implementation BNCScenarioOperation
@synthesize request = _request, response = _response, responseData = _responseData,
            error = _error, startDate = _startDate, timeoutDate = _timeoutDate;

- (instancetype)initWithRequest:(NSURLRequest *)request step:(BNCScenarioStep *)step {
    self = [super init];
    if (self) {
        _request = [request copy];
        if (step.error) {
            _error = [step.error copy];
        } else {
            _response = [[NSHTTPURLResponse alloc] initWithURL:request.URL
                                                    statusCode:step.status
                                                   HTTPVersion:@"HTTP/1.1"
                                                  headerFields:nil];
            _responseData = step.body;
        }
        _startDate = [NSDate date];
        _timeoutDate = [NSDate dateWithTimeIntervalSinceNow:60];
    }
    return self;
}

- (void)start {
    if (self.completion) {
        self.completion(self);
    }
}

@end

// Shared script, so the instance the interface holds reaches what the test configured.
static NSArray<BNCScenarioStep *> *gScenarioSteps = nil;
static NSMutableArray<NSString *> *gScenarioRequestURLs = nil;

@interface BNCScenarioNetworkService : NSObject <BNCNetworkServiceProtocol>
@property (nonatomic, strong) NSDictionary *userInfo;
@end

@implementation BNCScenarioNetworkService

+ (id<BNCNetworkServiceProtocol>)new {
    return [[self alloc] init];
}

- (id<BNCNetworkOperationProtocol>)networkOperationWithURLRequest:(NSMutableURLRequest *)request
                                                       completion:(void (^)(id<BNCNetworkOperationProtocol>))completion {
    BNCScenarioStep *step = nil;
    @synchronized ([BNCScenarioNetworkService class]) {
        NSUInteger attempt = gScenarioRequestURLs.count;
        [gScenarioRequestURLs addObject:request.URL.absoluteString ?: @""];
        if (gScenarioSteps.count > 0) {
            step = gScenarioSteps[MIN(attempt, gScenarioSteps.count - 1)];
        }
    }
    if (!step) {
        step = [BNCScenarioStep new];
        step.status = 200;
        step.body = [NSJSONSerialization dataWithJSONObject:@{} options:0 error:nil];
    }
    BNCScenarioOperation *operation = [[BNCScenarioOperation alloc] initWithRequest:request step:step];
    operation.completion = completion;
    return operation;
}

- (void)cancelAllOperations { }

@end

#pragma mark - Delegate recorder

@interface BNCScenarioSessionDelegate : NSObject <BranchDelegate>
@property (nonatomic, strong, nullable) NSError *failureError;
@property (nonatomic, assign) BOOL didFail;
@property (nonatomic, assign) BOOL didStart;
@property (nonatomic, strong, nullable) XCTestExpectation *finished;
@end

@implementation BNCScenarioSessionDelegate

- (void)branch:(Branch *)branch failedToStartSessionWithURL:(NSURL *)url error:(NSError *)error {
    self.didFail = YES;
    self.failureError = error;
    [self.finished fulfill];
}

- (void)branch:(Branch *)branch didStartSessionWithURL:(NSURL *)url branchLink:(BranchLink *)branchLink {
    self.didStart = YES;
    [self.finished fulfill];
}

@end

#pragma mark - Tests

@interface BNCRetryableFailureScenarioTests : XCTestCase
@property (nonatomic, strong) Branch *branch;
@property (nonatomic, strong) BNCServerInterface *serverInterface;
@property (nonatomic, strong) BNCServerRequestQueue *testQueue;
@property (nonatomic, strong) id savedServerInterface;
@property (nonatomic, strong) BNCScenarioSessionDelegate *sessionDelegate;
@property (nonatomic, copy) NSString *savedAttributionLevel;
@property (nonatomic, copy) NSString *savedDeviceToken;
@property (nonatomic, copy) NSString *savedBundleToken;
@property (nonatomic, copy) NSString *savedUserURL;
@property (nonatomic, copy) NSString *savedLinkClickIdentifier;
@property (nonatomic, copy) NSString *savedReferringURL;
@property (nonatomic, copy) NSString *savedSessionParams;
@property (nonatomic, assign) BOOL savedDropURLOpen;
@property (nonatomic, assign) IMP originalVPNImplementation;
@property (nonatomic, assign) IMP originalReachabilityImplementation;
@end

@implementation BNCRetryableFailureScenarioTests

- (void)setUp {
    [super setUp];
    @synchronized ([BNCScenarioNetworkService class]) {
        gScenarioSteps = nil;
        gScenarioRequestURLs = [NSMutableArray array];
    }

    [Branch resetInitializationGuardForTesting];
    self.branch = [Branch initialize:[[BranchConfiguration alloc] initWithKey:kScenarioBranchKey]];
    [self absorbPendingIsolationQueueWorkForBranch:self.branch];
    [self detachLifecycleObserversFromBranch:self.branch];

    BNCPreferenceHelper *preferenceHelper = [BNCPreferenceHelper sharedInstance];
    self.savedAttributionLevel = preferenceHelper.attributionLevel;
    self.savedDeviceToken = preferenceHelper.randomizedDeviceToken;
    self.savedBundleToken = preferenceHelper.randomizedBundleToken;
    self.savedUserURL = preferenceHelper.userUrl;
    self.savedLinkClickIdentifier = preferenceHelper.linkClickIdentifier;
    self.savedReferringURL = preferenceHelper.referringURL;
    self.savedSessionParams = preferenceHelper.sessionParams;
    self.savedDropURLOpen = preferenceHelper.dropURLOpen;

    preferenceHelper.attributionLevel = BranchAttributionLevelFull;
    preferenceHelper.randomizedDeviceToken = @"scenario_device_token";
    preferenceHelper.randomizedBundleToken = @"scenario_bundle_token";
    preferenceHelper.userUrl = kScenarioUserURL;
    preferenceHelper.referringURL = nil;
    preferenceHelper.dropURLOpen = NO;

    BNCPreferenceHelper *interfacePreferences = [[BNCPreferenceHelper alloc] init];
    interfacePreferences.retryCount = kScenarioRetryCount;
    interfacePreferences.retryInterval = 0;
    self.serverInterface = [[BNCServerInterface alloc] init];
    self.serverInterface.preferenceHelper = interfacePreferences;
    [self.serverInterface setValue:[BNCScenarioNetworkService new] forKey:@"networkService"];

    BNCServerRequestQueue *sharedQueue = [BNCServerRequestQueue getInstance];
    self.testQueue = [BNCServerRequestQueue new];
    [self.testQueue configureWithServerInterface:self.serverInterface
                                       branchKey:sharedQueue.branchKey
                                preferenceHelper:preferenceHelper];
    [self.branch setValue:self.testQueue forKey:@"requestQueue"];
    self.savedServerInterface = [self.branch valueForKey:@"serverInterface"];
    [self.branch setValue:self.serverInterface forKey:@"serverInterface"];

    self.sessionDelegate = [BNCScenarioSessionDelegate new];
    self.branch.delegate = self.sessionDelegate;
}

- (void)tearDown {
    [self restoreVPNState];
    [self restoreReachabilityStatus];
    [BranchRequestOpen releaseOpenResponseLock];
    [BranchRequestDeepLink releaseDeepLinkResponseLock];
    [self.testQueue.operationQueue cancelAllOperations];
    [self queueDidDrainWithin:5];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];

    self.branch.delegate = nil;
    [self.branch setValue:[BNCServerRequestQueue getInstance] forKey:@"requestQueue"];
    [self.branch setValue:self.savedServerInterface forKey:@"serverInterface"];
    [self reattachLifecycleObserversToBranch:self.branch];

    BNCPreferenceHelper *preferenceHelper = [BNCPreferenceHelper sharedInstance];
    preferenceHelper.attributionLevel = self.savedAttributionLevel;
    preferenceHelper.randomizedDeviceToken = self.savedDeviceToken;
    preferenceHelper.randomizedBundleToken = self.savedBundleToken;
    preferenceHelper.userUrl = self.savedUserURL;
    preferenceHelper.linkClickIdentifier = self.savedLinkClickIdentifier;
    preferenceHelper.referringURL = self.savedReferringURL;
    preferenceHelper.sessionParams = self.savedSessionParams;
    preferenceHelper.dropURLOpen = self.savedDropURLOpen;

    @synchronized ([BNCScenarioNetworkService class]) {
        gScenarioSteps = nil;
        gScenarioRequestURLs = nil;
    }
    self.testQueue = nil;
    self.serverInterface = nil;
    self.sessionDelegate = nil;
    self.branch = nil;
    [super tearDown];
}

#pragma mark Helpers

// Replaces +[NSError isConnectedToVPN] with a fixed answer until -restoreVPNState.
- (void)forceVPNConnected:(BOOL)connected {
    Method method = class_getClassMethod([NSError class], NSSelectorFromString(@"isConnectedToVPN"));
    XCTAssertTrue(method != NULL);
    IMP replacement = imp_implementationWithBlock(^BOOL(id receiver) {
        return connected;
    });
    IMP previous = method_setImplementation(method, replacement);
    if (!self.originalVPNImplementation) {
        self.originalVPNImplementation = previous;
    }
}

- (void)restoreVPNState {
    if (self.originalVPNImplementation) {
        Method method = class_getClassMethod([NSError class], NSSelectorFromString(@"isConnectedToVPN"));
        method_setImplementation(method, self.originalVPNImplementation);
        self.originalVPNImplementation = NULL;
    }
}

// Replaces -[BNCReachability reachabilityStatus] with a fixed answer until -restoreReachabilityStatus.
- (void)forceReachabilityStatus:(nullable NSString *)status {
    Method method = class_getInstanceMethod([BNCReachability class], @selector(reachabilityStatus));
    XCTAssertTrue(method != NULL);
    IMP replacement = imp_implementationWithBlock(^NSString *(id receiver) {
        return status;
    });
    IMP previous = method_setImplementation(method, replacement);
    if (!self.originalReachabilityImplementation) {
        self.originalReachabilityImplementation = previous;
    }
}

- (void)restoreReachabilityStatus {
    if (self.originalReachabilityImplementation) {
        Method method = class_getInstanceMethod([BNCReachability class], @selector(reachabilityStatus));
        method_setImplementation(method, self.originalReachabilityImplementation);
        self.originalReachabilityImplementation = NULL;
    }
}

// The transport error a DNS sinkhole produces: CFNetwork -1000 underneath, POSIX EINVAL in the stream keys.
- (NSError *)dnsBlockerShapedError {
    NSError *cfError = [NSError errorWithDomain:(NSString *)kCFErrorDomainCFNetwork code:-1000 userInfo:nil];
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:@{
        NSUnderlyingErrorKey: cfError,
        @"_kCFStreamErrorDomainKey": @1,
        @"_kCFStreamErrorCodeKey": @22,
    }];
}

// The transport error a VPN-based blocker produces: CFNetwork -1004 underneath, ECONNREFUSED in the stream key.
- (NSError *)vpnBlockerShapedError {
    NSError *cfError = [NSError errorWithDomain:(NSString *)kCFErrorDomainCFNetwork code:-1004 userInfo:nil];
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:@{
        NSUnderlyingErrorKey: cfError,
        @"_kCFStreamErrorDomainKey": @1,
        @"_kCFStreamErrorCodeKey": @61,
    }];
}

// Waits up to `timeout` seconds for the test queue to have no operations. Returns NO on timeout.
- (BOOL)queueDidDrainWithin:(NSTimeInterval)timeout {
    NSOperationQueue *operationQueue = self.testQueue.operationQueue;
    NSPredicate *drained = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
        return operationQueue.operationCount == 0;
    }];
    XCTNSPredicateExpectation *expectation = [[XCTNSPredicateExpectation alloc] initWithPredicate:drained object:nil];
    return [XCTWaiter waitForExpectations:@[ expectation ] timeout:timeout] == XCTWaiterResultCompleted;
}

- (void)scriptSteps:(NSArray<BNCScenarioStep *> *)steps {
    @synchronized ([BNCScenarioNetworkService class]) {
        gScenarioSteps = [steps copy];
    }
}

- (void)scriptStatus:(NSInteger)status body:(nullable NSDictionary *)body {
    BNCScenarioStep *step = [BNCScenarioStep new];
    step.status = status;
    if (body) {
        step.body = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    [self scriptSteps:@[ step ]];
}

- (void)scriptTransportError:(NSError *)error {
    BNCScenarioStep *step = [BNCScenarioStep new];
    step.error = error;
    [self scriptSteps:@[ step ]];
}

- (NSDictionary *)errorBodyWithCode:(NSInteger)code message:(NSString *)message {
    return @{ @"error": @{ @"code": @(code), @"message": message } };
}

- (NSArray<NSString *> *)requestURLs {
    @synchronized ([BNCScenarioNetworkService class]) {
        return [gScenarioRequestURLs copy];
    }
}

- (NSUInteger)attempts {
    return [self requestURLs].count;
}

- (NSUInteger)attemptsToEndpoint:(NSString *)endpoint {
    NSUInteger count = 0;
    for (NSString *url in [self requestURLs]) {
        if ([url containsString:endpoint]) {
            count += 1;
        }
    }
    return count;
}

- (BranchLinkProperties *)uniqueLinkProperties {
    BranchLinkProperties *linkProperties = [BranchLinkProperties new];
    linkProperties.channel = [NSUUID UUID].UUIDString;
    return linkProperties;
}

// Requests a short URL through the public link builder and returns the callback's URL and error.
- (NSError *)shortURLErrorWithURL:(NSString * _Nullable * _Nullable)urlOut {
    BranchLinkBuilder *builder = [[BranchLinkBuilder alloc] init];
    XCTestExpectation *calledBack = [self expectationWithDescription:@"short URL callback"];
    __block NSString *deliveredURL = nil;
    __block NSError *deliveredError = nil;
    [builder getShortURLWithLinkProperties:[self uniqueLinkProperties]
                                  callback:^(NSString *url, NSError *error) {
        deliveredURL = url;
        deliveredError = error;
        [calledBack fulfill];
    }];
    [self waitForExpectations:@[ calledBack ] timeout:10];
    if (urlOut) {
        *urlOut = deliveredURL;
    }
    return deliveredError;
}

- (NSError *)shortURLError {
    return [self shortURLErrorWithURL:NULL];
}

- (void)assertError:(NSError *)error
             domain:(NSString *)domain
               code:(NSInteger)code
          retryable:(BOOL)retryable
           attempts:(NSUInteger)attempts {
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.domain, domain);
    XCTAssertEqual(error.code, code);
    XCTAssertNotNil(error.userInfo[BNCErrorIsRetryableKey]);
    XCTAssertEqual([error.userInfo[BNCErrorIsRetryableKey] boolValue], retryable);
    XCTAssertEqual([self attempts], attempts);
}

- (void)assertBranchError:(NSError *)error
                     code:(BNCErrorCode)code
                retryable:(BOOL)retryable
                   reason:(NSString *)reason
                 attempts:(NSUInteger)attempts {
    [self assertError:error domain:BNCErrorDomain code:code retryable:retryable attempts:attempts];
    XCTAssertEqualObjects(error.localizedFailureReason, reason);
}

#pragma mark HTTP status rows

- (void)testServerErrorWithoutBody {
    [self scriptStatus:500 body:nil];
    [self assertBranchError:[self shortURLError] code:BNCServerProblemError retryable:YES
                     reason:@"HTTP status code 500" attempts:1 + kScenarioRetryCount];
}

- (void)testServerErrorWithBody {
    [self scriptStatus:503 body:[self errorBodyWithCode:503 message:@"Service unavailable"]];
    [self assertBranchError:[self shortURLError] code:BNCServerProblemError retryable:YES
                     reason:@"Service unavailable" attempts:1 + kScenarioRetryCount];
}

- (void)testConflict {
    [self scriptStatus:409 body:[self errorBodyWithCode:409 message:@"Alias already in use"]];
    [self assertBranchError:[self shortURLError] code:BNCDuplicateResourceError retryable:NO
                     reason:@"Alias already in use" attempts:1];
}

- (void)testRateLimitedIsRetryableAfterOneAttempt {
    [self scriptStatus:429 body:nil];
    [self assertBranchError:[self shortURLError] code:BNCRateLimitedError retryable:YES
                     reason:@"HTTP status code 429" attempts:1];
}

- (void)testServerTimeoutIsRetryableAfterOneAttempt {
    [self scriptStatus:408 body:nil];
    [self assertBranchError:[self shortURLError] code:BNCRequestTimeoutError retryable:YES
                     reason:@"HTTP status code 408" attempts:1];
}

- (void)testOtherClientErrorWithoutBody {
    [self scriptStatus:404 body:nil];
    [self assertBranchError:[self shortURLError] code:BNCBadRequestError retryable:NO
                     reason:@"HTTP status code 404" attempts:1];
}

- (void)testOtherClientErrorWithBody {
    [self scriptStatus:422 body:[self errorBodyWithCode:BNCAttributionLevelNoneError message:@"Unprocessable"]];
    [self assertBranchError:[self shortURLError] code:BNCBadRequestError retryable:NO
                     reason:@"Unprocessable" attempts:1];
}

- (void)testKeyRejectedByServer {
    NSString *message = @"Invalid or missing app id, Branch key, or secret";
    [self scriptStatus:400 body:[self errorBodyWithCode:400 message:message]];
    [self assertBranchError:[self shortURLError] code:BNCBadRequestError retryable:NO
                     reason:message attempts:1];
}

#pragma mark Client-side rows

- (void)testKeyMissingOrMalformed {
    for (NSString *key in @[ @"", @"not_a_branch_key" ]) {
        NSError *error = nil;
        BOOL valid = [[[BranchConfiguration alloc] initWithKey:key] validate:&error];
        XCTAssertFalse(valid, @"key '%@'", key);
        XCTAssertEqualObjects(error.domain, BNCErrorDomain, @"key '%@'", key);
        XCTAssertEqual(error.code, BNCInvalidConfigurationError, @"key '%@'", key);
        XCTAssertFalse([error.userInfo[BNCErrorIsRetryableKey] boolValue], @"key '%@'", key);
    }
    XCTAssertEqual([self attempts], (NSUInteger)0);
}

- (void)testNoSession {
    [BNCPreferenceHelper sharedInstance].randomizedDeviceToken = nil;
    NSError *error = [self shortURLError];
    [self assertError:error domain:BNCErrorDomain code:BNCInitError retryable:NO attempts:0];
}

- (void)testAttributionLevelNone {
    [BNCPreferenceHelper sharedInstance].attributionLevel = BranchAttributionLevelNone;
    NSError *error = [self shortURLError];
    [self assertError:error domain:BNCErrorDomain code:BNCAttributionLevelNoneError retryable:NO attempts:0];
}

- (void)testBeforeInitialize {
    [Branch resetInitializationGuardForTesting];

    XCTestExpectation *calledBack = [self expectationWithDescription:@"short URL callback"];
    __block NSError *deliveredError = nil;
    [[[BranchLinkBuilder alloc] init] getShortURLWithLinkProperties:[self uniqueLinkProperties]
                                                           callback:^(NSString *url, NSError *error) {
        deliveredError = error;
        [calledBack fulfill];
    }];
    [self waitForExpectations:@[ calledBack ] timeout:5];

    [Branch initialize:[[BranchConfiguration alloc] initWithKey:kScenarioBranchKey]];

    [self assertError:deliveredError domain:BNCErrorDomain code:BNCInitError retryable:NO attempts:0];
}

#pragma mark Transport rows

- (void)testTransportTimeout {
    [self scriptTransportError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]];
    [self assertError:[self shortURLError] domain:NSURLErrorDomain code:NSURLErrorTimedOut
            retryable:YES attempts:1 + kScenarioRetryCount];
}

- (void)testTransportConnectivityGroup {
    NSArray<NSNumber *> *codes = @[ @(NSURLErrorNotConnectedToInternet), @(NSURLErrorCannotConnectToHost),
                                    @(NSURLErrorCannotFindHost), @(NSURLErrorNetworkConnectionLost) ];
    for (NSNumber *code in codes) {
        @synchronized ([BNCScenarioNetworkService class]) {
            [gScenarioRequestURLs removeAllObjects];
        }
        [self scriptTransportError:[NSError errorWithDomain:NSURLErrorDomain code:code.integerValue userInfo:nil]];
        [self assertError:[self shortURLError] domain:NSURLErrorDomain code:code.integerValue
                retryable:YES attempts:1 + kScenarioRetryCount];
    }
}

- (void)testTransportConnectionAbortedInBackground {
    [self scriptTransportError:[NSError errorWithDomain:NSPOSIXErrorDomain code:ECONNABORTED userInfo:nil]];
    [self assertError:[self shortURLError] domain:NSPOSIXErrorDomain code:ECONNABORTED
            retryable:YES attempts:1 + kScenarioRetryCount];
}

- (void)testTransportKnownPermanent {
    for (NSNumber *code in @[ @(NSURLErrorBadURL), @(NSURLErrorServerCertificateUntrusted) ]) {
        @synchronized ([BNCScenarioNetworkService class]) {
            [gScenarioRequestURLs removeAllObjects];
        }
        [self scriptTransportError:[NSError errorWithDomain:NSURLErrorDomain code:code.integerValue userInfo:nil]];
        [self assertError:[self shortURLError] domain:NSURLErrorDomain code:code.integerValue
                retryable:NO attempts:1 + kScenarioRetryCount];
    }
}

#pragma mark Ad blocker rows

- (void)testDNSAdBlockerIsDeliveredAfterOneAttempt {
    NSError *raw = [self dnsBlockerShapedError];
    [self scriptTransportError:raw];

    NSString *url = nil;
    NSError *error = [self shortURLErrorWithURL:&url];

    [self assertBranchError:error code:BNCDNSAdBlockerError retryable:NO
                     reason:raw.localizedDescription attempts:1];
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    XCTAssertEqualObjects(underlying.domain, NSURLErrorDomain);
    XCTAssertEqual(underlying.code, NSURLErrorBadURL);
    XCTAssertTrue([url hasPrefix:kScenarioUserURL], @"%@", url);
}

- (void)testVPNAdBlockerIsDeliveredAfterAllAttempts {
    [self forceVPNConnected:YES];
    NSError *raw = [self vpnBlockerShapedError];
    [self scriptTransportError:raw];

    NSError *error = [self shortURLError];

    [self assertBranchError:error code:BNCVPNAdBlockerError retryable:NO
                     reason:raw.localizedDescription attempts:1 + kScenarioRetryCount];
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    XCTAssertEqualObjects(underlying.domain, NSURLErrorDomain);
    XCTAssertEqual(underlying.code, NSURLErrorCannotConnectToHost);
}

- (void)testVPNShapedErrorThatClearsOnRetrySucceeds {
    [self forceVPNConnected:YES];
    BNCScenarioStep *refused = [BNCScenarioStep new];
    refused.error = [self vpnBlockerShapedError];
    BNCScenarioStep *success = [BNCScenarioStep new];
    success.status = 200;
    success.body = [NSJSONSerialization dataWithJSONObject:@{ @"url": @"https://example.app.link/recovered" }
                                                   options:0 error:nil];
    [self scriptSteps:@[ refused, success ]];

    NSString *url = nil;
    XCTAssertNil([self shortURLErrorWithURL:&url]);
    XCTAssertEqualObjects(url, @"https://example.app.link/recovered");
    XCTAssertEqual([self attempts], (NSUInteger)2);
}

- (void)testVPNShapedErrorWithoutVPNIsARetriedTransportError {
    [self forceVPNConnected:NO];
    [self scriptTransportError:[self vpnBlockerShapedError]];

    [self assertError:[self shortURLError] domain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost
            retryable:YES attempts:1 + kScenarioRetryCount];
}

#pragma mark Caller-visible changes, end to end

- (void)testOpenWithBodylessServerErrorFailsTheSessionAndKeepsLinkIdentifiers {
    [BNCPreferenceHelper sharedInstance].linkClickIdentifier = @"scenario_link_click_id";
    [self scriptStatus:500 body:nil];
    self.sessionDelegate.finished = [self expectationWithDescription:@"session finished"];

    [self.branch sendOpen];
    [self waitForExpectations:@[ self.sessionDelegate.finished ] timeout:10];

    XCTAssertTrue(self.sessionDelegate.didFail);
    XCTAssertFalse(self.sessionDelegate.didStart);
    [self assertBranchError:self.sessionDelegate.failureError code:BNCServerProblemError retryable:YES
                     reason:@"HTTP status code 500" attempts:1 + kScenarioRetryCount];
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/events/open"], (NSUInteger)(1 + kScenarioRetryCount));
    XCTAssertEqualObjects([BNCPreferenceHelper sharedInstance].linkClickIdentifier, @"scenario_link_click_id");
}

- (void)testOpenWithBodylessServerErrorIsSwallowedWithDropURLOpen {
    [BNCPreferenceHelper sharedInstance].dropURLOpen = YES;
    [self scriptStatus:500 body:nil];
    self.sessionDelegate.finished = [self expectationWithDescription:@"session finished"];

    [self.branch sendOpen];
    [self waitForExpectations:@[ self.sessionDelegate.finished ] timeout:10];

    XCTAssertFalse(self.sessionDelegate.didFail);
    XCTAssertTrue(self.sessionDelegate.didStart);
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/events/open"], (NSUInteger)(1 + kScenarioRetryCount));
}

// Scripts `failure` for each of `failures` /v3/deeplink attempts and a 200 for the open that follows,
// resolves a link and returns the error its callback receives once the queue has drained.
- (NSError *)deepLinkErrorAfterFailures:(NSUInteger)failures step:(BNCScenarioStep *)failure {
    BNCScenarioStep *success = [BNCScenarioStep new];
    success.status = 200;
    success.body = [NSJSONSerialization dataWithJSONObject:@{} options:0 error:nil];
    NSMutableArray<BNCScenarioStep *> *steps = [NSMutableArray array];
    for (NSUInteger i = 0; i < failures; i++) {
        [steps addObject:failure];
    }
    [steps addObject:success];
    [self scriptSteps:steps];
    [self.branch setValue:@NO forKey:@"openSentThisForegroundPeriod"];

    XCTestExpectation *calledBack = [self expectationWithDescription:@"deep link callback"];
    __block NSError *deliveredError = nil;
    [self.branch requestDeepLinkData:@"https://example.app.link/scenario-deeplink"
                            callback:^(NSDictionary *params, NSError *error) {
        deliveredError = error;
        [calledBack fulfill];
    }];
    [self waitForExpectations:@[ calledBack ] timeout:10];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    XCTAssertTrue([self queueDidDrainWithin:5], @"the request queue did not drain");
    return deliveredError;
}

- (void)testDeepLinkClientErrorFailsTheCallbackAndSendsOneOpen {
    BNCScenarioStep *failure = [BNCScenarioStep new];
    failure.status = 400;

    NSError *error = [self deepLinkErrorAfterFailures:1 step:failure];

    [self assertBranchError:error code:BNCBadRequestError retryable:NO
                     reason:@"HTTP status code 400" attempts:2];
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/deeplink"], (NSUInteger)1);
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/events/open"], (NSUInteger)1);
}

- (void)testDeepLinkServerErrorWithHTMLBodyFailsTheCallbackAndSendsOneOpen {
    BNCScenarioStep *failure = [BNCScenarioStep new];
    failure.status = 503;
    failure.body = [@"<html><body>503 Service Unavailable</body></html>" dataUsingEncoding:NSUTF8StringEncoding];

    NSError *error = [self deepLinkErrorAfterFailures:1 + kScenarioRetryCount step:failure];

    [self assertBranchError:error code:BNCServerProblemError retryable:YES
                     reason:@"HTTP status code 503" attempts:2 + kScenarioRetryCount];
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/deeplink"], (NSUInteger)(1 + kScenarioRetryCount));
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/events/open"], (NSUInteger)1);
}

- (void)testDeepLinkTransportErrorFailsTheCallbackAndSendsOneOpen {
    BNCScenarioStep *failure = [BNCScenarioStep new];
    failure.error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];

    NSError *error = [self deepLinkErrorAfterFailures:1 + kScenarioRetryCount step:failure];

    [self assertError:error domain:NSURLErrorDomain code:NSURLErrorTimedOut
            retryable:YES attempts:2 + kScenarioRetryCount];
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/events/open"], (NSUInteger)1);
}

- (void)testSpotlightIndexingWithNoObjectIsAGeneralError {
    __block NSError *deliveredError = nil;
    BranchUniversalObject *missing = nil;
    [self.branch indexOnSpotlightWithBranchUniversalObject:missing
                                            linkProperties:[BranchLinkProperties new]
                                                completion:^(BranchUniversalObject *object, NSString *url, NSError *error) {
        deliveredError = error;
    }];

    [self assertBranchError:deliveredError code:BNCGeneralError retryable:NO
                     reason:@"-[Branch indexOnSpotlightWithBranchUniversalObject:linkProperties:completion:] requires a BranchUniversalObject."
                   attempts:0];
}

- (void)testShortURLHTTPErrorReturnsLongLinkAndError {
    [self scriptStatus:400 body:[self errorBodyWithCode:400 message:@"Bad link data"]];

    NSString *url = nil;
    NSError *error = [self shortURLErrorWithURL:&url];

    [self assertBranchError:error code:BNCBadRequestError retryable:NO reason:@"Bad link data" attempts:1];
    XCTAssertEqual([self attemptsToEndpoint:@"/v1/url"], (NSUInteger)1);
    XCTAssertTrue([url hasPrefix:kScenarioUserURL], @"%@", url);
}

- (void)testEventHTTPErrorCompletesWithFailure {
    [self scriptStatus:503 body:nil];

    XCTestExpectation *completed = [self expectationWithDescription:@"event completion"];
    __block BOOL deliveredSuccess = YES;
    __block NSError *deliveredError = nil;
    [[BranchEvent standardEvent:BranchStandardEventPurchase] logEventWithCompletion:^(BOOL success, NSError *error) {
        deliveredSuccess = success;
        deliveredError = error;
        [completed fulfill];
    }];
    [self waitForExpectations:@[ completed ] timeout:10];

    XCTAssertFalse(deliveredSuccess);
    [self assertBranchError:deliveredError code:BNCServerProblemError retryable:YES
                     reason:@"HTTP status code 503" attempts:1 + kScenarioRetryCount];
    XCTAssertEqual([self attemptsToEndpoint:@"/v3/events/standard"], (NSUInteger)(1 + kScenarioRetryCount));
}

- (void)testEventWithoutConnectivityIsARetryableTransportError {
    [self forceReachabilityStatus:nil];

    XCTestExpectation *completed = [self expectationWithDescription:@"event completion"];
    __block BOOL deliveredSuccess = YES;
    __block NSError *deliveredError = nil;
    [[BranchEvent standardEvent:BranchStandardEventPurchase] logEventWithCompletion:^(BOOL success, NSError *error) {
        deliveredSuccess = success;
        deliveredError = error;
        [completed fulfill];
    }];
    [self waitForExpectations:@[ completed ] timeout:5];

    XCTAssertFalse(deliveredSuccess);
    [self assertError:deliveredError domain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet
            retryable:YES attempts:0];
    XCTAssertEqualObjects(deliveredError.localizedDescription, @"The Internet connection appears to be offline.");
    XCTAssertEqualObjects(deliveredError.localizedFailureReason, @"-[BranchEvent logEventWithCompletion:] did not send the event because the device is offline.");
}

@end
