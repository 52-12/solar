#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SOLPrefs : NSObject

@property (nonatomic, copy, readonly) NSString *dateFormat;
@property (nonatomic, assign, readonly) BOOL showSeconds;
@property (nonatomic, assign, readonly) BOOL showMilliseconds;
@property (nonatomic, assign, readonly) BOOL showAMPM;
@property (nonatomic, assign, readonly) BOOL enableWidget;
@property (nonatomic, assign, readonly) BOOL showIcons;
@property (nonatomic, assign, readonly) BOOL showDateIcon;
@property (nonatomic, assign, readonly) CGFloat timeSize;
@property (nonatomic, assign, readonly) CGFloat dateSize;
@property (nonatomic, assign, readonly) CGFloat timeOpacity;
@property (nonatomic, assign, readonly) CGFloat dateOpacity;
@property (nonatomic, assign, readonly) CGFloat topSpacing;
@property (nonatomic, assign, readonly) NSTextAlignment textAlignment;
@property (nonatomic, strong, readonly) UIColor *clockColor;
@property (nonatomic, strong, readonly) UIColor *dateColor;
@property (nonatomic, copy, readonly) NSString *widget;
@property (nonatomic, assign, readonly) BOOL enableCustomFonts;
@property (nonatomic, copy, readonly) NSString *customFontName;
@property (nonatomic, assign, readonly) BOOL enableWallColors;
@property (nonatomic, strong) UIColor *wallpaperColor;

+ (instancetype)shared;
- (void)reload;

@end

NS_ASSUME_NONNULL_END
