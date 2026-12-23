#import "SOLPosterBoard.h"
#import "SOLClockOverlay.h"
#import "SOLPrefs.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdarg.h>
#include <math.h>

extern "C" int notify_post(const char *name);

BOOL SOLIsPosterBoardProcess(void) {
    static BOOL result = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
        result = [bundle isEqualToString:@"com.apple.PosterBoard"];
    });
    return result;
}

// In SpringBoard this resolves PosterBoard's own tmp directory (via
// LSApplicationProxy); in PosterBoard it is simply NSTemporaryDirectory().
NSString *SOLPosterBoardTemporaryDirectory(void) {
    static NSString *directory = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (SOLIsPosterBoardProcess()) {
            directory = NSTemporaryDirectory();
            return;
        }
        Class proxyClass = objc_getClass("LSApplicationProxy");
        if (!proxyClass) return;
        SEL proxySel = sel_registerName("applicationProxyForIdentifier:");
        id proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)proxyClass, proxySel, @"com.apple.PosterBoard");
        if (!proxy) return;
        SEL urlSel = sel_registerName("dataContainerURL");
        if (![proxy respondsToSelector:urlSel]) return;
        NSURL *url = ((id (*)(id, SEL))objc_msgSend)(proxy, urlSel);
        if (![url isKindOfClass:NSURL.class]) return;
        directory = [[url path] stringByAppendingPathComponent:@"tmp"];
    });
    return directory;
}

static NSString *SOLPosterLogPath(void) {
    static NSString *path = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"solar_poster.log"];
    });
    return path;
}

void SOLPosterLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!message) return;
    NSString *path = SOLPosterLogPath();
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        [fm createFileAtPath:path contents:nil attributes:nil];
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) return;
    @try {
        [handle seekToEndOfFile];
        NSData *data = [[message stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [handle writeData:data];
    } @catch (__unused NSException *e) {
    }
    [handle closeFile];
}

static id SOLObjectIvar(id object, const char *name) {
    if (!object) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    if (!ivar) {
        ivar = class_getInstanceVariable([object class], name);
    }
    if (!ivar) return nil;
    return object_getIvar(object, ivar);
}

#pragma mark - Full-screen look previews (PosterBoard editor)

static BOOL SOLIsStockClockPreviewView(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name isEqualToString:@"CSProminentTimeView"] ||
           [name isEqualToString:@"CSProminentSubtitleDateView"] ||
           [name isEqualToString:@"CSProminentSubtitleView"] ||
           [name isEqualToString:@"CSProminentTextElementView"] ||
           [name isEqualToString:@"CSProminentLabeledElementView"] ||
           [name isEqualToString:@"CSProminentSubtitleComplicationView"] ||
           [name isEqualToString:@"BSUIVibrancyShadowView"];
}

static void SOLHideStockClockPreviewViews(UIView *root) {
    for (UIView *subview in [root.subviews copy]) {
        if (SOLIsStockClockPreviewView(subview)) {
            if (!subview.hidden) subview.hidden = YES;
            if (subview.alpha != 0.0) subview.alpha = 0.0;
        } else {
            SOLHideStockClockPreviewViews(subview);
        }
    }
}

static const void *kSOLPreviewOverlayKey = &kSOLPreviewOverlayKey;

void SOLPosterBoardHandleDisplayView(UIView *view) {
    if (!SOLIsPosterBoardProcess() || !view) return;
    if (![NSThread isMainThread]) return;

    SOLPrefs *prefs = [SOLPrefs shared];
    [prefs reload];

    SOLClockOverlayView *overlay = objc_getAssociatedObject(view, kSOLPreviewOverlayKey);
    if (!overlay) {
        // This display view is one full-screen look preview in the gallery.
        // Mirror the real lock-screen overlay inside it; it scales/scrolls with
        // the page automatically because it is a normal subview.
        overlay = [[SOLClockOverlayView alloc] initWithPrefs:prefs];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        overlay.frame = view.bounds;
        overlay.userInteractionEnabled = NO;
        objc_setAssociatedObject(view, kSOLPreviewOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view addSubview:overlay];
    } else {
        if (!CGRectEqualToRect(overlay.frame, view.bounds) && CGAffineTransformIsIdentity(overlay.transform)) {
            overlay.frame = view.bounds;
        }
        if (overlay.superview != view) {
            [view addSubview:overlay];
        }
    }
    [overlay setVisible:YES];
    SOLHideStockClockPreviewViews(view);
    if (overlay.superview == view && view.subviews.lastObject != overlay) {
        [view bringSubviewToFront:overlay];
    }

    // Tell SpringBoard that this preview is now ready, so it can hide its own
    // lock-screen clock without the clock vanishing during the opening animation.
    if (view.window != nil) {
        static CFAbsoluteTime lastReadyPost = 0;
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - lastReadyPost > 0.25) {
            lastReadyPost = now;
            notify_post("com.local.solar.previewready");
        }
    }
}

