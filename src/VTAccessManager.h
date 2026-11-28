#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// This describes the running signature, never the desired signing settings.
@interface VTAccessManager : NSObject
+ (instancetype)shared;
- (void)activateChecks;
- (void)prepare;
@property (nonatomic, readonly) BOOL checksRequested;
@property (nonatomic, copy, readonly) NSArray<NSString *> *applicationGroups;
@property (nonatomic, copy, readonly, nullable) NSString *groupIdentifier;
@property (nonatomic, strong, readonly, nullable) NSURL *groupURL;
@property (nonatomic, strong, readonly) NSURL *workingURL;
@property (nonatomic, readonly) BOOL entitlementsKnown;
@property (nonatomic, readonly) BOOL debugAllowed;
@property (nonatomic, copy, readonly, nullable) NSString *startupWarning;
// Fresh probe for each mutation; a writable work directory grants no system access.
- (BOOL)checkWorkingDirectory:(NSString * _Nullable * _Nullable)error;
- (BOOL)allowPrivateOperations:(NSString * _Nullable * _Nullable)error;
@end
NS_ASSUME_NONNULL_END
