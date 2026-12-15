//
//  BNCRequestFactoryTests.m
//  Branch-SDK-Tests
//
//  Created by Ernest Cho on 8/21/23.
//  Copyright © 2023 Branch, Inc. All rights reserved.
//

#import <XCTest/XCTest.h>
#import <objc/runtime.h>
#import "BNCRequestFactory.h"
#import "BranchConstants.h"
#import "BNCEncodingUtils.h"
#import "BNCPreferenceHelper.h"
#import "BNCDeviceInfo.h"
#import "Branch.h"

// Test stand-in for the Meta SDK, defined in BNCDeviceInfoTests.m
@interface BNCTestFBSDKBasicUtility : NSObject
+ (void)bnc_setTestAnonymousID:(NSString *)anonymousID;
@end

// BNCRequestFactory uses the BNCDeviceInfo singleton, which caches the anon id in memory. Tests reset it
// and point it at the stand-in, then restore the real Meta class name.
@interface BNCDeviceInfo (AnonIDTest)
- (void)setCachedFbSdkAnonId:(NSString *)value;
- (void)setFbSdkUtilityClassName:(NSString *)name;
@end

static NSString * const BNCTestFBSDKAnonID = @"XZ00000000-0000-0000-0000-000000000000";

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

@interface BNCRequestFactoryTests : XCTestCase
@property (nonatomic, copy, readwrite) NSString *requestUUID;
@property (nonatomic, copy, readwrite) NSNumber *requestCreationTimeStamp;
@end

@implementation BNCRequestFactoryTests

- (void)setUp {
    _requestUUID = [[NSUUID UUID ] UUIDString];
    _requestCreationTimeStamp = BNCWireFormatFromDate([NSDate date]);
    [[BNCDeviceInfo getInstance] setFbSdkUtilityClassName:@"BNCTestFBSDKBasicUtility"];
    [[BNCDeviceInfo getInstance] setCachedFbSdkAnonId:nil];
}

- (void)tearDown {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:nil];
    [[BNCDeviceInfo getInstance] setFbSdkUtilityClassName:@"FBSDKBasicUtility"];
    [[BNCDeviceInfo getInstance] setCachedFbSdkAnonId:nil];
}