#pragma mark - Add New Wallpaper gallery cards

static const void *kSOLGalleryClockKey = &kSOLGalleryClockKey;

// Apple's Add New Wallpaper cards use a static "9:41 AM, Tuesday, January 9"
// sample instead of the real clock. Use the same demo time for Solar's overlay.
static NSDate *SOLGalleryPreviewDate(void) {
    static NSDate *date = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSDateComponents *components = [[NSDateComponents alloc] init];
        components.year = 2024;
        components.month = 1;
        components.day = 9;
        components.hour = 9;
        components.minute = 41;
        components.second = 0;
        NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = [NSTimeZone localTimeZone];
        date = [calendar dateFromComponents:components];
    });
    return date;
}

static void SOLPosterBoardDetachGalleryClock(UIView *previewView) {
    SOLClockOverlayView *overlay = objc_getAssociatedObject(previewView, kSOLGalleryClockKey);
    if (!overlay) return;
    [overlay setVisible:NO];
    overlay.hidden = YES;
    [overlay removeFromSuperview];
}

static void SOLPosterBoardAttachGalleryClock(UIView *previewView) {
    if (!SOLIsPosterBoardProcess() || !previewView || ![NSThread isMainThread]) return;

    CGRect bounds = previewView.bounds;
    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;
    // Only full-phone cards have the same geometry as the lock screen overlay
    // (390 x 844). Circular quick-action thumbnails reuse this view class, so
    // detach any overlay left over from an earlier full-card reuse.
    BOOL qualifies = width >= 80.0 && height >= 160.0 && fabs(width / height - (390.0 / 844.0)) <= 0.06;
    if (!qualifies) {
        SOLPosterBoardDetachGalleryClock(previewView);
        return;
    }

    // The system complication snapshots would overlap Solar's own widget row.
    UIView *complicationView = SOLObjectIvar(previewView, "_posterPreviewComplicationContentView");
    if ([complicationView isKindOfClass:UIView.class] && !complicationView.hidden) {
        complicationView.hidden = YES;
    }

    SOLClockOverlayView *overlay = objc_getAssociatedObject(previewView, kSOLGalleryClockKey);
    if (!overlay) {
        SOLPrefs *prefs = [SOLPrefs shared];
        [prefs reload];
        overlay = [[SOLClockOverlayView alloc] initWithPrefs:prefs];
        overlay.userInteractionEnabled = NO;
        overlay.autoresizingMask = UIViewAutoresizingNone;
        [overlay sol_setFixedPreviewDate:SOLGalleryPreviewDate()];
        [overlay sol_setFixedPreviewWeatherText:@"Current Temperature: 73°F"];
        objc_setAssociatedObject(previewView, kSOLGalleryClockKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [previewView addSubview:overlay];
    } else if (overlay.hidden) {
        overlay.hidden = NO;
    }

    CGFloat scale = width / 390.0;
    overlay.transform = CGAffineTransformIdentity;
    overlay.bounds = CGRectMake(0.0, 0.0, 390.0, 844.0);
    overlay.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    overlay.transform = CGAffineTransformMakeScale(scale, scale);
    if (overlay.superview != previewView) {
        [previewView addSubview:overlay];
    }
    if (previewView.subviews.lastObject != overlay) {
        [previewView bringSubviewToFront:overlay];
    }
    [overlay setVisible:YES];
}

#pragma mark - Hooks

@interface PBFPosterSnapshotDefinition : NSObject
- (BOOL)includesHeaderElements;
- (NSString *)uniqueIdentifier;
@end

%hook PBFPosterSnapshotDefinition

- (BOOL)includesHeaderElements {
    BOOL original = %orig;
    if (original && SOLIsPosterBoardProcess()) {
        NSString *identifier = [self uniqueIdentifier];
        // Gallery card snapshots otherwise bake the stock clock/date into the
        // image. Re-render them headerless so Solar's live clock can sit on top.
        if ([identifier isEqualToString:@"SNAPSHOT_GALLERY"] ||
            [identifier isEqualToString:@"SNAPSHOT_GALLERY_WITH_COMPLICATIONS"]) {
            return NO;
        }
    }
    return original;
}

%end

@interface PBFPosterGalleryPreviewView : UIView
@end

%hook PBFPosterGalleryPreviewView

- (void)layoutSubviews {
    %orig;
    SOLPosterBoardAttachGalleryClock(self);
}

- (void)prepareForReuse {
    SOLPosterBoardDetachGalleryClock(self);
    %orig;
}

%end
