#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "SOLPrefs.h"
#import "SOLClockOverlay.h"
#import "SOLPosterBoard.h"

@interface SBFLockScreenDateViewController : UIViewController
- (void)sol_setupOverlay;
- (void)sol_updateOverlay;
@end

@interface CSProminentDisplayView : UIView
@end

@interface SBUIProudLockIconView : UIView
@end

@interface PBUIPosterWallpaperRemoteViewController : UIViewController
- (UIColor *)averageColorForVariant:(long long)variant;
@end

@interface CSPosterSwitcherViewController : UIViewController
- (void)loadView;
- (void)viewDidAppear:(BOOL)animated;
- (void)viewDidDisappear:(BOOL)animated;
@end

static const void *kSOLOverlayKey = &kSOLOverlayKey;
static int gSOLPreviewReadyObserver = 0;
static int gSOLPreviewBeginObserver = 0;
static int gSOLSpringBoardHiddenObserver = 0;

extern "C" int notify_post(const char *name);

static void SOLPreviewReadyCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (SOLIsPosterBoardProcess()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Hide the SpringBoard clock first, then release PosterBoard's preview.
        SOLSetPosterPreviewReady(YES);
        notify_post("com.local.solar.springboardhidden");
    });
}

static void SOLPreviewBeginCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!SOLIsPosterBoardProcess()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Hide our previews while SpringBoard still shows its overlay, then
        // acknowledge promptly so SpringBoard hides and releases us again. This
        // handshake must not depend on a later layout pass: already-laid-out
        // PosterBoard scenes (e.g. switching to a Widget look) may not relayout.
        SOLSetPosterHandoffHidden(YES);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            notify_post("com.local.solar.previewready");
        });
    });
}

static void SOLSpringBoardHiddenCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!SOLIsPosterBoardProcess()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        SOLSetPosterHandoffHidden(NO);
    });
}

static BOOL SOLIsStockClockLeafView(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name isEqualToString:@"CSProminentTimeView"] ||
           [name isEqualToString:@"CSProminentSubtitleDateView"] ||
           [name isEqualToString:@"CSProminentSubtitleView"] ||
           [name isEqualToString:@"CSProminentTextElementView"] ||
           [name isEqualToString:@"CSProminentLabeledElementView"] ||
           [name isEqualToString:@"CSProminentSubtitleComplicationView"] ||
           [name isEqualToString:@"BSUIVibrancyShadowView"];
}

// Hide only the stock clock/date leaves. Never hide or remove
// CSProminentDisplayView, CSProminentEmptyElementView, or the complication host:
// native lock-screen widgets live inside CSProminentDisplayView.
static void SOLHideStockClockLeavesInView(UIView *view) {
    for (UIView *subview in [view.subviews copy]) {
        if (SOLIsStockClockLeafView(subview)) {
            if (!subview.hidden) subview.hidden = YES;
            if (subview.alpha != 0.0) subview.alpha = 0.0;
        } else {
            SOLHideStockClockLeavesInView(subview);
        }
    }
}

// Called just after the poster switcher dismisses: the system may have attached
// a fresh stock clock while editing was allowed, and it will not necessarily
// move to a window again. Hide its leaves so Solar's overlay is the only clock.
static void SOLHideStockLockViewsAfterEditing(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            SOLHideStockClockLeavesInView(window);
        }
    });
}

%hook SBFLockScreenDateViewController

