#import "HFLog.h"
#import <UIKit/UIKit.h>

#define HF_OVERLAY_MAX_LINES 9
#define HF_OVERLAY_TAG 0x48464C47

static NSMutableArray<NSString *> *gLines;
static UILabel *gLabel;
static UIWindow *gWindow;
static BOOL gOverlayEnabled;

@interface HFLogOverlayWindow : UIWindow
@end

@implementation HFLogOverlayWindow
// Never steal touches from the app or from the floating windows.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event { return NO; }
@end

static void HFLogOverlayEnsureMain(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ HFLogOverlayEnsureMain(); });
        return;
    }
    if (gWindow && gLabel) return;

    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)s;
            break;
        }
    }
    if (!scene) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
        }
    }
    if (!scene) return;

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.numberOfLines = 0;
    label.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightMedium];
    label.textColor = [UIColor colorWithRed:0.55 green:1.0 blue:0.65 alpha:1.0];
    label.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
    label.layer.cornerRadius = 6;
    label.layer.masksToBounds = YES;
    label.userInteractionEnabled = NO;
    label.translatesAutoresizingMaskIntoConstraints = NO;

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = UIColor.clearColor;
    root.view.userInteractionEnabled = NO;
    [root.view addSubview:label];

    UILayoutGuide *safe = root.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:6],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-6],
        [label.topAnchor constraintEqualToAnchor:safe.topAnchor constant:2],
    ]];

    HFLogOverlayWindow *win = [[HFLogOverlayWindow alloc] initWithWindowScene:scene];
    win.rootViewController = root;
    win.windowLevel = UIWindowLevelAlert + 50;
    win.hidden = NO;
    win.userInteractionEnabled = NO;
    win.tag = HF_OVERLAY_TAG;
    gWindow = win;
    gLabel = label;
    if (gLines.count > 0) label.text = [gLines componentsJoinedByString:@"\n"];
}

void HFLogOverlaySetup(void) {
    gOverlayEnabled = YES;
    if ([NSThread isMainThread]) HFLogOverlayEnsureMain();
    else dispatch_async(dispatch_get_main_queue(), ^{ HFLogOverlayEnsureMain(); });
}

void HFLogOverlay(NSString *line) {
    if (line.length == 0) return;
    if (!gOverlayEnabled) return; // overlay not requested (or not yet) -- NSLog has it
    if ([NSThread isMainThread]) {
        if (!gLines) gLines = [NSMutableArray array];
        [gLines addObject:line];
        while (gLines.count > HF_OVERLAY_MAX_LINES) [gLines removeObjectAtIndex:0];
        if (gLabel) gLabel.text = [gLines componentsJoinedByString:@"\n"];
        else HFLogOverlayEnsureMain();
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ HFLogOverlay(line); });
    }
}

void HFLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[HyperFloat] %@", msg);
    HFLogOverlay(msg);
}

void HFLogV(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[HyperFloat] %@", msg);
}
