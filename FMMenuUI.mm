//
//  FMMenuUI.mm
//  FMMenu
//
//  Floating in-game overlay: draggable button + switch panel.
//  Touches outside the widget are passed straight through to the game.
//

#import "FMMenuUI.h"
#import "FMPatchEngine.h"

#import <objc/runtime.h>

#pragma mark - branding

//  Menu name shown in the header + the label on the floating button.
//  Rebrand by editing just these two lines.
static NSString *const kFMMenuName = @"SEER CHEATz";
static NSString *const kFMMenuFab  = @"SC";

#pragma mark - pass-through root view

@interface FMPassThroughView : UIView
@end

@implementation FMPassThroughView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    // Touches that land on the (transparent) root go to the app below.
    return (hit == self) ? nil : hit;
}

@end

#pragma mark - menu controller

@interface FMMenuUI ()
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIView *fab;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) NSMutableArray<UIView *> *rows;
@property (nonatomic, assign) BOOL expanded;
@end

@implementation FMMenuUI

+ (instancetype)shared {
    static FMMenuUI *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[FMMenuUI alloc] init]; });
    return shared;
}

#pragma mark window setup

- (UIWindow *)makeWindow {
    UIWindow *win = nil;

    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive &&
                scene.activationState != UISceneActivationStateForegroundInactive) continue;
            win = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
            break;
        }
    }
    if (!win) {
        win = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    win.frame = [UIScreen mainScreen].bounds;
    win.windowLevel = UIWindowLevelAlert + 10;
    win.backgroundColor = [UIColor clearColor];
    win.rootViewController = [[UIViewController alloc] init];
    win.rootViewController.view = [[FMPassThroughView alloc] initWithFrame:win.bounds];
    win.hidden = NO;
    return win;
}

- (void)start {
    if (self.window) {
        [self show];
        return;
    }
    self.window = [self makeWindow];
    [self buildFab];
    self.expanded = NO;
}

- (void)show {
    self.window.hidden = NO;
}

- (void)hide {
    self.window.hidden = YES;
}

#pragma mark floating button

- (void)buildFab {
    CGFloat side = 56.0;
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat x = screen.size.width - side - 12.0;
    CGFloat y = screen.size.height * 0.42;

    UIButton *fab = [UIButton buttonWithType:UIButtonTypeCustom];
    fab.frame = CGRectMake(x, y, side, side);
    fab.backgroundColor = [UIColor colorWithRed:0.95 green:0.24 blue:0.24 alpha:0.92];
    fab.layer.cornerRadius = side / 2.0;
    fab.layer.borderWidth = 1.5;
    fab.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    fab.layer.shadowColor = [UIColor blackColor].CGColor;
    fab.layer.shadowOpacity = 0.45;
    fab.layer.shadowRadius = 6.0;
    fab.layer.shadowOffset = CGSizeMake(0, 2);
    [fab setTitle:kFMMenuFab forState:UIControlStateNormal];
    fab.titleLabel.font = [UIFont boldSystemFontOfSize:19.0];
    [fab setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [fab addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                        action:@selector(handlePan:)];
    [fab addGestureRecognizer:pan];

    self.fab = fab;
    [self.window.rootViewController.view addSubview:fab];

    // Restore last position.
    CGFloat savedX = [[NSUserDefaults standardUserDefaults] doubleForKey:@"fm.fab.x"];
    CGFloat savedY = [[NSUserDefaults standardUserDefaults] doubleForKey:@"fm.fab.y"];
    if (savedX > 0 && savedY > 0) {
        fab.center = CGPointMake(savedX, savedY);
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.fab.superview];
    CGPoint center = CGPointMake(self.fab.center.x + translation.x,
                                 self.fab.center.y + translation.y);
    [pan setTranslation:CGPointZero inView:self.fab.superview];

    CGRect bounds = self.fab.superview.bounds;
    CGFloat halfW = self.fab.bounds.size.width / 2.0;
    CGFloat halfH = self.fab.bounds.size.height / 2.0;
    center.x = MAX(halfW + 4.0, MIN(bounds.size.width - halfW - 4.0, center.x));
    center.y = MAX(halfH + 40.0, MIN(bounds.size.height - halfH - 40.0, center.y));
    self.fab.center = center;

    if (pan.state == UIGestureRecognizerStateEnded) {
        [[NSUserDefaults standardUserDefaults] setDouble:center.x forKey:@"fm.fab.x"];
        [[NSUserDefaults standardUserDefaults] setDouble:center.y forKey:@"fm.fab.y"];
        [self positionPanel];
    }
}

#pragma mark panel

- (void)togglePanel {
    if (self.expanded) {
        [self collapsePanel];
    } else {
        [self expandPanel];
    }
}

- (void)collapsePanel {
    self.expanded = NO;
    [UIView animateWithDuration:0.18 animations:^{
        self.panel.alpha = 0.0;
        self.panel.transform = CGAffineTransformMakeScale(0.85, 0.85);
    } completion:^(BOOL finished) {
        [self.panel removeFromSuperview];
        self.panel = nil;
        self.scroll = nil;
    }];
}

- (void)expandPanel {
    if (!self.panel) {
        [self buildPanel];
    }
    self.expanded = YES;
    self.panel.alpha = 0.0;
    self.panel.transform = CGAffineTransformMakeScale(0.85, 0.85);
    [UIView animateWithDuration:0.18 animations:^{
        self.panel.alpha = 1.0;
        self.panel.transform = CGAffineTransformIdentity;
    }];
}

- (void)buildPanel {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat width = MIN(320.0, screen.size.width - 32.0);
    CGFloat height = MIN(screen.size.height * 0.62, 520.0);

    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    panel.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.96];
    panel.layer.cornerRadius = 16.0;
    panel.layer.borderWidth = 1.0;
    panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    panel.layer.masksToBounds = YES;

    // Header
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 52.0)];
    header.backgroundColor = [UIColor colorWithRed:0.95 green:0.24 blue:0.24 alpha:0.16];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, width - 90, 20)];
    title.text = kFMMenuName;
    title.font = [UIFont boldSystemFontOfSize:16.0];
    title.textColor = [UIColor whiteColor];

    FMPatchEngine *engine = [FMPatchEngine shared];
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 28, width - 90, 16)];
    sub.text = [NSString stringWithFormat:@"base 0x%llX  ·  %lu patches",
                (unsigned long long)[engine moduleBase],
                (unsigned long)engine.patches.count];
    sub.font = [UIFont monospacedSystemFontOfSize:10.0 weight:UIFontWeightRegular];
    sub.textColor = [UIColor colorWithWhite:1.0 alpha:0.55];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(width - 44, 10, 34, 34);
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    [close setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.75] forState:UIControlStateNormal];
    [close addTarget:self action:@selector(collapsePanel) forControlEvents:UIControlEventTouchUpInside];

    UIButton *reload = [UIButton buttonWithType:UIButtonTypeSystem];
    reload.frame = CGRectMake(width - 84, 10, 34, 34);
    [reload setTitle:@"⟳" forState:UIControlStateNormal];
    reload.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightSemibold];
    [reload setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.75] forState:UIControlStateNormal];
    [reload addTarget:self action:@selector(reloadConfig) forControlEvents:UIControlEventTouchUpInside];

    [header addSubview:title];
    [header addSubview:sub];
    [header addSubview:close];
    [header addSubview:reload];
    [panel addSubview:header];

    // Scroll list
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 52, width, height - 52)];
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = YES;

    NSArray<FMPatch *> *visiblePatches = [engine.patches filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(FMPatch *p, NSDictionary *bindings) {
            return p.visible;
        }]];

    CGFloat y = 4.0;
    if (visiblePatches.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(16, 20, width - 32, 60)];
        empty.numberOfLines = 0;
        empty.text = @"No patches in offsets.json.\nDrop one into Documents/FMMenu/ and tap ⟳";
        empty.font = [UIFont systemFontOfSize:12.0];
        empty.textColor = [UIColor colorWithWhite:1.0 alpha:0.5];
        [scroll addSubview:empty];
        y += 70.0;
    }

    for (FMPatch *patch in visiblePatches) {
        UIView *row = [self rowForPatch:patch width:width];
        row.frame = CGRectMake(0, y, width, 56.0);
        [scroll addSubview:row];
        y += 56.0;
    }

    scroll.contentSize = CGSizeMake(width, y + 8.0);
    [panel addSubview:scroll];

    self.panel = panel;
    self.scroll = scroll;
    [self.window.rootViewController.view addSubview:panel];
    [self positionPanel];
}