- (void)testInitWithBranchKeyNil {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:nil UUID:_requestUUID TimeStamp:_requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertNotNil(json);
    
    // key is omitted when nil
    XCTAssertNil([json objectForKey:@"branch_key"]);
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testInitWithBranchKeyEmpty {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertNotNil(json);
    
    // empty string is allowed
    XCTAssertTrue([@"" isEqualToString:[json objectForKey:@"branch_key"]]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testInitWithBranchKey {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertNotNil(json);
    XCTAssertTrue([@"key_abcd" isEqualToString:[json objectForKey:@"branch_key"]]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForInstall {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertNotNil(json);
    
    XCTAssertTrue([@"key_abcd" isEqualToString:[json objectForKey:@"branch_key"]]);
    XCTAssertNotNil([json objectForKey:@"sdk"]);
    XCTAssertTrue([@"Apple" isEqualToString:[json objectForKey:@"brand"]]);
    XCTAssertNotNil([json objectForKey:@"ios_vendor_id"]);
    
    // not present on installs
    XCTAssertNil([json objectForKey:@"randomized_bundle_token"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForOpen {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForOpenWithURLString:@"https://branch.io"];
    XCTAssertNotNil(json);
    
    XCTAssertTrue([@"key_abcd" isEqualToString:[json objectForKey:@"branch_key"]]);
    XCTAssertNotNil([json objectForKey:@"sdk"]);
    XCTAssertTrue([@"Apple" isEqualToString:[json objectForKey:@"brand"]]);
    XCTAssertNotNil([json objectForKey:@"ios_vendor_id"]);
    
    // Present only on opens. Assumes test runs after the host app completes an install.
    // This is not a reliable assumption on test runners
    //XCTAssertNotNil([json objectForKey:@"randomized_bundle_token"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForEvent {
    NSDictionary *event = @{@"name": @"ADD_TO_CART"};
    
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:[event mutableCopy]];
    XCTAssertNotNil(json);
    
    XCTAssertTrue([@"ADD_TO_CART" isEqualToString:[json objectForKey:@"name"]]);
    
    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertNotNil(userData);
    XCTAssertNotNil([userData objectForKey:@"idfv"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForEventWithContentItem {
    NSDictionary *event = @{
        @"name": @"ADD_TO_CART",
        @"content_items": @[
            @{
                @"$og_title": @"TestTitle",
                @"$quantity": @(2),
                @"$product_name": @"TestProduct",
                @"$price": @(10)
            }
        ]
    };
    
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:[event mutableCopy]];
    XCTAssertNotNil(json);
    
    XCTAssertTrue([@"ADD_TO_CART" isEqualToString:[json objectForKey:@"name"]]);
    
    NSDictionary *contentItems = [json objectForKey:@"content_items"];
    XCTAssertNotNil(contentItems);
    XCTAssertTrue(contentItems.count == 1);

    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertNotNil(userData);
    XCTAssertNotNil([userData objectForKey:@"idfv"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForEventWithTwoContentItem {
    NSDictionary *event = @{
        @"name": @"ADD_TO_CART",
        @"content_items": @[
            @{
                @"$og_title": @"TestTitle1",
                @"$quantity": @(2),
                @"$product_name": @"TestProduct1",
                @"$price": @(10)
            },
            @{
                @"$og_title": @"TestTitle2",
                @"$quantity": @(3),
                @"$product_name": @"TestProduct2",
                @"$price": @(20)
            }
        ]
    };
    
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:[event mutableCopy]];
    XCTAssertNotNil(json);
    
    XCTAssertTrue([@"ADD_TO_CART" isEqualToString:[json objectForKey:@"name"]]);
    
    NSDictionary *contentItems = [json objectForKey:@"content_items"];
    XCTAssertNotNil(contentItems);
    XCTAssertTrue(contentItems.count == 2);
    
    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertNotNil(userData);
    XCTAssertNotNil([userData objectForKey:@"idfv"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForEventEmpty {
    NSDictionary *event = @{};
    
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:[event mutableCopy]];
    XCTAssertNotNil(json);
    
    XCTAssertNil([json objectForKey:@"name"]);
    
    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertNotNil(userData);
    XCTAssertNotNil([userData objectForKey:@"idfv"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForEventNil {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:nil];
    XCTAssertNotNil(json);
    
    XCTAssertNil([json objectForKey:@"name"]);
    
    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertNotNil(userData);
    XCTAssertNotNil([userData objectForKey:@"idfv"]);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}


- (void)testDataForShortURL {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForShortURLWithLinkDataDictionary:@{}.mutableCopy isSpotlightRequest:NO];
    XCTAssertNotNil(json);
    
    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testDataForLATD {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForLATDWithDataDictionary:@{}.mutableCopy];
    XCTAssertNotNil(json);

    XCTAssertTrue(self.requestCreationTimeStamp  == [json objectForKey:BRANCH_REQUEST_KEY_REQUEST_CREATION_TIME_STAMP]);
    XCTAssertTrue([self.requestUUID isEqualToString:[json objectForKey:BRANCH_REQUEST_KEY_REQUEST_UUID]]);
}

- (void)testFbSdkAnonIdOnInstall {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:BNCTestFBSDKAnonID];
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertEqualObjects(BNCTestFBSDKAnonID, json[BRANCH_REQUEST_KEY_ANON_ID]);
}

- (void)testFbSdkAnonIdOnOpen {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:BNCTestFBSDKAnonID];
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForOpenWithURLString:@"https://branch.io"];
    XCTAssertEqualObjects(BNCTestFBSDKAnonID, json[BRANCH_REQUEST_KEY_ANON_ID]);
}

- (void)testFbSdkAnonIdOnEvent {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:BNCTestFBSDKAnonID];
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:[NSMutableDictionary new]];
    XCTAssertEqualObjects(BNCTestFBSDKAnonID, json[@"user_data"][BRANCH_REQUEST_KEY_ANON_ID]);
}

- (void)testFbSdkAnonIdOmittedForAttributionLevelNone {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:BNCTestFBSDKAnonID];
    BNCPreferenceHelper *preferenceHelper = [BNCPreferenceHelper sharedInstance];
    NSString *savedLevel = preferenceHelper.attributionLevel;
    preferenceHelper.attributionLevel = BranchAttributionLevelNone;

    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *installJSON = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertNil(installJSON[BRANCH_REQUEST_KEY_ANON_ID]);
    NSDictionary *eventJSON = [factory dataForEventWithEventDictionary:[NSMutableDictionary new]];
    XCTAssertNil(eventJSON[@"user_data"][BRANCH_REQUEST_KEY_ANON_ID]);

    preferenceHelper.attributionLevel = savedLevel;
}

- (void)testCustomVendorIdOnInstallOpenAndEvent {
    NSString *expected = [BNCDeviceInfo getInstance].anonId;
    XCTAssertNotNil(expected);

    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    XCTAssertEqualObjects(expected, [factory dataForInstallWithURLString:@"https://branch.io"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);
    XCTAssertEqualObjects(expected, [factory dataForOpenWithURLString:@"https://branch.io"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);
    XCTAssertEqualObjects(expected, [factory dataForEventWithEventDictionary:[NSMutableDictionary new]][@"user_data"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);
}

- (void)testCustomVendorIdIsNotTheMetaAnonId {
    [BNCTestFBSDKBasicUtility bnc_setTestAnonymousID:BNCTestFBSDKAnonID];
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];
    XCTAssertEqualObjects(BNCTestFBSDKAnonID, json[BRANCH_REQUEST_KEY_ANON_ID]);
    XCTAssertEqualObjects([BNCDeviceInfo getInstance].anonId, json[BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);
}

// Matches pre-3.15 anon_id behavior: no attribution-level gate while tracking is enabled.
- (void)testCustomVendorIdIncludedForEveryTrackingAttributionLevel {
    NSString *expected = [BNCDeviceInfo getInstance].anonId;
    BNCPreferenceHelper *preferenceHelper = [BNCPreferenceHelper sharedInstance];
    NSString *savedLevel = preferenceHelper.attributionLevel;

    for (BranchAttributionLevel level in @[BranchAttributionLevelFull, BranchAttributionLevelReduced, BranchAttributionLevelMinimal]) {
        preferenceHelper.attributionLevel = level;
        BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
        XCTAssertEqualObjects(expected, [factory dataForInstallWithURLString:@"https://branch.io"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID], @"%@", level);
        XCTAssertEqualObjects(expected, [factory dataForEventWithEventDictionary:[NSMutableDictionary new]][@"user_data"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID], @"%@", level);
    }

    preferenceHelper.attributionLevel = savedLevel;
}

// setConsumerProtectionAttributionLevel:None sets attributionLevel to None and trackingDisabled to YES.
- (void)testCustomVendorIdOmittedWhenAttributionLevelNoneDisablesTracking {
    BNCPreferenceHelper *preferenceHelper = [BNCPreferenceHelper sharedInstance];
    NSString *savedLevel = preferenceHelper.attributionLevel;
    XCTAssertNotNil([BNCDeviceInfo getInstance].anonId);

    preferenceHelper.attributionLevel = BranchAttributionLevelNone;
    preferenceHelper.trackingDisabled = YES;

    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    XCTAssertNil([factory dataForInstallWithURLString:@"https://branch.io"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);
    XCTAssertNil([factory dataForOpenWithURLString:@"https://branch.io"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);
    XCTAssertNil([factory dataForEventWithEventDictionary:[NSMutableDictionary new]][@"user_data"][BRANCH_REQUEST_KEY_CUSTOM_VENDOR_ID]);

    // Disabling tracking cleared the stored ID, and building requests must not regenerate it.
    XCTAssertNil(preferenceHelper.anonID);

    preferenceHelper.trackingDisabled = NO;
    preferenceHelper.attributionLevel = savedLevel;
}

- (void)testDataForInstallIncludesTimezone {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForInstallWithURLString:@"https://branch.io"];

    XCTAssertEqualObjects([NSTimeZone localTimeZone].name, [json objectForKey:@"timezone"]);
}

- (void)testDataForOpenIncludesTimezone {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForOpenWithURLString:@"https://branch.io"];

    XCTAssertEqualObjects([NSTimeZone localTimeZone].name, [json objectForKey:@"timezone"]);
}

- (void)testDataForEventIncludesTimezoneInUserData {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForEventWithEventDictionary:[@{@"name": @"ADD_TO_CART"} mutableCopy]];

    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertEqualObjects([NSTimeZone localTimeZone].name, [userData objectForKey:@"timezone"]);
}

- (void)testDataForShortURLIncludesTimezone {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForShortURLWithLinkDataDictionary:@{}.mutableCopy isSpotlightRequest:NO];

    XCTAssertEqualObjects([NSTimeZone localTimeZone].name, [json objectForKey:@"timezone"]);
}

- (void)testDataForLATDIncludesTimezoneInUserData {
    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *json = [factory dataForLATDWithDataDictionary:@{}.mutableCopy];

    NSDictionary *userData = [json objectForKey:@"user_data"];
    XCTAssertEqualObjects([NSTimeZone localTimeZone].name, [userData objectForKey:@"timezone"]);
}

- (void)testRequestsUseTimezoneAtRequestTime {
    [BNCDeviceInfo getInstance]; // Loaded before the zone changes, as at app launch.
    NSString *otherZone = [[NSTimeZone localTimeZone].name isEqualToString:@"Asia/Seoul"] ? @"America/New_York" : @"Asia/Seoul";

    __block NSDictionary *install = nil;
    __block NSDictionary *event = nil;
    BNCRunWithSystemTimeZone(otherZone, ^{
        BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
        install = [factory dataForInstallWithURLString:@"https://branch.io"];
        event = [factory dataForEventWithEventDictionary:[@{@"name": @"ADD_TO_CART"} mutableCopy]];
    });

    XCTAssertEqualObjects(otherZone, [install objectForKey:@"timezone"]);
    XCTAssertEqualObjects(otherZone, [[event objectForKey:@"user_data"] objectForKey:@"timezone"]);
}

- (void)testTimezoneOmittedWhenDeviceReportsNone {
    // Stub the getter to return nil, as if the device reported no name.
    Method getter = class_getInstanceMethod([BNCDeviceInfo class], @selector(timezone));
    IMP stub = imp_implementationWithBlock(^NSString *(id deviceInfo) { return nil; });
    IMP original = method_setImplementation(getter, stub);

    BNCRequestFactory *factory = [[BNCRequestFactory alloc] initWithBranchKey:@"key_abcd" UUID:self.requestUUID TimeStamp:self.requestCreationTimeStamp];
    NSDictionary *install = [factory dataForInstallWithURLString:@"https://branch.io"];
    NSDictionary *event = [factory dataForEventWithEventDictionary:[@{@"name": @"ADD_TO_CART"} mutableCopy]];
    method_setImplementation(getter, original);
    imp_removeBlock(stub);

    XCTAssertNil([install objectForKey:@"timezone"]);
    XCTAssertNotNil([install objectForKey:@"locale"]);
    XCTAssertNil([[event objectForKey:@"user_data"] objectForKey:@"timezone"]);
    XCTAssertNotNil([[event objectForKey:@"user_data"] objectForKey:@"locale"]);
}

@end
