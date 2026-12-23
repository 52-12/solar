#import <UIKit/UIKit.h>
#import "SOLPrefsPrivate.h"

NS_ASSUME_NONNULL_BEGIN

// Color row used in the Solar settings pane. Shows the native grouped cell
// background with a color swatch and the current #RRGGBB value; tapping it
// opens the system UIColorPickerViewController.
@interface SOLColorCell : PSTableCell
- (void)sol_setDisplayedHex:(NSString *)hex;
@end

NS_ASSUME_NONNULL_END
