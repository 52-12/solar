#import "SOLPrefs.h"
#import "SOLPosterBoard.h"
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kSOLOwnPrefsPath = @"/var/mobile/Library/Preferences/com.local.solar.plist";
static NSString *const kSOLOwnPrefsDomain = @"com.local.solar";
static NSString *const kSOLLegacyPrefsPath = @"/var/mobile/Library/Preferences/org.haxi0.lunarprefs.plist";

extern int notify_post(const char *name);

// SpringBoard's sandbox lets it read the real prefs plist; PosterBoard's does
// not. Mirror the raw plist into PosterBoard's own tmp directory so the gallery
// preview renders with exactly the same Solar settings.
static NSString *SOLPosterBoardSnapshotPath(void) {
    NSString *directory = SOLPosterBoardTemporaryDirectory();
    return directory.length ? [directory stringByAppendingPathComponent:@"solar_prefs.plist"] : nil;
}

static void SOLSyncPosterBoardSnapshot(NSDictionary *dict) {
    if (SOLIsPosterBoardProcess()) return;
    NSString *path = SOLPosterBoardSnapshotPath();
    if (!path) return;
    static NSDictionary *lastWritten = nil;
    if (![dict isKindOfClass:NSDictionary.class]) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        lastWritten = nil;
        return;
    }
    if (lastWritten && [lastWritten isEqualToDictionary:dict]) return;
    if ([dict writeToFile:path atomically:YES]) {
        lastWritten = [dict copy];
        // Wake PosterBoard's gallery preview so it reloads the fresh snapshot
        // right away instead of relying on a fixed delay.
        notify_post("com.local.solar.prefsready");
    }
}

static UIColor *SOLColorFromHex(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:NSString.class]) return fallback;
    NSString *s = [hex stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    unsigned int v = 0;
    NSScanner *scanner = [NSScanner scannerWithString:s];
    if (s.length != 6 || ![scanner scanHexInt:&v]) return fallback;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0
                           alpha:1.0];
}

static CGFloat SOLClamp(CGFloat value, CGFloat lo, CGFloat hi) {
    return value < lo ? lo : (value > hi ? hi : value);
}

@interface SOLPrefs ()
@property (nonatomic, copy, readwrite) NSString *dateFormat;
@property (nonatomic, assign, readwrite) BOOL showSeconds;
@property (nonatomic, assign, readwrite) BOOL showMilliseconds;
@property (nonatomic, assign, readwrite) BOOL showAMPM;
@property (nonatomic, assign, readwrite) BOOL enableWidget;
@property (nonatomic, assign, readwrite) BOOL showIcons;
@property (nonatomic, assign, readwrite) BOOL showDateIcon;
@property (nonatomic, assign, readwrite) CGFloat timeSize;
@property (nonatomic, assign, readwrite) CGFloat dateSize;
@property (nonatomic, assign, readwrite) CGFloat timeOpacity;
@property (nonatomic, assign, readwrite) CGFloat dateOpacity;
@property (nonatomic, assign, readwrite) CGFloat topSpacing;
@property (nonatomic, assign, readwrite) NSTextAlignment textAlignment;
@property (nonatomic, strong, readwrite) UIColor *clockColor;
@property (nonatomic, strong, readwrite) UIColor *dateColor;
@property (nonatomic, copy, readwrite) NSString *widget;
@property (nonatomic, assign, readwrite) BOOL enableCustomFonts;
@property (nonatomic, copy, readwrite) NSString *customFontName;
@property (nonatomic, assign, readwrite) BOOL enableWallColors;
@end

@implementation SOLPrefs

+ (instancetype)shared {
    static SOLPrefs *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self applyDefaults];
        [self reload];
    }
    return self;
}

- (void)applyDefaults {
    self.dateFormat = @"MMMM d, EEEE";
    self.showSeconds = YES;
    self.showMilliseconds = NO;
    self.showAMPM = YES;
    self.enableWidget = YES;
    self.showIcons = YES;
    self.showDateIcon = NO;
    self.timeSize = 55.0;
    self.dateSize = 22.0;
    self.timeOpacity = 0.8;
    self.dateOpacity = 0.5;
    self.topSpacing = 75.0;
    self.textAlignment = NSTextAlignmentRight;
    self.clockColor = [UIColor whiteColor];
    self.dateColor = [UIColor whiteColor];
    self.widget = @"battery";
    self.enableCustomFonts = NO;
    self.customFontName = @"None";
    self.enableWallColors = NO;
}

