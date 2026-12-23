#import "SOLPrefsUI.h"
#import <CoreFoundation/CoreFoundation.h>

extern int notify_post(const char *name);

NSString *const kSOLDomainName = @"com.local.solar";
const char *const kSOLPrefsChangedDarwinName = "com.local.solar.prefschanged";
const char *const kSOLPrefsReadyDarwinName = "com.local.solar.prefsready";

static BOOL gSOLNotifyScheduled = NO;

NSDictionary<NSString *, id> *SOLDefaultPrefs(void) {
    static NSDictionary *defaults = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = @{
            @"dateFormat": @"MMMM d, EEEE",
            @"showSeconds": @YES,
            @"showMilliseconds": @NO,
            @"showAMPM": @YES,
            @"enableWidget": @YES,
            @"showIcons": @YES,
            @"showDateIcon": @NO,
            @"timeSize": @55.0,
            @"dateSize": @22.0,
            @"timeOpacity": @0.8,
            @"dateOpacity": @0.5,
            @"topSpacing": @75.0,
            @"textAlignment": @"right",
            @"clockColor": @"FFFFFF",
            @"dateColor": @"FFFFFF",
            @"widget": @"battery",
            @"enableCustomFonts": @NO,
            @"customFontName": @"None",
            @"enableWallColors": @NO,
        };
    });
    return defaults;
}

BOOL SOLIsBoolKey(NSString *key) {
    return [key isEqualToString:@"showSeconds"] ||
           [key isEqualToString:@"showMilliseconds"] ||
           [key isEqualToString:@"showAMPM"] ||
           [key isEqualToString:@"enableWidget"] ||
           [key isEqualToString:@"showIcons"] ||
           [key isEqualToString:@"showDateIcon"] ||
           [key isEqualToString:@"enableCustomFonts"] ||
           [key isEqualToString:@"enableWallColors"];
}

BOOL SOLNumberRange(NSString *key, double *minValue, double *maxValue) {
    double lo = 0.0;
    double hi = 0.0;

    if ([key isEqualToString:@"timeSize"]) {
        lo = 8.0;
        hi = 120.0;
    } else if ([key isEqualToString:@"dateSize"]) {
        lo = 8.0;
        hi = 80.0;
    } else if ([key isEqualToString:@"timeOpacity"] || [key isEqualToString:@"dateOpacity"]) {
        lo = 0.0;
        hi = 1.0;
    } else if ([key isEqualToString:@"topSpacing"]) {
        lo = 0.0;
        hi = 260.0;
    } else {
        return NO;
    }

    if (minValue) *minValue = lo;
    if (maxValue) *maxValue = hi;
    return YES;
}

static NSString *SOLTrimmedString(id value) {
    if (![value isKindOfClass:[NSString class]]) return nil;
    return [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL SOLIsHexString(NSString *string) {
    static NSCharacterSet *nonHex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"] invertedSet];
    });
    return string.length > 0 && [string rangeOfCharacterFromSet:nonHex].location == NSNotFound;
}

