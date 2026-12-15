//
//  BNCDeviceInfoTests.m
//  Branch-SDK-Tests
//
//  Created by Ernest Cho on 11/21/19.
//  Copyright © 2019 Branch, Inc. All rights reserved.
//

#import <XCTest/XCTest.h>
#import "BNCDeviceInfo.h"
#import "BNCUserAgentCollector.h"
#import "BNCPreferenceHelper.h"

@interface BNCDeviceInfo (AnonIDTest)
- (void)setCachedFbSdkAnonId:(NSString *)value;
- (void)setFbSdkUtilityClassName:(NSString *)name;
@end

// Stand-in for the Meta SDK class. Uses its own name because the host app links the real FBSDKBasicUtility.
@interface BNCTestFBSDKBasicUtility : NSObject
+ (void)bnc_setTestAnonymousID:(NSString *)anonymousID;
+ (NSInteger)bnc_callCount;
+ (NSString *)anonymousID;
@end

static NSString *bnc_testFBAnonymousID = nil;
static NSInteger bnc_testFBCallCount = 0;

@implementation BNCTestFBSDKBasicUtility
+ (void)bnc_setTestAnonymousID:(NSString *)anonymousID {
    bnc_testFBAnonymousID = [anonymousID copy];
    bnc_testFBCallCount = 0;
}
+ (NSInteger)bnc_callCount {
    return bnc_testFBCallCount;
}
+ (NSString *)anonymousID {
    bnc_testFBCallCount++;
    return bnc_testFBAnonymousID;
}
@end

// Runs block with the process time zone set to name, then restores it.
// localTimeZone follows the system time zone, which honors TZ.
static void BNCRunWithSystemTimeZone(NSString *name, void (^block)(void)) {
    char *originalTZ = getenv("TZ");
    NSString *restoreTZ = originalTZ ? @(originalTZ) : nil;
    setenv("TZ", name.UTF8String, 1);
    [NSTimeZone resetSystemTimeZone];

    block();

    if (restoreTZ) {
        setenv("TZ", restoreTZ.UTF8String, 1);
    } else {
        unsetenv("TZ");
    }
    [NSTimeZone resetSystemTimeZone];
}

@interface BNCDeviceInfoTests : XCTestCase
@property (nonatomic, strong, readwrite) BNCDeviceInfo *deviceInfo;
@end

@implementation BNCDeviceInfoTests

- (void)setUp {
    [self workaroundUserAgentLazyLoad];
    [BNCPreferenceHelper sharedInstance].anonID = nil;
    self.deviceInfo = [BNCDeviceInfo new];
    [self.deviceInfo setFbSdkUtilityClassName:@"BNCTestFBSDKBasicUtility"];
}

// user agent needs to be loaded
- (void)workaroundUserAgentLazyLoad {
    __block XCTestExpectation *expectation = [self expectationWithDescription:@"setup"];
    [[BNCUserAgentCollector instance] loadUserAgentWithCompletion:^(NSString * _Nullable userAgent) {
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:5.0 handler:^(NSError * _Nullable error) { }];
}

- (void)tearDown {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:nil];
    [BNCPreferenceHelper sharedInstance].anonID = nil;
}

- (void)testHardwareId {
    XCTAssertNotNil(self.deviceInfo.hardwareId);
    
    // verify hardwareId is a valid UUID
    NSUUID *hardwareId = [[NSUUID alloc] initWithUUIDString:self.deviceInfo.hardwareId];
    XCTAssertNotNil(hardwareId);
}

- (void)testHardwareIdType {
    // without ATT, this is the IDFV. Branch servers expect it as vendor_id
    XCTAssert([self.deviceInfo.hardwareIdType isEqualToString:@"vendor_id"]);
}

- (void)testIsRealHardwareId {
    XCTAssert(self.deviceInfo.isRealHardwareId);
}

- (void)testAdvertiserId {
    // the testbed does not show the ATT prompt.
    XCTAssertNil(self.deviceInfo.advertiserId);
}

- (void)testVendorId {
    XCTAssertNotNil(self.deviceInfo.vendorId);
    
    // verify vendorId is a valid UUID
    NSUUID *vendorId = [[NSUUID alloc] initWithUUIDString:self.deviceInfo.vendorId];
    XCTAssertNotNil(vendorId);
}

- (void)testOptedInStatus {
    // the testbed does not show the ATT prompt.
    XCTAssert([self.deviceInfo.optedInStatus isEqualToString:@"not_determined"]);
}

- (void)testIsFirstOptIn {
    // the testbed does not show the ATT prompt.
    XCTAssert(self.deviceInfo.isFirstOptIn == NO);
}

- (void)testLocalIPAddress {
    NSString *address = [self.deviceInfo localIPAddress];
    XCTAssertNotNil(address);
    XCTAssert(address.length > 7);
}

- (void)testConnectionType {
    // simulator is on wifi
    XCTAssert([[self.deviceInfo connectionType] isEqualToString:@"wifi"]);
}