- (void)viewDidLoad {
    %orig;
    [self sol_setupOverlay];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    SOLPrefs *prefs = [SOLPrefs shared];
    [prefs reload];
    SOLClockOverlayView *overlay = objc_getAssociatedObject(self, kSOLOverlayKey);
    if (!overlay) {
        [self sol_setupOverlay];
        overlay = objc_getAssociatedObject(self, kSOLOverlayKey);
    } else {
        [overlay applyPrefs:prefs];
    }
    [overlay setVisible:YES];
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SOLClockOverlayView *overlay = objc_getAssociatedObject(self, kSOLOverlayKey);
    [overlay setVisible:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    // Do NOT stop ticking here: an interactive swipe-up fires viewWillDisappear
    // as soon as the drag starts, while the lock screen (and clock) is still on
    // screen. If the swipe is cancelled the view never re-appears, so stopping
    // here would freeze the clock. Stop only once the view is really gone.
    %orig;
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    SOLClockOverlayView *overlay = objc_getAssociatedObject(self, kSOLOverlayKey);
    [overlay setVisible:NO];
}

- (void)viewDidLayoutSubviews {
    %orig;
    [self sol_updateOverlay];
}

%new
- (void)sol_setupOverlay {
    if (SOLIsPosterBoardProcess()) return;
    if (objc_getAssociatedObject(self, kSOLOverlayKey)) return;

    SOLPrefs *prefs = [SOLPrefs shared];
    [prefs reload];

    SOLClockOverlayView *overlay = [[SOLClockOverlayView alloc] initWithPrefs:prefs];
    overlay.hidesWhileChargingUI = YES;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.frame = self.view.bounds;
    objc_setAssociatedObject(self, kSOLOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self.view addSubview:overlay];
    [self sol_updateOverlay];
}

%new
- (void)sol_updateOverlay {
    SOLClockOverlayView *overlay = objc_getAssociatedObject(self, kSOLOverlayKey);
    if (!overlay) return;

    if (overlay.superview != self.view) {
        [self.view addSubview:overlay];
    }
    if (!CGRectEqualToRect(overlay.frame, self.view.bounds)) {
        overlay.frame = self.view.bounds;
    }
    [self.view bringSubviewToFront:overlay];

    for (UIView *subview in self.view.subviews) {
        if (subview == overlay) continue;
        SOLHideStockClockLeavesInView(subview);
    }
}

%end

%hook CSProminentDisplayView
- (void)didMoveToWindow {
    %orig;
    if (SOLIsPosterBoardProcess()) {
        // PosterBoard renders the lock-screen gallery/editor preview. Keep its
        // display view alive so we can mirror Solar's clock inside it.
        SOLPosterBoardHandleDisplayView(self);
        return;
    }
    // Keep the display view alive on the real lock screen too: it hosts the
    // native widget/complication rows. Hide only the stock clock/date leaves.
    SOLHideStockClockLeavesInView(self);
}

- (void)layoutSubviews {
    %orig;
    if (SOLIsPosterBoardProcess()) {
        SOLPosterBoardHandleDisplayView(self);
    } else {
        SOLHideStockClockLeavesInView(self);
    }
}
%end

%hook SBUIProudLockIconView
- (void)didMoveToWindow {
    if (SOLIsPosterBoardProcess() || SOLIsLockScreenEditing()) {
        %orig;
        return;
    }
    [self removeFromSuperview];
}
%end

// The lock screen fades its stock clock/date/widgets via these element alphas.
// Mirror the alpha on Solar's overlay from inside the same animation block so
// the fade timing matches the widgets/status bar exactly.
%hook CSProminentDisplayViewController

- (void)setContentAlpha:(CGFloat)alpha forElements:(NSUInteger)elements {
    %orig;
    if (!SOLIsPosterBoardProcess() && (elements & 0x1)) {
        SOLSetSystemClockAlpha(alpha);
    }
}

%end

// Track the temporary lock-screen charging UI (battery/charging modal) so Solar
// can hide only while it is visible and return once it finishes, even while the
// charger is still connected.
static NSUInteger gSOLChargingTransitionSeq = 0;

static void SOLNoteChargingTransition(BOOL visible) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SOLNoteChargingTransition(visible);
        });
        return;
    }
    NSUInteger seq = ++gSOLChargingTransitionSeq;
    if (visible) {
        SOLSetChargingUIVisible(YES);
    } else {
        // Fallback in case no charging view controller completion runs.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gSOLChargingTransitionSeq == seq) {
                SOLSetChargingUIVisible(NO);
            }
        });
    }
}

