// SOLPrefsRootController.m
// PreferenceLoader settings pane for Solar (rootless, iOS 15+).
//
// The pane itself is a standard Root.plist loaded through PSListController so
// every row keeps the native Settings look: grouped gray cells, PSSwitchCell,
// PSEditTextCell, PSLinkListCell (PSListItemsController) and the native
// PSSliderCell. The only custom row is SOLColorCell (swatch + #RRGGBB), which
// opens the system UIColorPickerViewController.
//
// Values are read/written through CFPreferences in the com.local.solar domain
// and a Darwin notification is posted after each change so SpringBoard (and
// PosterBoard) apply it live without a respring.

#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

#import "SOLPrefsUI.h"
#import "SOLPrefsPrivate.h"
#import "SOLPrefsCells.h"

#pragma mark - Minimal Preferences.framework declarations

@interface PSListController : UIViewController
- (NSArray *)specifiers;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath;
- (void)reloadSpecifier:(PSSpecifier *)specifier;
- (void)insertSpecifier:(PSSpecifier *)specifier afterSpecifier:(PSSpecifier *)afterSpecifier animated:(BOOL)animated;
- (void)removeSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated;
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end

#pragma mark - Root controller

@interface SOLPrefsRootController : PSListController <UIColorPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *solActiveColorKey;
@property (nonatomic, weak) SOLColorCell *solActiveColorCell;
@property (nonatomic, strong) PSSpecifier *solSecondsSpecifier;
@property (nonatomic, strong) PSSpecifier *solMillisecondsSpecifier;
@property (nonatomic, assign) BOOL solMillisecondsRowVisible;
@end

@implementation SOLPrefsRootController

- (NSArray *)specifiers {
    // PSListController keeps its specifier array in the private _specifiers
    // ivar; resolve it at runtime instead of depending on a private layout.
    Ivar ivar = class_getInstanceVariable([PSListController class], "_specifiers");
    NSArray *specifiers = ivar ? object_getIvar(self, ivar) : nil;
    if (specifiers.count > 0) return specifiers;

    NSArray *loaded = [self loadSpecifiersFromPlistName:@"Root" target:self];
    if (loaded.count == 0) return specifiers;

    // Locate the seconds/milliseconds rows. Milliseconds require seconds, so
    // keep the milliseconds row out of the list while Show Seconds is off.
    PSSpecifier *seconds = nil;
    PSSpecifier *milliseconds = nil;
    for (PSSpecifier *spec in loaded) {
        NSString *key = [spec propertyForKey:@"key"];
        if ([key isEqualToString:@"showSeconds"]) seconds = spec;
        else if ([key isEqualToString:@"showMilliseconds"]) milliseconds = spec;
    }
    self.solSecondsSpecifier = seconds;
    self.solMillisecondsSpecifier = milliseconds;

    NSMutableArray *filtered = [loaded mutableCopy];
    if (milliseconds && ![self sol_showSecondsEnabled]) {
        [filtered removeObjectIdenticalTo:milliseconds];
        self.solMillisecondsRowVisible = NO;
    } else {
        self.solMillisecondsRowVisible = (milliseconds != nil);
    }

    if (ivar) {
        object_setIvar(self, ivar, (__bridge id)CFRetain((__bridge CFTypeRef)filtered));
    }
    return filtered;
}

- (BOOL)sol_showSecondsEnabled {
    id value = SOLReadPreferenceValue(@"showSeconds");
    if (!value) value = SOLDefaultPrefs()[@"showSeconds"];
    id normalized = SOLNormalizeValue(@"showSeconds", value);
    return [normalized respondsToSelector:@selector(boolValue)] ? [normalized boolValue] : YES;
}

- (void)sol_updateMillisecondsRowVisibility {
    PSSpecifier *milliseconds = self.solMillisecondsSpecifier;
    if (!milliseconds) return;
    BOOL showSeconds = [self sol_showSecondsEnabled];
    if (showSeconds && !self.solMillisecondsRowVisible) {
        self.solMillisecondsRowVisible = YES;
        [self insertSpecifier:milliseconds afterSpecifier:self.solSecondsSpecifier animated:YES];
    } else if (!showSeconds && self.solMillisecondsRowVisible) {
        self.solMillisecondsRowVisible = NO;
        [self removeSpecifier:milliseconds animated:YES];
    }
}

#pragma mark Preference reading & writing

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return nil;
    id value = SOLReadPreferenceValue(key);
    if (!value) value = [specifier propertyForKey:@"default"];
    if (!value) value = SOLDefaultPrefs()[key];
    return SOLNormalizeValue(key, value);
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return;
    id normalized = SOLNormalizeValue(key, value);
    if (!normalized) return;
    SOLWritePreferenceValue(key, normalized);

    if ([key isEqualToString:@"showSeconds"]) {
        [self sol_updateMillisecondsRowVisibility];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Flush any pending coalesced write immediately when leaving the pane.
    SOLFlushPreferencesNow();
}

#pragma mark Row selection (color rows only)

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    id cellClass = [spec propertyForKey:@"cellClass"];
    if (cellClass == SOLColorCell.class) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        [self sol_openColorPickerForSpecifier:spec cell:cell];
        return;
    }
    [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

#pragma mark Color picker (system UIColorPickerViewController)

- (void)sol_openColorPickerForSpecifier:(PSSpecifier *)specifier cell:(UITableViewCell *)cell {
    NSString *key = [specifier propertyForKey:@"key"];
    id value = [self readPreferenceValue:specifier];
    NSString *hex = [value isKindOfClass:NSString.class] ? value : @"FFFFFF";

    self.solActiveColorKey = key;
    self.solActiveColorCell = [cell isKindOfClass:SOLColorCell.class] ? (SOLColorCell *)cell : nil;

    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.delegate = self;
    picker.supportsAlpha = NO;
    picker.selectedColor = SOLColorFromHex(hex);
    picker.title = specifier.name;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)sol_applyActiveColor:(UIColor *)color {
    NSString *key = self.solActiveColorKey;
    if (key.length == 0 || ![color isKindOfClass:UIColor.class]) return;
    NSString *hex = SOLHexFromColor(color);
    id normalized = SOLNormalizeValue(key, hex);
    if (!normalized) return;
    SOLWritePreferenceValue(key, normalized);
    if ([normalized isKindOfClass:NSString.class]) {
        [self.solActiveColorCell sol_setDisplayedHex:normalized];
    }
}

- (void)colorPickerViewController:(UIColorPickerViewController *)viewController didSelectColor:(UIColor *)color continuously:(BOOL)isContinuous {
    // Stream the chosen color to the lock screen while the picker is open.
    [self sol_applyActiveColor:color];
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController {
    [self sol_applyActiveColor:viewController.selectedColor];
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    [self sol_applyActiveColor:viewController.selectedColor];
    self.solActiveColorKey = nil;
    self.solActiveColorCell = nil;
}

@end