- (void)testBrandName {
    XCTAssert([@"Apple" isEqualToString:self.deviceInfo.brandName]);
}

- (void)testModelName_Simulator {
    // intel processor
    bool x86_64 = [@"x86_64" isEqualToString:self.deviceInfo.modelName];
    
    // apple processor
    bool arm64 = [@"arm64" isEqualToString:self.deviceInfo.modelName];
    
    XCTAssert(x86_64 || arm64);
}

- (void)testOSName {
    XCTAssertNotNil(self.deviceInfo.osName);
    XCTAssert([@"iOS" isEqualToString:self.deviceInfo.osName]);
}

- (void)testOSVersion {
    XCTAssertNotNil(self.deviceInfo.osVersion);
    XCTAssert([self.deviceInfo.osVersion isEqualToString:[UIDevice currentDevice].systemVersion]);
}

- (void)testOSBuildVersion {
    XCTAssertNotNil(self.deviceInfo.osBuildVersion);
}

- (void)testEnvironment {
    // currently not running unit tests on extensions
    XCTAssert([@"FULL_APP" isEqualToString:self.deviceInfo.environment]);
}

- (void)testCpuType_Simulator {
    // intel processors
    bool x86 = [@"7" isEqualToString:self.deviceInfo.cpuType];
    
    // apple processors
    bool arm = [@"16777228" isEqualToString:self.deviceInfo.cpuType];
    
    XCTAssert(x86 || arm);
}

- (void)testScreenWidth {
    XCTAssert(self.deviceInfo.screenWidth.intValue >= 320);
}

- (void)testScreenHeight {
    XCTAssert(self.deviceInfo.screenHeight.intValue >= 320);
}

- (void)testScreenScale {
    XCTAssert(self.deviceInfo.screenScale.intValue >= 1);
}

- (void)testLocale {
    NSString *locale = [NSLocale currentLocale].localeIdentifier;
    XCTAssertNotNil(locale);
    XCTAssert([locale isEqualToString:self.deviceInfo.locale]);
}

- (void)testTimezone {
    NSString *timezone = [NSTimeZone localTimeZone].name;
    XCTAssertNotNil(timezone);
    XCTAssertEqualObjects(timezone, self.deviceInfo.timezone);
}

- (void)testTimezoneIsExactlyWhatTheDeviceReports {
    __block NSString *timezone = nil;
    // Legacy alias of Asia/Kolkata; must not be canonicalized.
    BNCRunWithSystemTimeZone(@"Asia/Calcutta", ^{
        timezone = [BNCDeviceInfo new].timezone;
    });

    XCTAssertEqualObjects(@"Asia/Calcutta", timezone);
}

- (void)testTimezoneFollowsChangesAfterLaunch {
    NSString *otherZone = [[NSTimeZone localTimeZone].name isEqualToString:@"Asia/Seoul"] ? @"America/New_York" : @"Asia/Seoul";
    __block NSString *timezone = nil;
    // self.deviceInfo was created in setUp, before the zone changes.
    BNCRunWithSystemTimeZone(otherZone, ^{
        timezone = self.deviceInfo.timezone;
    });

    XCTAssertEqualObjects(otherZone, timezone);
}

- (void)testCountry {
    NSString *locale = [NSLocale currentLocale].localeIdentifier;
    XCTAssertNotNil(locale);
    XCTAssert([locale containsString:self.deviceInfo.country]);
}

- (void)testLanguage {
    NSString *locale = [NSLocale currentLocale].localeIdentifier;
    XCTAssertNotNil(locale);
    XCTAssert([locale containsString:self.deviceInfo.language]);
}

- (void)testUserAgentString {
    XCTAssert([self.deviceInfo.userAgentString containsString:@"AppleWebKit"]);
}

- (void)testApplicationVersion_TestBed {
    XCTAssert([@"1.1" isEqualToString:self.deviceInfo.applicationVersion]);
}

- (void)testRegisterPluginNameVersion {
    XCTAssertNil(self.deviceInfo.pluginName);
    XCTAssertNil(self.deviceInfo.pluginVersion);

    NSString *expectedName = @"react native";
    NSString *expectedVersion = @"1.0.0";
    
    [self.deviceInfo registerPluginName:expectedName version:expectedVersion];
    
    XCTAssert([expectedName isEqualToString:self.deviceInfo.pluginName]);
    XCTAssert([expectedVersion isEqualToString:self.deviceInfo.pluginVersion]);
}

- (void)testFbSdkAnonIdValid {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ1234-ABCD"];
    XCTAssertEqualObjects(@"XZ1234-ABCD", [self.deviceInfo fbSdkAnonId]);
}

- (void)testFbSdkAnonIdNil {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:nil];
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);
}

- (void)testFbSdkAnonIdEmpty {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@""];
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);
}