%hook CSCoverSheetViewController

- (void)_transitionChargingViewToVisible:(BOOL)visible suppressedByPack:(BOOL)pack showBattery:(BOOL)battery animated:(BOOL)animated {
    %orig;
    // On unplug SpringBoard calls this with visible=YES, showBattery=NO to
    // drive its battery-less transition; no charging UI covers the clock then,
    // so only hide when the battery/charging UI is actually requested.
    if (visible) {
        if (battery) SOLNoteChargingTransition(YES);
    } else {
        SOLNoteChargingTransition(NO);
    }
}

%end

%hook CSChargingViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SOLNoteChargingTransition(YES);
}

- (void)performDismissalAnimationWithCompletionHandler:(void (^)(void))completion {
    void (^wrapped)(void) = ^{
        if (completion) completion();
        if ([NSThread isMainThread]) {
            gSOLChargingTransitionSeq++;
            SOLSetChargingUIVisible(NO);
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                gSOLChargingTransitionSeq++;
                SOLSetChargingUIVisible(NO);
            });
        }
    };
    %orig(wrapped);
}

%end

%hook SBLockScreenBatteryChargingViewController

- (void)presentWithAnimation:(BOOL)animation {
    %orig;
    SOLNoteChargingTransition(YES);
}

- (void)prepareForDismissalWithAnimation:(BOOL)animation {
    %orig;
    SOLNoteChargingTransition(NO);
}

%end

%hook CSPosterSwitcherViewController

- (void)loadView {
    if (SOLIsPosterBoardProcess()) { %orig; return; }
    // Refresh mirror prefs before PosterBoard loads its preview scene.
    [[SOLPrefs shared] reload];
    // loadView fires just before PosterKit's preview clock views enter the
    // window, so mark editing early enough that they are not stripped away.
    // Keep Solar visible until PosterBoard reports its preview is ready.
    notify_post("com.local.solar.previewbegin");
    SOLSetPosterPreviewReady(NO);
    SOLSetLockScreenEditing(YES);
    %orig;
}

- (void)viewDidAppear:(BOOL)animated {
    if (SOLIsPosterBoardProcess()) { %orig; return; }
    SOLSetLockScreenEditing(YES);
    %orig;
}

- (void)viewDidDisappear:(BOOL)animated {
    if (SOLIsPosterBoardProcess()) { %orig; return; }
    %orig;
    SOLSetLockScreenEditing(NO);
    SOLSetPosterPreviewReady(NO);
    SOLHideStockLockViewsAfterEditing();
}

%end

%hook PBUIPosterWallpaperRemoteViewController
- (UIColor *)averageColorForVariant:(long long)variant {
    if (SOLIsPosterBoardProcess()) return %orig(variant);
    UIColor *color = %orig(0);
    if ([color isKindOfClass:UIColor.class]) {
        SOLPrefs *prefs = [SOLPrefs shared];
        prefs.wallpaperColor = color;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"SOLWallpaperColorChanged" object:nil];
        });
    }
    return color;
}
%end

%ctor {
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    if (SOLIsPosterBoardProcess()) {
        CFNotificationCenterAddObserver(center,
                                        &gSOLPreviewBeginObserver,
                                        SOLPreviewBeginCallback,
                                        CFSTR("com.local.solar.previewbegin"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(center,
                                        &gSOLSpringBoardHiddenObserver,
                                        SOLSpringBoardHiddenCallback,
                                        CFSTR("com.local.solar.springboardhidden"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    } else {
        CFNotificationCenterAddObserver(center,
                                        &gSOLPreviewReadyObserver,
                                        SOLPreviewReadyCallback,
                                        CFSTR("com.local.solar.previewready"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}
