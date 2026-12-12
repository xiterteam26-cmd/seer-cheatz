//
//  FMMenuMain.mm
//  FMMenu
//
//  Entry point. Injected dylibs get their +load / constructor called before
//  UIKit is ready, so we wait for UIApplicationDidFinishLaunchingNotification
//  and then bring the overlay up on the main queue.
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

#import "FMMenuUI.h"
#import "FMPatchEngine.h"

static id gLaunchObserver = nil;

static void FMMenuBringUp(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[FMMenuUI shared] start];

        // Restore switches that were left on in the previous session.
        FMPatchEngine *engine = [FMPatchEngine shared];
        for (FMPatch *patch in engine.patches) {
            NSString *key = [@"fm.patch." stringByAppendingString:patch.ident];
            if ([[NSUserDefaults standardUserDefaults] boolForKey:key]) {
                [engine setPatch:patch enabled:YES];
            }
        }
    });
}

__attribute__((constructor))
static void FMMenuConstructor(void) {
    @autoreleasepool {
        if ([UIApplication sharedApplication] == nil) {
            // UIKit is not up yet: defer until the app finished launching.
            gLaunchObserver = [[NSNotificationCenter defaultCenter]
                addObserverForName:UIApplicationDidFinishLaunchingNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
                            // Give the engine a moment to create its own window.
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                                          (int64_t)(1.5 * NSEC_PER_SEC)),
                                           dispatch_get_main_queue(), ^{
                                FMMenuBringUp();
                            });
                        }];
        } else {
            FMMenuBringUp();
        }
    }
}
