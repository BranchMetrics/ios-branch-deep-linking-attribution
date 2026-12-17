//
//  BranchQRCodeTests.m
//  Branch-SDK-Tests
//
//  Created by Nipun Singh on 4/14/22.
//  Copyright © 2022 Branch, Inc. All rights reserved.
//

#import <XCTest/XCTest.h>
#import <objc/runtime.h>
#import "Branch.h"
#import "BranchQRCode.h"
#import "BNCQRCodeCache.h"
#import "BranchConfiguration.h"
#import "NSError+Branch.h"

@interface Branch (BranchQRCodeTest)
+ (void)resetInitializationGuardForTesting;
+ (void)resetBranchKey;
@end

// Fails every QR code request with the error the test sets.
static NSError *gQRCodeStubError = nil;

@interface BranchQRCodeFailingURLProtocol : NSURLProtocol
@end

@implementation BranchQRCodeFailingURLProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    return gQRCodeStubError != nil && [request.URL.path hasSuffix:@"/v1/qr-code"];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    [self.client URLProtocol:self didFailWithError:gQRCodeStubError];
}

- (void)stopLoading { }

@end

@interface BranchQRCodeTests : XCTestCase
@property (nonatomic, assign) IMP originalVPNImplementation;
@end

@implementation BranchQRCodeTests

// The QR code request reads the key set by +initialize:, so every test starts from the real key.
- (void)setUp {
    [super setUp];
    [self initializeBranch];
}

- (void)tearDown {
    [NSURLProtocol unregisterClass:[BranchQRCodeFailingURLProtocol class]];
    gQRCodeStubError = nil;
    if (self.originalVPNImplementation) {
        Method method = class_getClassMethod([NSError class], NSSelectorFromString(@"isConnectedToVPN"));
        method_setImplementation(method, self.originalVPNImplementation);
        self.originalVPNImplementation = NULL;
    }
    [self initializeBranch];
    [super tearDown];
}

- (void)initializeBranch {
    [Branch resetBranchKey];
    [Branch resetInitializationGuardForTesting];
    BranchConfiguration *config = [[BranchConfiguration alloc] initWithKey:@"key_live_hcnegAumkH7Kv18M8AOHhfgiohpXq5tB"];
    [Branch initialize:config];
}

