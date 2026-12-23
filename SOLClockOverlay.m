#import "SOLClockOverlay.h"
#import "SOLPrefs.h"
#import "SOLPosterBoard.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

NSString *const SOLPosterEditingChangedNotification = @"SOLPosterEditingChanged";
NSString *const SOLChargingUIVisibilityChangedNotification = @"SOLChargingUIVisibilityChanged";
NSString *const SOLSystemClockAlphaChangedNotification = @"SOLSystemClockAlphaChanged";

static BOOL gSOLLockScreenEditing = NO;
static BOOL gSOLPosterPreviewReady = NO;
static BOOL gSOLPosterHandoffHidden = YES;
static BOOL gSOLChargingUIVisible = NO;
static CGFloat gSOLSystemClockAlpha = 1.0;

static void SOLNotifyPosterStateChanged(void) {
    void (^notify)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:SOLPosterEditingChangedNotification object:nil];
    };
    if ([NSThread isMainThread]) {
        notify();
    } else {
        dispatch_async(dispatch_get_main_queue(), notify);
    }
}

BOOL SOLIsLockScreenEditing(void) {
    return gSOLLockScreenEditing;
}

void SOLSetLockScreenEditing(BOOL editing) {
    if (gSOLLockScreenEditing == editing) return;
    gSOLLockScreenEditing = editing;
    SOLNotifyPosterStateChanged();
}

BOOL SOLIsPosterPreviewReady(void) {
    return gSOLPosterPreviewReady;
}

void SOLSetPosterPreviewReady(BOOL ready) {
    if (gSOLPosterPreviewReady == ready) return;
    gSOLPosterPreviewReady = ready;
    SOLNotifyPosterStateChanged();
}

BOOL SOLIsPosterHandoffHidden(void) {
    return gSOLPosterHandoffHidden;
}

void SOLSetPosterHandoffHidden(BOOL hidden) {
    if (gSOLPosterHandoffHidden == hidden) return;
    gSOLPosterHandoffHidden = hidden;
    SOLNotifyPosterStateChanged();
}

BOOL SOLIsChargingUIVisible(void) {
    return gSOLChargingUIVisible;
}

void SOLSetChargingUIVisible(BOOL visible) {
    if (gSOLChargingUIVisible == visible) return;
    gSOLChargingUIVisible = visible;
    void (^notify)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:SOLChargingUIVisibilityChangedNotification object:nil];
    };
    if ([NSThread isMainThread]) {
        notify();
    } else {
        dispatch_async(dispatch_get_main_queue(), notify);
    }
}

void SOLSetSystemClockAlpha(CGFloat alpha) {
    if (alpha < 0.0) alpha = 0.0;
    if (alpha > 1.0) alpha = 1.0;
    if (gSOLSystemClockAlpha == alpha) return;
    gSOLSystemClockAlpha = alpha;
    void (^notify)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:SOLSystemClockAlphaChangedNotification object:nil];
    };
    if ([NSThread isMainThread]) {
        notify();
    } else {
        dispatch_async(dispatch_get_main_queue(), notify);
    }
}

static BOOL SOLScreenIsOn(void) {
    Class cls = objc_getClass("SBBacklightController");
    if (!cls) return YES;
    SEL sharedSel = sel_registerName("sharedInstanceIfExists");
    id controller = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
    if (!controller) {
        controller = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("sharedInstance"));
    }
    if (controller && [controller respondsToSelector:sel_registerName("screenIsOn")]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(controller, sel_registerName("screenIsOn"));
    }
    return YES;
}

@interface SOLClockOverlayView (SOLPrivate)
- (void)sol_screenStateChanged;
- (void)sol_prefsChanged;
@end

static void SOLPrefsChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!observer) return;
    SOLClockOverlayView *view = (__bridge SOLClockOverlayView *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [view sol_prefsChanged];
    });
}

static void SOLBlankedScreenCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!observer) return;
    SOLClockOverlayView *view = (__bridge SOLClockOverlayView *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [view setNeedsLayout];
        [view sol_screenStateChanged];
    });
}

static void SOLRegisterFontsIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *dir = @"/var/mobile/.Lunar/Fonts";
        NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *file in files) {
            NSString *ext = file.pathExtension.lowercaseString;
            if (!([ext isEqualToString:@"ttf"] || [ext isEqualToString:@"otf"] || [ext isEqualToString:@"ttc"])) continue;
            NSURL *url = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:file]];
            CFErrorRef error = NULL;
            CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &error);
            if (error) CFRelease(error);
        }
    });
}

static UIFont *SOLRoundedFont(CGFloat size, UIFontWeight weight) {
    UIFont *base = [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return descriptor ? [UIFont fontWithDescriptor:descriptor size:size] : base;
}

static UIFont *SOLMonospacedDigits(UIFont *font) {
    UIFontDescriptor *descriptor = font.fontDescriptor;
    NSDictionary *feature = @{
        UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType),
        UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)
    };
    UIFontDescriptor *mono = [descriptor fontDescriptorByAddingAttributes:@{
        UIFontDescriptorFeatureSettingsAttribute: @[feature]
    }];
    return mono ? [UIFont fontWithDescriptor:mono size:font.pointSize] : font;
}