id SOLNormalizeValue(NSString *key, id value) {
    if (key.length == 0) return value;
    id fallback = SOLDefaultPrefs()[key];

    if (SOLIsBoolKey(key)) {
        if ([value isKindOfClass:[NSNumber class]]) return @([value boolValue]);
        NSString *string = [SOLTrimmedString(value) lowercaseString];
        if (string.length > 0) {
            if ([string isEqualToString:@"1"] || [string isEqualToString:@"true"] ||
                [string isEqualToString:@"yes"] || [string isEqualToString:@"on"]) {
                return @YES;
            }
            if ([string isEqualToString:@"0"] || [string isEqualToString:@"false"] ||
                [string isEqualToString:@"no"] || [string isEqualToString:@"off"]) {
                return @NO;
            }
        }
        return fallback ?: @NO;
    }

    double minValue = 0.0;
    double maxValue = 0.0;
    if (SOLNumberRange(key, &minValue, &maxValue)) {
        double number = 0.0;
        BOOL valid = NO;

        if ([value isKindOfClass:[NSNumber class]]) {
            number = [value doubleValue];
            valid = isfinite(number);
        } else if ([value isKindOfClass:[NSString class]]) {
            NSString *string = SOLTrimmedString(value);
            NSScanner *scanner = [NSScanner scannerWithString:string ?: @""];
            double parsed = 0.0;
            if (string.length > 0 && [scanner scanDouble:&parsed] && [scanner isAtEnd] && isfinite(parsed)) {
                number = parsed;
                valid = YES;
            }
        }

        if (!valid) number = [fallback doubleValue];
        if (number < minValue) number = minValue;
        if (number > maxValue) number = maxValue;
        return @(number);
    }

    if ([key isEqualToString:@"dateFormat"]) {
        NSString *string = SOLTrimmedString(value);
        return string.length > 0 ? string : fallback;
    }

    if ([key isEqualToString:@"textAlignment"]) {
        NSString *string = [SOLTrimmedString(value) lowercaseString];
        if ([string isEqualToString:@"left"] || [string isEqualToString:@"center"] ||
            [string isEqualToString:@"right"]) {
            return string;
        }
        return fallback;
    }

    if ([key isEqualToString:@"widget"]) {
        NSString *string = [SOLTrimmedString(value) lowercaseString];
        if ([string isEqualToString:@"battery"] || [string isEqualToString:@"batterypercent"] ||
            [string isEqualToString:@"weather"] || [string isEqualToString:@"winnersphrase"]) return string;
        return fallback;
    }

    if ([key isEqualToString:@"clockColor"] || [key isEqualToString:@"dateColor"]) {
        NSString *string = [SOLTrimmedString(value) uppercaseString];
        if ([string hasPrefix:@"#"]) string = [string substringFromIndex:1];
        if (string.length == 6 && SOLIsHexString(string)) return string;
        return fallback;
    }

    if ([key isEqualToString:@"customFontName"]) {
        NSString *string = SOLTrimmedString(value);
        if (string.length == 0) return fallback;
        if ([string caseInsensitiveCompare:@"None"] == NSOrderedSame) return @"None";
        return string;
    }

    return value;
}

id SOLReadPreferenceValue(NSString *key) {
    if (key.length == 0) return nil;
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kSOLDomainName);
    return value ? CFBridgingRelease(value) : nil;
}

void SOLFlushPreferencesNow(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kSOLDomainName);
    notify_post(kSOLPrefsChangedDarwinName);
}

void SOLWritePreferenceValue(NSString *key, id value) {
    if (key.length == 0 || !value) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)kSOLDomainName);

    // Coalesce the on-disk sync and Darwin notification so dragging a slider
    // streams live updates without flooding SpringBoard. The final value is
    // always flushed shortly after the last change.
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SOLWritePreferenceValue(key, value);
        });
        return;
    }
    if (gSOLNotifyScheduled) return;
    gSOLNotifyScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.035 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gSOLNotifyScheduled = NO;
        CFPreferencesAppSynchronize((__bridge CFStringRef)kSOLDomainName);
        notify_post(kSOLPrefsChangedDarwinName);
    });
}

BOOL SOLParseHex(NSString *hex, NSInteger *outR, NSInteger *outG, NSInteger *outB) {
    if (![hex isKindOfClass:NSString.class]) return NO;
    NSString *string = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([string hasPrefix:@"#"]) string = [string substringFromIndex:1];
    string = [string uppercaseString];
    if (string.length != 6 || !SOLIsHexString(string)) return NO;
    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:string];
    if (![scanner scanHexInt:&value]) return NO;
    if (outR) *outR = (NSInteger)((value >> 16) & 0xFF);
    if (outG) *outG = (NSInteger)((value >> 8) & 0xFF);
    if (outB) *outB = (NSInteger)(value & 0xFF);
    return YES;
}

UIColor *SOLColorFromHex(NSString *hex) {
    NSInteger r = 255, g = 255, b = 255;
    if (!SOLParseHex(hex, &r, &g, &b)) return [UIColor whiteColor];
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
}

NSString *SOLHexFromColor(UIColor *color) {
    if (![color isKindOfClass:UIColor.class]) return @"FFFFFF";
    CGFloat r = 1.0, g = 1.0, b = 1.0, a = 1.0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 1.0;
        if ([color getWhite:&w alpha:&a]) {
            r = g = b = w;
        }
    }
    NSInteger ri = (NSInteger)lround(MIN(1.0, MAX(0.0, r)) * 255.0);
    NSInteger gi = (NSInteger)lround(MIN(1.0, MAX(0.0, g)) * 255.0);
    NSInteger bi = (NSInteger)lround(MIN(1.0, MAX(0.0, b)) * 255.0);
    return [NSString stringWithFormat:@"%02lX%02lX%02lX", (long)ri, (long)gi, (long)bi];
}