- (void)testQRCodeBeforeInitializeReportsInitError {
    [Branch resetBranchKey];
    [Branch resetInitializationGuardForTesting];

    XCTestExpectation *expectation = [self expectationWithDescription:@"QR code completion"];
    BranchQRCode *qrCode = [BranchQRCode new];
    [qrCode getQRCodeAsData:[BranchUniversalObject new]
             linkProperties:[BranchLinkProperties new]
                 completion:^(NSData * _Nullable qrCode, NSError * _Nullable error) {
        XCTAssertNil(qrCode);
        XCTAssertEqualObjects(error.domain, [NSError bncErrorDomain]);
        XCTAssertEqual(error.code, BNCInitError);
        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:5 handler:nil];
}

#pragma mark - Ad blockers

// Replaces +[NSError isConnectedToVPN] with a fixed answer until tearDown.
- (void)forceVPNConnected:(BOOL)connected {
    Method method = class_getClassMethod([NSError class], NSSelectorFromString(@"isConnectedToVPN"));
    XCTAssertTrue(method != NULL);
    IMP previous = method_setImplementation(method, imp_implementationWithBlock(^BOOL(id receiver) {
        return connected;
    }));
    if (!self.originalVPNImplementation) {
        self.originalVPNImplementation = previous;
    }
}

// Requests a QR code with link properties no other test uses, so the QR code cache cannot answer.
- (NSError *)qrCodeErrorForTransportError:(NSError *)transportError {
    gQRCodeStubError = transportError;
    [NSURLProtocol registerClass:[BranchQRCodeFailingURLProtocol class]];

    BranchLinkProperties *linkProperties = [BranchLinkProperties new];
    linkProperties.channel = [NSUUID UUID].UUIDString;

    XCTestExpectation *expectation = [self expectationWithDescription:@"QR code completion"];
    __block NSData *deliveredQRCode = nil;
    __block NSError *deliveredError = nil;
    [[BranchQRCode new] getQRCodeAsData:[BranchUniversalObject new]
                         linkProperties:linkProperties
                             completion:^(NSData * _Nullable qrCode, NSError * _Nullable error) {
        deliveredQRCode = qrCode;
        deliveredError = error;
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:10 handler:nil];

    XCTAssertNil(deliveredQRCode);
    return deliveredError;
}

- (void)testDNSAdBlockerCallsCompletion {
    NSError *cfError = [NSError errorWithDomain:(NSString *)kCFErrorDomainCFNetwork code:-1000 userInfo:nil];
    NSError *transportError = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:@{
        NSUnderlyingErrorKey: cfError,
        @"_kCFStreamErrorDomainKey": @1,
        @"_kCFStreamErrorCodeKey": @22,
    }];

    NSError *error = [self qrCodeErrorForTransportError:transportError];

    XCTAssertEqualObjects(error.domain, BNCErrorDomain);
    XCTAssertEqual(error.code, BNCDNSAdBlockerError);
    XCTAssertFalse([error.userInfo[BNCErrorIsRetryableKey] boolValue]);
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    XCTAssertEqualObjects(underlying.domain, NSURLErrorDomain);
    XCTAssertEqual(underlying.code, NSURLErrorBadURL);
}

- (void)testVPNAdBlockerCallsCompletion {
    [self forceVPNConnected:YES];
    NSError *cfError = [NSError errorWithDomain:(NSString *)kCFErrorDomainCFNetwork code:-1004 userInfo:nil];
    NSError *transportError = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:@{
        NSUnderlyingErrorKey: cfError,
        @"_kCFStreamErrorDomainKey": @1,
        @"_kCFStreamErrorCodeKey": @61,
    }];

    NSError *error = [self qrCodeErrorForTransportError:transportError];

    XCTAssertEqualObjects(error.domain, BNCErrorDomain);
    XCTAssertEqual(error.code, BNCVPNAdBlockerError);
    XCTAssertFalse([error.userInfo[BNCErrorIsRetryableKey] boolValue]);
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    XCTAssertEqualObjects(underlying.domain, NSURLErrorDomain);
    XCTAssertEqual(underlying.code, NSURLErrorCannotConnectToHost);
}

#pragma mark - Live network

- (void)testNormalQRCodeDataWithAllSettings {
    XCTestExpectation *expectation = [self expectationWithDescription:@"Fetching QR Code"];

    BranchQRCode *qrCode = [BranchQRCode new];
    qrCode.width = @(1000);
    qrCode.margin = @(1);
    qrCode.codeColor = [UIColor blueColor];
    qrCode.backgroundColor = [UIColor whiteColor];
    qrCode.centerLogo = @"https://upload.wikimedia.org/wikipedia/en/a/a9/Example.jpg";
    qrCode.imageFormat = BranchQRCodeImageFormatPNG;
    
    BranchUniversalObject *buo = [BranchUniversalObject new];
    BranchLinkProperties *lp = [BranchLinkProperties new];
    
    [qrCode getQRCodeAsData:buo linkProperties:lp completion:^(NSData * _Nonnull qrCode, NSError * _Nonnull error) {
        XCTAssertNil(error);
        XCTAssertNotNil(qrCode);
        [expectation fulfill];
    }];
    
    [self waitForExpectationsWithTimeout:10 handler:^(NSError *error) {
        if (error) {
            NSLog(@"Error Testing QR Code Cache: %@", error);
            XCTFail();
        }
    }];
}