- (void)testFbSdkAnonIdWithoutXZPrefixIsDiscarded {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"AB1234-ABCD"];
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);

    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ"];
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);

    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"xz1234"];
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);
}

- (void)testFbSdkAnonIdValidValueIsCached {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ1234-ABCD"];
    XCTAssertEqualObjects(@"XZ1234-ABCD", [self.deviceInfo fbSdkAnonId]);
    XCTAssertEqualObjects(@"XZ1234-ABCD", [self.deviceInfo fbSdkAnonId]);
    XCTAssertEqual(1, [BNCTestFBSDKBasicUtility bnc_callCount]);
}

- (void)testFbSdkAnonIdEmptyValueIsNotCached {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@""];
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);
    XCTAssertNil([self.deviceInfo fbSdkAnonId]);
    XCTAssertEqual(2, [BNCTestFBSDKBasicUtility bnc_callCount]);

    // Re-read picks up the value once Meta returns one
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ5678-EFGH"];
    XCTAssertEqualObjects(@"XZ5678-EFGH", [self.deviceInfo fbSdkAnonId]);
}

// Each launch creates a new BNCDeviceInfo, which reads Meta's current value rather than a saved copy.
- (void)testFbSdkAnonIdIsReadFromMetaEachLaunch {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ1234-ABCD"];
    XCTAssertEqualObjects(@"XZ1234-ABCD", [self.deviceInfo fbSdkAnonId]);

    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ5678-EFGH"];
    BNCDeviceInfo *nextLaunch = [BNCDeviceInfo new];
    [nextLaunch setFbSdkUtilityClassName:@"BNCTestFBSDKBasicUtility"];
    XCTAssertEqualObjects(@"XZ5678-EFGH", [nextLaunch fbSdkAnonId]);
}

- (void)testAnonId {
    XCTAssertNotNil(self.deviceInfo.anonId);

    // verify anonId is a valid UUID
    NSUUID *anonId = [[NSUUID alloc] initWithUUIDString:self.deviceInfo.anonId];
    XCTAssertNotNil(anonId);
}

- (void)testAnonIdIsPersisted {
    XCTAssertEqualObjects(self.deviceInfo.anonId, [BNCPreferenceHelper sharedInstance].anonID);

    BNCDeviceInfo *nextLaunch = [BNCDeviceInfo new];
    XCTAssertEqualObjects(self.deviceInfo.anonId, nextLaunch.anonId);
}

- (void)testAnonIdIsRegeneratedAfterClearTrackingInformation {
    NSString *original = self.deviceInfo.anonId;
    [[BNCPreferenceHelper sharedInstance] clearTrackingInformation];

    // Same instance, no relaunch: the cleared value must not be served from memory.
    NSString *regenerated = self.deviceInfo.anonId;
    XCTAssertNotNil(regenerated);
    XCTAssertNotEqualObjects(original, regenerated);
    XCTAssertEqualObjects(regenerated, [BNCPreferenceHelper sharedInstance].anonID);

    BNCDeviceInfo *nextLaunch = [BNCDeviceInfo new];
    XCTAssertEqualObjects(regenerated, nextLaunch.anonId);
}

- (void)testAnonIdIsIndependentOfMetaAnonId {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ1234-ABCD"];
    XCTAssertEqualObjects(@"XZ1234-ABCD", [self.deviceInfo fbSdkAnonId]);
    XCTAssertNotEqualObjects(@"XZ1234-ABCD", self.deviceInfo.anonId);
    XCTAssertEqualObjects(self.deviceInfo.anonId, [BNCPreferenceHelper sharedInstance].anonID);
}

// Upgrade from an older Branch SDK that saved its own GUID in bnc_anon_id.
- (void)testUpgradeLegacyGuidIsKeptAsAnonIdButNotUsedAsMetaAnonId {
    NSString *legacyGuid = [NSUUID UUID].UUIDString;
    [BNCPreferenceHelper sharedInstance].anonID = legacyGuid;
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:nil];

    BNCDeviceInfo *nextLaunch = [BNCDeviceInfo new];
    [nextLaunch setFbSdkUtilityClassName:@"BNCTestFBSDKBasicUtility"];
    XCTAssertEqualObjects(legacyGuid, nextLaunch.anonId);
    XCTAssertNil([nextLaunch fbSdkAnonId]);
}

- (void)testUpgradeLegacyGuidIsKeptWhenMetaValueIsAvailable {
    NSString *legacyGuid = [NSUUID UUID].UUIDString;
    [BNCPreferenceHelper sharedInstance].anonID = legacyGuid;
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:@"XZ1234-ABCD"];

    BNCDeviceInfo *nextLaunch = [BNCDeviceInfo new];
    [nextLaunch setFbSdkUtilityClassName:@"BNCTestFBSDKBasicUtility"];
    XCTAssertEqualObjects(legacyGuid, nextLaunch.anonId);
    XCTAssertEqualObjects(@"XZ1234-ABCD", [nextLaunch fbSdkAnonId]);
}

@end