static NSString *SOLResolveCustomFontName(NSString *name) {
    if (name.length == 0 || [name isEqualToString:@"None"]) return nil;
    static NSMutableDictionary<NSString *, NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *cached = cache[name];
    if (cached) return cached.length ? cached : nil;

    NSString *dir = @"/var/mobile/.Lunar/Fonts";
    NSString *path = [dir stringByAppendingPathComponent:name];
    NSString *resolved = nil;
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
        NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        if (data.length > 0) {
            CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
            CGFontRef font = provider ? CGFontCreateWithDataProvider(provider) : NULL;
            if (font) {
                CFErrorRef error = NULL;
                if (CTFontManagerRegisterGraphicsFont(font, &error)) {
                    CFStringRef ps = CGFontCopyPostScriptName(font);
                    if (ps) {
                        resolved = [(__bridge NSString *)ps copy];
                        CFRelease(ps);
                    }
                }
                if (error) CFRelease(error);
                CGFontRelease(font);
            }
            if (provider) CGDataProviderRelease(provider);
        }
    }
    if (!resolved) {
        SOLRegisterFontsIfNeeded();
        resolved = name;
    }
    cache[name] = resolved ?: @"";
    return resolved;
}

static UIFont *SOLFont(SOLPrefs *prefs, CGFloat size, UIFontWeight weight) {
    if (prefs.enableCustomFonts) {
        NSString *name = SOLResolveCustomFontName(prefs.customFontName);
        if (name) {
            UIFont *custom = [UIFont fontWithName:name size:size];
            if (custom) return custom;
        }
    }
    return SOLRoundedFont(size, weight);
}

static UIColor *SOLAdjustedWallpaperColor(UIColor *color) {
    if (!color) return nil;
    CGFloat h = 0.0, s = 0.0, b = 0.0, a = 0.0;
    if (![color getHue:&h saturation:&s brightness:&b alpha:&a]) return nil;
    b = MIN(1.0, MAX(0.0, b + 0.6));
    return [UIColor colorWithHue:h saturation:s brightness:b alpha:1.0];
}

static NSString *SOLTemperatureUnitLetter(void) {
    static NSString *unit = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMeasurementFormatter *formatter = [[NSMeasurementFormatter alloc] init];
        NSMeasurement<NSUnitTemperature *> *measurement = [[NSMeasurement alloc] initWithDoubleValue:37.0 unit:[NSUnitTemperature celsius]];
        NSString *s = [formatter stringFromMeasurement:measurement];
        if ([s rangeOfString:@"F"].location != NSNotFound) unit = @"F";
        else if ([s rangeOfString:@"C"].location != NSNotFound) unit = @"C";
        else unit = @"K";
    });
    return unit;
}

static NSString *SOLStringForSelector(id object, const char *selectorName) {
    if (!object) return nil;
    SEL sel = sel_registerName(selectorName);
    if (![object respondsToSelector:sel]) return nil;
    id result = ((id (*)(id, SEL))objc_msgSend)(object, sel);
    return [result isKindOfClass:NSString.class] ? result : nil;
}