- (UIView *)rowForPatch:(FMPatch *)patch width:(CGFloat)width {
    UIView *row = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 56.0)];

    UIView *separator = [[UIView alloc] initWithFrame:CGRectMake(16, 55.5, width - 32, 0.5)];
    separator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
    [row addSubview:separator];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 11, width - 90, 18)];
    title.text = patch.title;
    title.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    title.textColor = [UIColor whiteColor];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 30, width - 90, 14)];
    sub.text = patch.subtitle;
    sub.font = [UIFont systemFontOfSize:10.5];
    sub.textColor = [UIColor colorWithWhite:1.0 alpha:0.45];

    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectMake(width - 66, 13, 51, 31)];
    toggle.onTintColor = [UIColor colorWithRed:0.95 green:0.24 blue:0.24 alpha:1.0];
    toggle.transform = CGAffineTransformMakeScale(0.85, 0.85);
    toggle.on = [[NSUserDefaults standardUserDefaults]
                 boolForKey:[@"fm.patch." stringByAppendingString:patch.ident]];
    [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    objc_setAssociatedObject(toggle, "fm.patch", patch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [row addSubview:title];
    [row addSubview:sub];
    [row addSubview:toggle];
    return row;
}

- (void)toggleChanged:(UISwitch *)sender {
    FMPatch *patch = objc_getAssociatedObject(sender, "fm.patch");
    if (!patch) return;
    [[FMPatchEngine shared] setPatch:patch enabled:sender.isOn];
}

- (void)reloadConfig {
    [[FMPatchEngine shared] reloadConfig];
    [self.panel removeFromSuperview];
    self.panel = nil;
    self.scroll = nil;
    [self expandPanel];
}

- (void)positionPanel {
    if (!self.panel) return;
    CGRect bounds = self.window.rootViewController.view.bounds;
    CGPoint fabCenter = self.fab.center;

    CGFloat width = self.panel.bounds.size.width;
    CGFloat height = self.panel.bounds.size.height;

    CGFloat x = fabCenter.x - width - 14.0;
    if (x < 8.0) x = fabCenter.x + 14.0;
    if (x + width > bounds.size.width - 8.0) x = bounds.size.width - width - 8.0;
    if (x < 8.0) x = 8.0;

    CGFloat y = fabCenter.y - height / 2.0;
    if (y < 44.0) y = 44.0;
    if (y + height > bounds.size.height - 24.0) y = bounds.size.height - height - 24.0;

    self.panel.frame = CGRectMake(x, y, width, height);
}

@end