- (void)testNormalQRCodeAsDataWithNoSettings {
    XCTestExpectation *expectation = [self expectationWithDescription:@"Fetching QR Code"];

    BranchQRCode *qrCode = [BranchQRCode new];
    
    BranchUniversalObject *buo = [BranchUniversalObject new];
    BranchLinkProperties *lp = [BranchLinkProperties new];
    
    [qrCode getQRCodeAsData:buo linkProperties:lp completion:^(NSData * _Nonnull qrCode, NSError * _Nonnull error) {
        XCTAssertNil(error);
        XCTAssertNotNil(qrCode);
        [expectation fulfill];
    }];
    
    [self waitForExpectationsWithTimeout:10 handler:^(NSError *error) {
        if (error) {
            NSLog(@"Error Testing QR Code Cache: %@", error);
            XCTFail();
        }
    }];
}

- (void)testNormalQRCodeWithInvalidLogoURL {
    XCTestExpectation *expectation = [self expectationWithDescription:@"Fetching QR Code"];

    BranchQRCode *qrCode = [BranchQRCode new];
    qrCode.centerLogo = @"https://branch.branch/notARealImageURL.jpg";
    
    BranchUniversalObject *buo = [BranchUniversalObject new];
    BranchLinkProperties *lp = [BranchLinkProperties new];
    
    [qrCode getQRCodeAsData:buo linkProperties:lp completion:^(NSData * _Nonnull qrCode, NSError * _Nonnull error) {
        XCTAssertNil(error);
        XCTAssertNotNil(qrCode);
        [expectation fulfill];
    }];
    
    [self waitForExpectationsWithTimeout:10 handler:^(NSError *error) {
        if (error) {
            NSLog(@"Error Testing QR Code Cache: %@", error);
            XCTFail();
        }
    }];
}

- (void)testNormalQRCodeAsImage {
    XCTestExpectation *expectation = [self expectationWithDescription:@"Fetching QR Code"];

    BranchQRCode *qrCode = [BranchQRCode new];
    
    BranchUniversalObject *buo = [BranchUniversalObject new];
    BranchLinkProperties *lp = [BranchLinkProperties new];
    
    [qrCode getQRCodeAsImage:buo linkProperties:lp completion:^(UIImage * _Nonnull qrCode, NSError * _Nonnull error) {
        XCTAssertNil(error);
        XCTAssertNotNil(qrCode);
        [expectation fulfill];
    }];
    
    [self waitForExpectationsWithTimeout:10 handler:^(NSError *error) {
        if (error) {
            NSLog(@"Error Testing QR Code Cache: %@", error);
            XCTFail();
        }
    }];
}

- (void)testQRCodeCache {
    XCTestExpectation *expectation = [self expectationWithDescription:@"Fetching QR Code"];
    
    BranchQRCode *myQRCode = [BranchQRCode new];
    BranchUniversalObject *buo = [BranchUniversalObject new];
    BranchLinkProperties *lp = [BranchLinkProperties new];
    
    [myQRCode getQRCodeAsData:buo linkProperties:lp completion:^(NSData * _Nonnull qrCode, NSError * _Nonnull error) {
        
        XCTAssertNil(error);
        XCTAssertNotNil(qrCode);
        
        NSMutableDictionary *parameters = [NSMutableDictionary new];
        NSMutableDictionary *settings = [NSMutableDictionary new];
        
        settings[@"image_format"] = @"PNG";
        settings[@"width"] = @(300);
        settings[@"margin"] = @(1);

        parameters[@"qr_code_settings"] = settings;
        parameters[@"data"] = [NSMutableDictionary new];
        parameters[@"branch_key"] = [Branch branchKey];
        
        
        NSData *cachedQRCode = [[BNCQRCodeCache sharedInstance] checkQRCodeCache:parameters];
        
        XCTAssertEqual(cachedQRCode, qrCode);
        [expectation fulfill];
    }];
    
    [self waitForExpectationsWithTimeout:10 handler:^(NSError *error) {
        if (error) {
            NSLog(@"Error Testing QR Code Cache: %@", error);
            XCTFail();
        }
    }];
}


@end
