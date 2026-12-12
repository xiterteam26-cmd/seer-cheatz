//
//  FMMenuUI.h
//  FMMenu
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FMMenuUI : NSObject

+ (instancetype)shared;

/// Builds the overlay window and shows the floating button.
- (void)start;

- (void)show;
- (void)hide;

@end

NS_ASSUME_NONNULL_END