static id SOLObjectForSelector(id object, const char *selectorName) {
    if (!object) return nil;
    SEL sel = sel_registerName(selectorName);
    if (![object respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, sel);
}

static BOOL SOLDateFormatHasSubMinuteTokens(NSString *format) {
    BOOL quoted = NO;
    for (NSUInteger i = 0; i < format.length; i++) {
        unichar c = [format characterAtIndex:i];
        if (c == '\'') { quoted = !quoted; continue; }
        if (quoted) continue;
        if (c == 's' || c == 'S') return YES;
    }
    return NO;
}

// Insert ".mmm" after the seconds field (and before a trailing AM/PM marker).
static NSString *SOLTimeByInsertingMilliseconds(NSString *base, NSInteger ms) {
    if (base.length == 0) return base;
    if (ms < 0) ms = 0;
    if (ms > 999) ms = 999;
    NSString *fraction = [NSString stringWithFormat:@".%03ld", (long)ms];
    NSRange lastSpace = [base rangeOfString:@" " options:NSBackwardsSearch];
    if (lastSpace.location != NSNotFound) {
        return [NSString stringWithFormat:@"%@%@%@", [base substringToIndex:lastSpace.location], fraction, [base substringFromIndex:lastSpace.location]];
    }
    return [base stringByAppendingString:fraction];
}

@interface SOLClockOverlayView () {
    SOLPrefs *_prefs;
    UILabel *_dateLabel;
    UILabel *_timeLabel;
    UILabel *_widgetLabel;
    UIImageView *_widgetIconView;
    NSDateFormatter *_dateFormatter;
    NSDateFormatter *_timeFormatter;
    NSTimer *_timer;
    CADisplayLink *_displayLink;
    NSString *_baseTimeText;
    NSString *_lastDateText;
    NSString *_lastTimeText;
    NSString *_lastWidgetText;
    BOOL _visible;
    BOOL _screenOn;
    BOOL _running;
    BOOL _batteryMonitoringConfigured;
    id _weatherWidget;
    NSTimeInterval _lastWeatherRefresh;
    NSInteger _lastDateMinute;
    NSInteger _lastTimeSecond;
    BOOL _dateHasSubMinuteTokens;
    BOOL _millisecondMode;
    BOOL _useFixedPreviewDate;
    NSDate *_fixedPreviewDate;
    NSString *_fixedPreviewWeatherText;
    NSString *_lastWidgetIconKey;
    BOOL _hidesWhileChargingUI;
}
- (void)sol_screenStateChanged;
- (void)sol_setWidgetIcon:(UIImage *)image key:(NSString *)key;
- (void)sol_posterEditingChanged:(NSNotification *)notification;
- (void)sol_chargingUIChanged:(NSNotification *)notification;
- (void)sol_systemClockAlphaChanged:(NSNotification *)notification;
- (void)sol_updateHidden;
- (void)sol_updateChargingVisibility;
- (BOOL)sol_refreshTimeForDate:(NSDate *)now;
- (void)sol_refreshDateForDate:(NSDate *)now;
- (void)sol_displayLinkFired:(CADisplayLink *)link;
@end

// CADisplayLink retains its target. Going through a weak proxy avoids a
// display-link -> view retain cycle (the same class of bug the old Lunar had).
@interface SOLDisplayLinkProxy : NSObject
@property (nonatomic, weak) SOLClockOverlayView *target;
- (void)tick:(CADisplayLink *)link;
@end

@implementation SOLDisplayLinkProxy
- (void)tick:(CADisplayLink *)link {
    SOLClockOverlayView *target = self.target;
    if (!target) {
        [link invalidate];
        return;
    }
    [target sol_displayLinkFired:link];
}
@end

@implementation SOLClockOverlayView

- (instancetype)initWithPrefs:(SOLPrefs *)prefs {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;

    _prefs = prefs;
    _visible = NO;
    _screenOn = SOLScreenIsOn();
    _lastDateMinute = NSIntegerMin;
    _lastTimeSecond = NSIntegerMin;
    self.backgroundColor = [UIColor clearColor];
    self.opaque = NO;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = NO;

    _dateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _dateLabel.numberOfLines = 1;
    _dateLabel.lineBreakMode = NSLineBreakByClipping;
    [self addSubview:_dateLabel];

    _timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _timeLabel.numberOfLines = 1;
    _timeLabel.lineBreakMode = NSLineBreakByClipping;
    [self addSubview:_timeLabel];

    _widgetLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _widgetLabel.numberOfLines = 1;
    _widgetLabel.textAlignment = NSTextAlignmentCenter;
    _widgetLabel.textAlignment = NSTextAlignmentLeft;
    [self addSubview:_widgetLabel];

    _widgetIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _widgetIconView.contentMode = UIViewContentModeScaleAspectFit;
    _widgetIconView.hidden = YES;
    [self addSubview:_widgetIconView];

    _dateFormatter = [[NSDateFormatter alloc] init];
    _dateFormatter.locale = [NSLocale currentLocale];

    _timeFormatter = [[NSDateFormatter alloc] init];
    _timeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(sol_batteryChanged:) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(sol_batteryChanged:) name:UIDeviceBatteryStateDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(sol_timeChanged:) name:NSSystemClockDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(sol_timeChanged:) name:NSSystemTimeZoneDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(sol_timeChanged:) name:UIApplicationSignificantTimeChangeNotification object:nil];
    [center addObserver:self selector:@selector(sol_wallpaperColorChanged:) name:@"SOLWallpaperColorChanged" object:nil];
    [center addObserver:self selector:@selector(sol_powerStateChanged:) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(sol_posterEditingChanged:) name:SOLPosterEditingChangedNotification object:nil];
    [center addObserver:self selector:@selector(sol_chargingUIChanged:) name:SOLChargingUIVisibilityChangedNotification object:nil];
    [center addObserver:self selector:@selector(sol_systemClockAlphaChanged:) name:SOLSystemClockAlphaChangedNotification object:nil];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    SOLBlankedScreenCallback,
                                    CFSTR("com.apple.springboard.hasBlankedScreen"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    if (SOLIsPosterBoardProcess()) {
        // PosterBoard reads SpringBoard's mirror snapshot of the prefs. That
        // snapshot is announced with "prefsready" as soon as it has been
        // written, so the gallery preview reloads the fresh settings at once.
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        SOLPrefsChangedCallback,
                                        CFSTR("com.local.solar.prefsready"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    } else {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        SOLPrefsChangedCallback,
                                        CFSTR("com.local.solar.prefschanged"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }

    if (SOLIsPosterBoardProcess()) {
        self.hidden = SOLIsPosterHandoffHidden();
    } else {
        self.hidden = SOLIsLockScreenEditing() && SOLIsPosterPreviewReady();
    }
    [self applyPrefs:prefs];
    return self;
}

- (void)dealloc {
    _running = NO;
    [_timer invalidate];
    _timer = nil;
    [_displayLink invalidate];
    _displayLink = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)self,
                                       CFSTR("com.apple.springboard.hasBlankedScreen"),
                                       NULL);
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)self,
                                       CFSTR("com.local.solar.prefschanged"),
                                       NULL);
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)self,
                                       CFSTR("com.local.solar.prefsready"),
                                       NULL);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateTickingState];
}

