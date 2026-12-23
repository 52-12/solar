#import "SOLPrefsCells.h"
#import "SOLPrefsUI.h"

@interface SOLColorCell () {
    UILabel *_titleLabel;
    UIView *_swatch;
    UILabel *_hexLabel;
    UIImageView *_chevron;
    BOOL _built;
}
@end

@implementation SOLColorCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        self.accessoryType = UITableViewCellAccessoryNone;

        // Replace PSTableCell's default title/content views with our swatch row.
        Class contentClass = NSClassFromString(@"UITableViewCellContentView");
        for (UIView *view in [self.contentView.subviews copy]) [view removeFromSuperview];
        for (UIView *view in [self.subviews copy]) {
            if (contentClass && [view isKindOfClass:contentClass]) continue;
            if ([NSStringFromClass(view.class) rangeOfString:@"Separator"].location != NSNotFound) continue;
            if (view == self.selectedBackgroundView) continue;
            [view removeFromSuperview];
        }
        [self sol_build];
        [self refreshCellContentsWithSpecifier:specifier ?: self.specifier];
    }
    return self;
}

- (void)sol_build {
    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _titleLabel.textColor = [UIColor labelColor];
    [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.contentView addSubview:_titleLabel];

    _swatch = [[UIView alloc] initWithFrame:CGRectZero];
    _swatch.layer.cornerRadius = 7.0;
    _swatch.layer.borderWidth = 1.0;
    _swatch.layer.borderColor = [UIColor separatorColor].CGColor;
    _swatch.layer.masksToBounds = YES;
    [self.contentView addSubview:_swatch];

    _hexLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _hexLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightRegular];
    _hexLabel.textColor = [UIColor secondaryLabelColor];
    _hexLabel.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_hexLabel];

    _chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    _chevron.tintColor = [UIColor tertiaryLabelColor];
    _chevron.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_chevron];
    _built = YES;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    if (!_built) return;
    PSSpecifier *spec = specifier ?: self.specifier;
    _titleLabel.text = spec.name;
    id current = [spec performGetter];
    NSString *hex = [current isKindOfClass:NSString.class] ? [current uppercaseString] : @"FFFFFF";
    [self sol_setDisplayedHex:hex];
}

- (void)sol_setDisplayedHex:(NSString *)hex {
    if (!_built) return;
    hex = [hex isKindOfClass:NSString.class] ? [hex uppercaseString] : @"FFFFFF";
    _swatch.backgroundColor = SOLColorFromHex(hex);
    _hexLabel.text = [@"#" stringByAppendingString:hex];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_built) return;
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    CGFloat chevronWidth = 9.0;
    CGFloat chevronX = width - 16.0 - chevronWidth;
    _chevron.frame = CGRectMake(chevronX, round((height - 16.0) / 2.0), chevronWidth, 16.0);
    _hexLabel.frame = CGRectMake(chevronX - 8.0 - 70.0, 0.0, 70.0, height);
    _swatch.frame = CGRectMake(CGRectGetMinX(_hexLabel.frame) - 8.0 - 28.0, round((height - 28.0) / 2.0), 28.0, 28.0);
    _titleLabel.frame = CGRectMake(16.0, 0.0, MAX(0.0, CGRectGetMinX(_swatch.frame) - 8.0 - 16.0), height);
}

@end
