//
//  FMPatchEngine.h
//  FMMenu
//
//  Memory patcher: module base resolution, pointer chains, signature scan,
//  typed writes and optional "freeze" (continuous re-write) for values the
//  game engine keeps restoring.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, FMPatchType) {
    FMPatchTypeFloat = 0,
    FMPatchTypeInt32,
    FMPatchTypeInt64,
    FMPatchTypeInt16,
    FMPatchTypeBytes,
};

@interface FMPatch : NSObject

@property (nonatomic, copy) NSString *ident;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;

@property (nonatomic, assign) FMPatchType type;

/// Offsets used to walk the pointer chain. chain[0] is relative to the module
/// base, every following element is added after dereferencing the previous one.
@property (nonatomic, strong) NSArray<NSNumber *> *chain;

/// Optional hex signature ("48 8B ?? 05 ?? ?? ?? ??") used instead of chain[0].
@property (nonatomic, copy, nullable) NSString *signature;
@property (nonatomic, assign) long long signatureOffset;

/// Value to write when the switch is turned on.
/// NSNumber for numeric types, hex string for FMPatchTypeBytes,
/// or @"original" to leave the memory untouched.
@property (nonatomic, strong, nullable) id onValue;
/// Value to write when the switch is turned off (usually @"original").
@property (nonatomic, strong, nullable) id offValue;

/// Re-apply the on-value every tick (useful for floats the engine rewrites).
@property (nonatomic, assign) BOOL freeze;
/// Show this entry in the menu.
@property (nonatomic, assign) BOOL visible;

@property (nonatomic, assign, readonly) BOOL enabled;

@end

@interface FMPatchEngine : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, readonly) NSArray<FMPatch *> *patches;
@property (nonatomic, copy, readonly, nullable) NSString *moduleName;
@property (nonatomic, copy, readonly, nullable) NSString *loadError;
@property (nonatomic, copy, readonly) NSString *configPath;

/// Reload the JSON config (Documents/FMMenu/offsets.json first, then the
/// embedded fallback). Existing switches are reset to disabled.
- (void)reloadConfig;

- (void)setPatch:(FMPatch *)patch enabled:(BOOL)enabled;

- (uintptr_t)moduleBase;
- (uintptr_t)resolveAddressForPatch:(FMPatch *)patch;

@end

NS_ASSUME_NONNULL_END