- (void)setVisible:(BOOL)visible {
    if (_visible == visible) return;
    _visible = visible;
    [self updateTickingState];
}

- (void)updateTickingState {
    // Alpha mirrors the stock clock/widgets: 0 while the charging UI has faded
    // the lock-screen clock out, 1 otherwise. Do not gate ticking on the
    // charging transition flag alone: plugging in on the home screen can emit
    // that transition without ever showing a charging UI, and opening the lock
    // screen then must tick immediately.
    BOOL shouldRun = _visible && _screenOn && self.window != nil && !self.hidden && self.alpha > 0.001;
    if (shouldRun == _running) return;
    _running = shouldRun;
    if (shouldRun) {
        // Always show the exact current time before the first timer fire.
        [self refresh];
        [self refreshWidget];
        [self scheduleNextTick];
    } else {
        [_timer invalidate];
        _timer = nil;
        [_displayLink invalidate];
        _displayLink = nil;
    }
}

- (void)sol_prefsChanged {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self sol_prefsChanged];
        });
        return;
    }
    SOLPrefs *prefs = [SOLPrefs shared];
    [prefs reload];
    [self applyPrefs:prefs];
}

- (void)sol_wallpaperColorChanged:(NSNotification *)notification {
    [self applyPrefs:_prefs];
}

- (void)sol_updateHidden {
    BOOL hide;
    if (SOLIsPosterBoardProcess()) {
        // PosterBoard's preview stays hidden until SpringBoard confirms its own
        // overlay is hidden, so the two clocks never stack (which would briefly
        // double the alpha and make everything look whiter).
        hide = SOLIsPosterHandoffHidden();
    } else {
        // SpringBoard: hide immediately only while the switcher preview owns
        // the screen. The temporary charging UI uses an alpha fade instead.
        hide = SOLIsLockScreenEditing() && SOLIsPosterPreviewReady();
    }
    if (self.hidden != hide) self.hidden = hide;
    [self sol_updateChargingVisibility];
    [self updateTickingState];
}

- (void)sol_updateChargingVisibility {
    if (!SOLIsPosterBoardProcess() && _hidesWhileChargingUI) {
        // Mirror the alpha SpringBoard applies to the stock clock/widgets.
        // Updating from the system's setContentAlpha:forElements: hook means
        // the change happens inside the same UIView animation block, so the
        // duration and curve match the widgets exactly.
        if (self.alpha != gSOLSystemClockAlpha) self.alpha = gSOLSystemClockAlpha;
    } else {
        if (self.alpha != 1.0) self.alpha = 1.0;
    }
    [self updateTickingState];
}

- (void)sol_systemClockAlphaChanged:(NSNotification *)notification {
    if (SOLIsPosterBoardProcess() || !_hidesWhileChargingUI) return;
    if (self.alpha != gSOLSystemClockAlpha) self.alpha = gSOLSystemClockAlpha;
    [self updateTickingState];
}

- (void)sol_posterEditingChanged:(NSNotification *)notification {
    // Keep Solar visible through the switcher's opening animation. Once the
    // PosterBoard gallery preview reports that it has installed its own Solar
    // overlay, hide the SpringBoard clock so the two never overlap. If the
    // gallery closes without a preview, Solar simply stays visible.
    [self sol_updateHidden];
}

- (void)sol_chargingUIChanged:(NSNotification *)notification {
    [self sol_updateHidden];
}

- (void)setHidesWhileChargingUI:(BOOL)hidesWhileChargingUI {
    if (_hidesWhileChargingUI == hidesWhileChargingUI) return;
    _hidesWhileChargingUI = hidesWhileChargingUI;
    [self sol_updateHidden];
}

- (void)sol_powerStateChanged:(NSNotification *)notification {
    if (_running) [self scheduleNextTick];
}

- (void)sol_screenStateChanged {
    _screenOn = SOLScreenIsOn();
    [self updateTickingState];
    // When falling back from blanked to on, force-refresh even if state looked unchanged.
    if (_running) {
        [self refresh];
        [self refreshWidget];
        [self scheduleNextTick];
    }
}

- (void)sol_timeChanged:(NSNotification *)notification {
    [self refresh];
    if (_running) [self scheduleNextTick];
}

- (void)sol_batteryChanged:(NSNotification *)notification {
    [self refreshWidget];
}

