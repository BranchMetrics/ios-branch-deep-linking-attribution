/**
 @file          NSError+Branch.h
 @package       Branch-SDK
 @brief         Branch errors.

 @author        Qinwei Gong
 @date          November 2014
 @copyright     Copyright © 2014 Branch. All rights reserved.
*/

#if __has_feature(modules)
@import Foundation;
#else
#import <Foundation/Foundation.h>
#endif

#import "Branch.h"

NS_ASSUME_NONNULL_BEGIN

@interface NSError (Branch)

+ (NSString *)bncErrorDomain;

+ (NSError *) branchErrorWithCode:(BNCErrorCode)errorCode;
+ (NSError *) branchErrorWithCode:(BNCErrorCode)errorCode error:(NSError *_Nullable)error;
+ (NSError *) branchErrorWithCode:(BNCErrorCode)errorCode localizedMessage:(NSString *_Nullable)message;

// Returns YES if a failure with the given Branch error code is transient and worth retrying.
+ (BOOL)branchErrorIsRetryableForCode:(BNCErrorCode)errorCode;

// Returns a copy of the error with BNCErrorIsRetryableKey set in its userInfo. Non-Branch errors
// (e.g. raw network NSErrors delivered to a callback) are treated as retryable, since the SDK only
// surfaces them after its own HTTP retries are exhausted. Passing nil returns nil.
+ (nullable NSError *)branchErrorByAnnotatingRetryable:(nullable NSError *)error;

// Checks if an NSError looks like a DNS blocking error
+ (BOOL)branchDNSBlockingError:(NSError *)error;

// Checks if an NSError looks like a VPN blocking error
+ (BOOL)branchVPNBlockingError:(NSError *)error;

@end

NS_ASSUME_NONNULL_END

void BNCForceNSErrorCategoryToLoad(void) __attribute__((constructor));
