#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const kSOLDomainName;
extern const char *const kSOLPrefsChangedDarwinName;
extern const char *const kSOLPrefsReadyDarwinName;

// Defaults, validation and persistence shared by the settings pane and its
// custom cells. Values are stored in the com.local.solar preference domain as
// property-list types (NSNumber for switches/sliders, NSString otherwise).
NSDictionary<NSString *, id> *SOLDefaultPrefs(void);
BOOL SOLIsBoolKey(NSString *key);
BOOL SOLNumberRange(NSString *key, double *minValue, double *maxValue);
id SOLNormalizeValue(NSString *key, id value);
id SOLReadPreferenceValue(NSString *key);
void SOLWritePreferenceValue(NSString *key, id value);
void SOLFlushPreferencesNow(void);

// Hex colors are stored as six uppercase digits without a leading #.
UIColor *SOLColorFromHex(NSString *hex);
NSString *SOLHexFromColor(UIColor *color);
BOOL SOLParseHex(NSString *hex, NSInteger *outR, NSInteger *outG, NSInteger *outB);

NS_ASSUME_NONNULL_END