- (void)applyPrefs:(SOLPrefs *)prefs {
    _prefs = prefs;

    UIFont *timeFont = SOLMonospacedDigits(SOLFont(prefs, prefs.timeSize, UIFontWeightBold));
    _timeLabel.font = timeFont;
    _timeLabel.textColor = [prefs.clockColor colorWithAlphaComponent:prefs.timeOpacity];
    _timeLabel.textAlignment = prefs.textAlignment;

    UIColor *baseDateColor = prefs.dateColor;
    if (prefs.enableWallColors) {
        UIColor *wallColor = SOLAdjustedWallpaperColor(prefs.wallpaperColor);
        if (wallColor) baseDateColor = wallColor;
    }
    UIColor *rowColor = [baseDateColor colorWithAlphaComponent:prefs.dateOpacity];

    _dateLabel.font = SOLFont(prefs, prefs.dateSize, UIFontWeightSemibold);
    _dateLabel.textColor = rowColor;
    _dateLabel.textAlignment = prefs.textAlignment;

    _widgetLabel.font = SOLRoundedFont(18.0, UIFontWeightSemibold);
    _widgetLabel.textColor = rowColor;

    _dateFormatter.dateFormat = prefs.dateFormat.length ? prefs.dateFormat : @"MMMM d, EEEE";
    _dateHasSubMinuteTokens = SOLDateFormatHasSubMinuteTokens(_dateFormatter.dateFormat);
    _lastDateMinute = NSIntegerMin;
    _lastDateText = nil;
    _lastWidgetText = nil;
    _lastWidgetIconKey = nil;

    BOOL fixedPreview = _useFixedPreviewDate && _fixedPreviewDate != nil;
    BOOL fixedMilliseconds = fixedPreview && prefs.showMilliseconds && prefs.showSeconds;
    _millisecondMode = !fixedPreview && prefs.showMilliseconds && prefs.showSeconds;
    _lastTimeSecond = NSIntegerMin;
    _baseTimeText = nil;
    // The extra fraction digits make the line longer; only in millisecond mode
    // let UIKit shrink it to fit the available width.
    BOOL needsShrink = _millisecondMode || fixedMilliseconds;
    _timeLabel.adjustsFontSizeToFitWidth = needsShrink;
    _timeLabel.minimumScaleFactor = needsShrink ? 0.5 : 1.0;
    _timeLabel.baselineAdjustment = UIBaselineAdjustmentAlignCenters;

    if (fixedPreview) {
        // Gallery thumbnail cards use Apple's classic static preview time (9:41 AM)
        // and mirror the user's seconds/milliseconds formatting at .000.
        if (prefs.showMilliseconds && prefs.showSeconds) {
            _timeFormatter.dateFormat = prefs.showAMPM ? @"h:mm:ss.SSS a" : @"HH:mm:ss.SSS";
        } else if (prefs.showSeconds) {
            _timeFormatter.dateFormat = prefs.showAMPM ? @"h:mm:ss a" : @"HH:mm:ss";
        } else {
            _timeFormatter.dateFormat = prefs.showAMPM ? @"h:mm a" : @"HH:mm";
        }
    } else if (_millisecondMode) {
        // Fractional digits are computed per frame; the formatter only runs
        // once per wall-clock second to build the h:mm:ss base string.
        _timeFormatter.dateFormat = prefs.showAMPM ? @"h:mm:ss a" : @"HH:mm:ss";
    } else if (prefs.showSeconds) {
        _timeFormatter.dateFormat = prefs.showAMPM ? @"h:mm:ss a" : @"HH:mm:ss";
    } else {
        _timeFormatter.dateFormat = prefs.showAMPM ? @"h:mm a" : @"HH:mm";
    }

    NSString *widget = prefs.widget ?: @"battery";
    BOOL supported = [widget isEqualToString:@"battery"] || [widget isEqualToString:@"batterypercent"] ||
                     [widget isEqualToString:@"weather"] || [widget isEqualToString:@"winnersphrase"];
    _widgetLabel.hidden = !(prefs.enableWidget && supported);
    _widgetLabel.text = nil;
    _widgetIconView.hidden = YES;
    _widgetIconView.image = nil;

    [self setNeedsLayout];
    [self refresh];
    [self refreshWidget];
    if (_running) [self scheduleNextTick];
}

// One-shot timer aligned to the next wall-clock second (or minute when seconds are hidden).
// No repeating-timer drift and no burst catch-up after sleep/wake.
// In millisecond mode a display link drives per-frame fractional updates instead;
// it is invalidated together with the timer whenever ticking pauses or stops.
- (void)scheduleNextTick {
    [_timer invalidate];
    _timer = nil;
    [_displayLink invalidate];
    _displayLink = nil;
    if (!_running) return;
    if (_useFixedPreviewDate && _fixedPreviewDate) return;

    if (_millisecondMode) {
        if (![NSThread isMainThread]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self scheduleNextTick];
            });
            return;
        }
        SOLDisplayLinkProxy *proxy = [[SOLDisplayLinkProxy alloc] init];
        proxy.target = self;
        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
        link.preferredFramesPerSecond = [NSProcessInfo processInfo].lowPowerModeEnabled ? 30 : 60;
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        _displayLink = link;
        return;
    }

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval period = _prefs.showSeconds ? 1.0 : 60.0;
    NSTimeInterval delay = period - fmod(now, period) + 0.006; // fire just after the boundary
    if (delay >= period) delay = 0.006;

    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *t) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            [t invalidate];
            return;
        }
        if (!strongSelf->_running) return;
        [strongSelf refresh];
        [strongSelf refreshWidget];
        [strongSelf scheduleNextTick];
    }];
    timer.tolerance = [NSProcessInfo processInfo].lowPowerModeEnabled ? 0.02 : 0.006;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    _timer = timer;
}