- (void)reload {
    NSDictionary *dict = nil;
    if (SOLIsPosterBoardProcess()) {
        dict = [NSDictionary dictionaryWithContentsOfFile:SOLPosterBoardSnapshotPath()];
    } else {
        // Read through cfprefsd so the settings pane's writes are visible
        // immediately, without waiting for the plist file to be flushed.
        CFPropertyListRef value = CFPreferencesCopyMultiple(NULL,
                                                            (__bridge CFStringRef)kSOLOwnPrefsDomain,
                                                            kCFPreferencesCurrentUser,
                                                            kCFPreferencesAnyHost);
        if (value) {
            id object = CFBridgingRelease(value);
            if ([object isKindOfClass:NSDictionary.class] && [(NSDictionary *)object count] > 0) {
                dict = object;
            }
        }
        if (![dict isKindOfClass:NSDictionary.class]) {
            dict = [NSDictionary dictionaryWithContentsOfFile:kSOLOwnPrefsPath];
        }
        if (![dict isKindOfClass:NSDictionary.class]) {
            dict = [NSDictionary dictionaryWithContentsOfFile:kSOLLegacyPrefsPath];
        }
        SOLSyncPosterBoardSnapshot(dict);
    }
    if (![dict isKindOfClass:NSDictionary.class]) {
        return;
    }

    id v = nil;

    v = dict[@"dateFormat"];
    if ([v isKindOfClass:NSString.class] && [(NSString *)v length] > 0) self.dateFormat = v;

    v = dict[@"showSeconds"];
    if ([v isKindOfClass:NSNumber.class]) self.showSeconds = [v boolValue];

    v = dict[@"showMilliseconds"];
    if ([v isKindOfClass:NSNumber.class]) self.showMilliseconds = [v boolValue];

    v = dict[@"showAMPM"];
    if ([v isKindOfClass:NSNumber.class]) self.showAMPM = [v boolValue];

    v = dict[@"enableWidget"];
    if ([v isKindOfClass:NSNumber.class]) self.enableWidget = [v boolValue];

    v = dict[@"showIcons"];
    if ([v isKindOfClass:NSNumber.class]) self.showIcons = [v boolValue];

    v = dict[@"showDateIcon"];
    if ([v isKindOfClass:NSNumber.class]) self.showDateIcon = [v boolValue];

    v = dict[@"timeSize"];
    if ([v isKindOfClass:NSNumber.class]) self.timeSize = SOLClamp([v doubleValue], 8.0, 120.0);

    v = dict[@"dateSize"];
    if ([v isKindOfClass:NSNumber.class]) self.dateSize = SOLClamp([v doubleValue], 8.0, 80.0);

    v = dict[@"timeOpacity"];
    if ([v isKindOfClass:NSNumber.class]) self.timeOpacity = SOLClamp([v doubleValue], 0.0, 1.0);

    v = dict[@"dateOpacity"];
    if ([v isKindOfClass:NSNumber.class]) self.dateOpacity = SOLClamp([v doubleValue], 0.0, 1.0);

    v = dict[@"topSpacing"];
    if ([v isKindOfClass:NSNumber.class]) self.topSpacing = SOLClamp([v doubleValue], 0.0, 260.0);

    v = dict[@"textAlignment"];
    if ([v isKindOfClass:NSString.class]) {
        NSString *a = [(NSString *)v lowercaseString];
        if ([a isEqualToString:@"left"]) self.textAlignment = NSTextAlignmentLeft;
        else if ([a isEqualToString:@"center"]) self.textAlignment = NSTextAlignmentCenter;
        else if ([a isEqualToString:@"right"]) self.textAlignment = NSTextAlignmentRight;
    }

    self.clockColor = SOLColorFromHex(dict[@"clockColor"], [UIColor whiteColor]);
    self.dateColor = SOLColorFromHex(dict[@"dateColor"], [UIColor whiteColor]);

    v = dict[@"widget"];
    if ([v isKindOfClass:NSString.class] && [(NSString *)v length] > 0) self.widget = v;

    v = dict[@"enableCustomFonts"];
    if ([v isKindOfClass:NSNumber.class]) self.enableCustomFonts = [v boolValue];

    v = dict[@"customFontName"];
    if ([v isKindOfClass:NSString.class]) self.customFontName = v;

    v = dict[@"enableWallColors"];
    if ([v isKindOfClass:NSNumber.class]) self.enableWallColors = [v boolValue];
}

@end
