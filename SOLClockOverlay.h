#import <UIKit/UIKit.h>

@class SOLPrefs;

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

extern NSString *const SOLPosterEditingChangedNotification;
extern NSString *const SOLChargingUIVisibilityChangedNotification;
extern NSString *const SOLSystemClockAlphaChangedNotification;

// Poster switcher/edit-mode state shared by the SpringBoard hooks and overlay.
BOOL SOLIsLockScreenEditing(void);
void SOLSetLockScreenEditing(BOOL editing);
BOOL SOLIsPosterPreviewReady(void);
void SOLSetPosterPreviewReady(BOOL ready);
BOOL SOLIsPosterHandoffHidden(void);
void SOLSetPosterHandoffHidden(BOOL hidden);

// Temporary lock-screen charging UI (battery/charging view) visibility.
BOOL SOLIsChargingUIVisible(void);
void SOLSetChargingUIVisible(BOOL visible);
// Current alpha that SpringBoard applies to the stock clock/date/widgets.
void SOLSetSystemClockAlpha(CGFloat alpha);

#ifdef __cplusplus
}
#endif

@interface SOLClockOverlayView : UIView

- (instancetype)initWithPrefs:(SOLPrefs *)prefs;
- (void)applyPrefs:(SOLPrefs *)prefs;
- (void)setVisible:(BOOL)visible;
- (void)sol_setFixedPreviewDate:(nullable NSDate *)date;
- (void)sol_setFixedPreviewWeatherText:(nullable NSString *)text;

// When YES, the overlay hides itself only while the temporary lock-screen
// charging UI (charging battery/modal) is visible, then returns even if the
// device is still plugged in. Used for the real lock-screen overlay; preview
// cards keep their sample clock.
@property (nonatomic, assign) BOOL hidesWhileChargingUI;

@end

NS_ASSUME_NONNULL_END