- (NSAttributedString *)sol_dateAttributedString:(NSString *)text {
    NSDictionary *attrs = @{
        NSFontAttributeName: _dateLabel.font ?: [UIFont systemFontOfSize:_prefs.dateSize],
        NSForegroundColorAttributeName: _dateLabel.textColor ?: [UIColor whiteColor]
    };
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text ?: @"" attributes:attrs];
    // Optional sun/moon time-of-day icon beside the date. Off by default so it
    // is not mistaken for a second weather icon when the weather widget is on.
    if (_prefs.showDateIcon && text.length > 0) {
        NSDate *iconDate = (_useFixedPreviewDate && _fixedPreviewDate) ? _fixedPreviewDate : [NSDate date];
        NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:iconDate];
        BOOL isNight = (hour >= 18 || hour < 6);
        UIImage *symbol = [UIImage systemImageNamed:isNight ? @"moon.fill" : @"sun.max.fill"];
        if (symbol) {
            symbol = [symbol imageWithTintColor:_dateLabel.textColor ?: [UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
            NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
            attachment.image = symbol;
            attachment.bounds = CGRectMake(0.0, -3.0, 18.0, 18.0);
            [result appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:attrs]];
            [result appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
        }
    }
    return result;
}

- (BOOL)sol_refreshTimeForDate:(NSDate *)now {
    NSString *timeText = nil;
    BOOL secondChanged = NO;

    if (_millisecondMode) {
        NSTimeInterval t = now.timeIntervalSinceReferenceDate;
        NSInteger second = (NSInteger)floor(t);
        if (second != _lastTimeSecond || _baseTimeText == nil) {
            _lastTimeSecond = second;
            secondChanged = YES;
            _baseTimeText = [_timeFormatter stringFromDate:now];
        }
        NSInteger ms = (NSInteger)floor((t - (NSTimeInterval)second) * 1000.0);
        timeText = SOLTimeByInsertingMilliseconds(_baseTimeText, ms);
    } else {
        timeText = [_timeFormatter stringFromDate:now];
    }

    if (![timeText isEqualToString:_lastTimeText]) {
        _lastTimeText = [timeText copy];
        _timeLabel.text = timeText;
    }
    return secondChanged;
}

- (void)sol_refreshDateForDate:(NSDate *)now {
    NSInteger minute = (NSInteger)floor(now.timeIntervalSince1970 / 60.0);
    if (_dateHasSubMinuteTokens || minute != _lastDateMinute) {
        _lastDateMinute = minute;
        NSString *dateText = [_dateFormatter stringFromDate:now];
        if (![dateText isEqualToString:_lastDateText]) {
            _lastDateText = [dateText copy];
            _dateLabel.attributedText = [self sol_dateAttributedString:dateText];
        }
    }
}

- (NSDate *)sol_now {
    if (_useFixedPreviewDate && _fixedPreviewDate) return _fixedPreviewDate;
    return [NSDate date];
}

- (void)sol_setFixedPreviewDate:(NSDate *)date {
    _fixedPreviewDate = [date copy];
    _useFixedPreviewDate = (date != nil);
    _lastTimeText = nil;
    _lastDateText = nil;
    _lastDateMinute = NSIntegerMin;
    _lastTimeSecond = NSIntegerMin;
    _baseTimeText = nil;
    [self applyPrefs:_prefs];
}

- (void)refresh {
    NSDate *now = [self sol_now];
    [self sol_refreshTimeForDate:now];
    [self sol_refreshDateForDate:now];
}

- (void)sol_displayLinkFired:(CADisplayLink *)link {
    if (!_running || !_millisecondMode) return;
    NSDate *now = [self sol_now];
    BOOL secondChanged = [self sol_refreshTimeForDate:now];
    if (secondChanged) {
        // Date and widget only need second granularity, not 60 Hz.
        [self sol_refreshDateForDate:now];
        [self refreshWidget];
    }
}

- (id)sol_weatherWidget {
    if (_weatherWidget) return _weatherWidget;
    // Weather's private lockscreen widget owns the location/forecast pipeline.
    // This is the same data source Lunar's bundled PDDokdo helper reads; it
    // requires no API key and no network code of our own. Only touch it on the
    // main thread (creating it elsewhere can hang SpringBoard's run loop).
    if (![NSThread isMainThread]) return nil;
    Class cls = objc_getClass("WALockscreenWidgetViewController");
    if (!cls) return nil;

    id widget = nil;
    SEL sharedSel = sel_registerName("sharedInstanceIfExists");
    if ([(id)cls respondsToSelector:sharedSel]) {
        widget = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
    }
    if (!widget) {
        widget = ((id (*)(id, SEL))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")), sel_registerName("init"));
    }
    _weatherWidget = widget;
    return _weatherWidget;
}

- (void)sol_setWidgetIcon:(UIImage *)image key:(NSString *)key {
    if ((key == nil && _lastWidgetIconKey == nil) || [key isEqualToString:_lastWidgetIconKey]) return;
    _lastWidgetIconKey = [key copy];
    if (image && _prefs.showIcons) {
        UIColor *tint = _widgetLabel.textColor ?: [UIColor whiteColor];
        UIImage *tinted = [image imageWithTintColor:tint renderingMode:UIImageRenderingModeAlwaysTemplate];
        _widgetIconView.image = tinted ?: image;
        _widgetIconView.hidden = NO;
    } else {
        _widgetIconView.image = nil;
        _widgetIconView.hidden = YES;
    }
    [self setNeedsLayout];
}

- (void)sol_setFixedPreviewWeatherText:(NSString *)text {
    _fixedPreviewWeatherText = [text copy];
    _lastWidgetText = nil;
    _lastWidgetIconKey = nil;
    [self refreshWidget];
}

- (void)refreshWidget {
    if (!_prefs.enableWidget || _widgetLabel.hidden) return;

    NSString *widget = _prefs.widget ?: @"battery";
    if ([widget isEqualToString:@"weather"]) {
        if (_fixedPreviewWeatherText.length > 0) {
            // Gallery cards show the classic sample weather rather than the
            // real forecast (matching the static 9:41 AM preview clock).
            NSString *text = _fixedPreviewWeatherText;
            if (![text isEqualToString:_lastWidgetText]) {
                _lastWidgetText = [text copy];
                _widgetLabel.text = text;
                [self setNeedsLayout];
            }
            if (_prefs.showIcons) {
                [self sol_setWidgetIcon:[UIImage systemImageNamed:@"sun.max.fill"] key:@"preview-sunny"];
            } else {
                [self sol_setWidgetIcon:nil key:@"preview-none"];
            }
            return;
        }


        if (SOLIsPosterBoardProcess()) {
            // The gallery preview can't reach Weather's widget class; show the
            // snapshot mirrored here by SpringBoard's real weather widget.
            NSString *dir = SOLPosterBoardTemporaryDirectory();
            if (!dir) return;
            NSString *textPath = [dir stringByAppendingPathComponent:@"solar_weather_text.txt"];
            NSString *iconPath = [dir stringByAppendingPathComponent:@"solar_weather_icon.png"];
            NSString *text = [NSString stringWithContentsOfFile:textPath encoding:NSUTF8StringEncoding error:nil];
            if (text.length == 0) return;
            if (![text isEqualToString:_lastWidgetText]) {
                _lastWidgetText = [text copy];
                _widgetLabel.text = text;
                [self setNeedsLayout];
            }
            NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:iconPath error:nil];
            NSDate *modDate = attrs[NSFileModificationDate];
            NSString *iconKey = [NSString stringWithFormat:@"poster-weather:%@:%.3f", text, modDate ? modDate.timeIntervalSince1970 : 0.0];
            if (![iconKey isEqualToString:_lastWidgetIconKey]) {
                UIImage *icon = modDate ? [UIImage imageWithContentsOfFile:iconPath] : nil;
                [self sol_setWidgetIcon:icon key:iconKey];
            }
            return;
        }

        id weather = [self sol_weatherWidget];
        if (!weather) return;

        NSString *temperature = SOLStringForSelector(weather, "_temperature");
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        // Forecast updates are throttled to 30 minutes. While no temperature is
        // available yet (Weather is still fetching, or location permission was
        // just granted), retry every 15 seconds instead of waiting half an hour.
        NSTimeInterval refreshInterval = temperature.length ? 1800.0 : 15.0;
        if (_lastWeatherRefresh == 0.0 || now - _lastWeatherRefresh >= refreshInterval) {
            _lastWeatherRefresh = now;
            SEL updateWeather = sel_registerName("updateWeather");
            if ([weather respondsToSelector:updateWeather]) {
                ((void (*)(id, SEL))objc_msgSend)(weather, updateWeather);
            }
            SEL updateToday = sel_registerName("_updateTodayView");
            if ([weather respondsToSelector:updateToday]) {
                ((void (*)(id, SEL))objc_msgSend)(weather, updateToday);
            }
            temperature = SOLStringForSelector(weather, "_temperature");
        }

        NSString *posterDir = SOLPosterBoardTemporaryDirectory();
        NSString *textPath = posterDir ? [posterDir stringByAppendingPathComponent:@"solar_weather_text.txt"] : nil;
        NSString *iconPath = posterDir ? [posterDir stringByAppendingPathComponent:@"solar_weather_icon.png"] : nil;

        id conditionsImage = SOLObjectForSelector(weather, "_conditionsImage");
        if ([conditionsImage isKindOfClass:UIImage.class]) {
            // Key by conditions text + image instance so the icon refreshes when
            // the weather changes instead of being cached under one fixed key.
            NSString *conditionsLine = SOLStringForSelector(weather, "_conditionsLine") ?: @"";
            NSString *iconKey = [NSString stringWithFormat:@"weather:%@:%p", conditionsLine, (__bridge void *)conditionsImage];
            BOOL iconChanged = ![iconKey isEqualToString:_lastWidgetIconKey];
            [self sol_setWidgetIcon:(UIImage *)conditionsImage key:iconKey];
            if (iconChanged && iconPath) {
                NSData *png = UIImagePNGRepresentation((UIImage *)conditionsImage);
                if (png) [png writeToFile:iconPath atomically:YES];
            }
        }

        if (temperature.length == 0) {
            if (textPath) [[NSFileManager defaultManager] removeItemAtPath:textPath error:nil];
            if (iconPath) [[NSFileManager defaultManager] removeItemAtPath:iconPath error:nil];
            return;
        }
        if ([temperature rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"CFKcfk"]].location == NSNotFound) {
            temperature = [temperature stringByAppendingString:SOLTemperatureUnitLetter() ?: @""];
        }
        NSString *text = [NSString stringWithFormat:@"Current Temperature: %@", temperature];
        if (![text isEqualToString:_lastWidgetText]) {
            _lastWidgetText = [text copy];
            _widgetLabel.text = text;
            [self setNeedsLayout];
            if (textPath) [text writeToFile:textPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        return;
    }

    if ([widget isEqualToString:@"winnersphrase"]) {
        if (_prefs.showIcons) {
            [self sol_setWidgetIcon:[UIImage systemImageNamed:@"text.bubble.fill"] key:@"winnersphrase"];
        }
        if (_lastWidgetText.length == 0) {
            static NSArray<NSString *> *phrases = nil;
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                phrases = @[@"looking good", @"right on time", @"stay sharp", @"on the clock", @"all clear", @"nice view"];
            });
            NSString *phrase = phrases[arc4random_uniform((uint32_t)phrases.count)];
            _lastWidgetText = [phrase copy];
            _widgetLabel.text = phrase;
            [self setNeedsLayout];
        }
        return;
    }

    if (!_batteryMonitoringConfigured) {
        [UIDevice currentDevice].batteryMonitoringEnabled = YES;
        _batteryMonitoringConfigured = YES;
    }
    float level = [UIDevice currentDevice].batteryLevel;
    NSString *text = level < 0.0f ? @"Battery: --%" : [NSString stringWithFormat:@"Battery: %.0f%%", level * 100.0f];
    if (![text isEqualToString:_lastWidgetText]) {
        _lastWidgetText = [text copy];
        _widgetLabel.text = text;
        [self setNeedsLayout];
    }

    if (_prefs.showIcons) {
        int pct = level < 0.0f ? -1 : (int)lroundf(level * 100.0f);
        NSString *symbolName = nil;
        if (pct >= 0) {
            if (pct <= 5) symbolName = @"battery.0";
            else if (pct <= 37) symbolName = @"battery.25";
            else if (pct <= 62) symbolName = @"battery.50";
            else if (pct <= 87) symbolName = @"battery.75";
            else symbolName = @"battery.100";
        }
        if (symbolName) {
            UIImage *symbol = [UIImage systemImageNamed:symbolName];
            [self sol_setWidgetIcon:symbol key:symbolName];
        }
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGRect bounds = self.bounds;
    CGFloat width = bounds.size.width;
    if (width <= 0.0) return;

    CGFloat margin = 20.0;
    CGFloat contentWidth = MAX(0.0, width - margin * 2.0);
    CGFloat y = _prefs.topSpacing;

    CGFloat dateHeight = ceil(_prefs.dateSize * 1.25);
    _dateLabel.frame = CGRectMake(margin, y, contentWidth, dateHeight);
    y += dateHeight + 3.0;

    CGFloat timeHeight = ceil(_prefs.timeSize * 1.15);
    _timeLabel.frame = CGRectMake(margin, y, contentWidth, timeHeight);
    y += timeHeight + 3.0;

    CGFloat widgetY = y;
    CGFloat widgetHeight = 24.0;
    NSString *widgetText = _widgetLabel.text ?: @"";
    CGSize textSize = [widgetText sizeWithAttributes:@{ NSFontAttributeName: _widgetLabel.font }];
    CGFloat textWidth = MIN(contentWidth, ceil(textSize.width));
    CGFloat iconWidth = _widgetIconView.hidden ? 0.0 : 22.0;
    CGFloat totalWidth = MIN(contentWidth, textWidth + iconWidth);
    CGFloat startX;
    if (_prefs.textAlignment == NSTextAlignmentRight) {
        startX = margin + contentWidth - totalWidth;
    } else if (_prefs.textAlignment == NSTextAlignmentCenter) {
        startX = margin + floor((contentWidth - totalWidth) / 2.0);
    } else {
        startX = margin;
    }
    _widgetLabel.textAlignment = NSTextAlignmentLeft;
    _widgetLabel.frame = CGRectMake(startX, widgetY, textWidth, widgetHeight);
    if (!_widgetIconView.hidden) {
        _widgetIconView.frame = CGRectMake(startX + textWidth + 4.0, widgetY + 3.0, 18.0, 18.0);
    }
}

@end
