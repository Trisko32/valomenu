#import "mod_menu.h"
#import "config.h"

static UIWindow *g_menuWindow = nil;
static VMESPView *g_sharedESPView = nil;

void VMSetSharedESPView(VMESPView *v) { g_sharedESPView = v; }

@interface VMToggleRow : UIView
@property(nonatomic, copy) void (^onChange)(BOOL);
@property(nonatomic, strong) UISwitch *sw;
@property(nonatomic, strong) UILabel *label;
@end
@implementation VMToggleRow
- (instancetype)initWithTitle:(NSString *)t initial:(BOOL)on change:(void (^)(BOOL))cb {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.onChange = cb;
        _label = [UILabel new];
        _label.text = t;
        _label.textColor = UIColor.whiteColor;
        _label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        _label.translatesAutoresizingMaskIntoConstraints = NO;
        _sw = [UISwitch new];
        _sw.on = on;
        _sw.translatesAutoresizingMaskIntoConstraints = NO;
        [_sw addTarget:self action:@selector(flip) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_label];
        [self addSubview:_sw];
        [NSLayoutConstraint activateConstraints:@[
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_sw.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
            [_sw.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.heightAnchor constraintEqualToConstant:44],
        ]];
    }
    return self;
}
- (void)flip { if (self.onChange) self.onChange(self.sw.isOn); }
@end

@implementation VMModMenuVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.96];
    self.view.layer.cornerRadius = 14;
    self.view.layer.masksToBounds = YES;

    UILabel *title = [UILabel new];
    title.text = @"VALOMENU";
    title.textColor = [UIColor colorWithRed:0.96 green:0.22 blue:0.22 alpha:1];
    title.font = [UIFont systemFontOfSize:18 weight:UIFontWeightHeavy];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"×" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:26 weight:UIFontWeightBold];
    [close setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];

    VMESPView *v = g_sharedESPView;
    VMToggleRow *r1 = [[VMToggleRow alloc] initWithTitle:@"Box ESP"  initial:v.showBox      change:^(BOOL on){ v.showBox = on; [v setNeedsDisplay]; }];
    VMToggleRow *r2 = [[VMToggleRow alloc] initWithTitle:@"Skeleton" initial:v.showSkeleton change:^(BOOL on){ v.showSkeleton = on; [v setNeedsDisplay]; }];
    VMToggleRow *r3 = [[VMToggleRow alloc] initWithTitle:@"Names"    initial:v.showNames    change:^(BOOL on){ v.showNames = on; [v setNeedsDisplay]; }];
    VMToggleRow *r4 = [[VMToggleRow alloc] initWithTitle:@"Distance" initial:v.showDistance change:^(BOOL on){ v.showDistance = on; [v setNeedsDisplay]; }];
    VMToggleRow *r5 = [[VMToggleRow alloc] initWithTitle:@"Health"   initial:v.showHealth   change:^(BOOL on){ v.showHealth = on; [v setNeedsDisplay]; }];
    VMToggleRow *r6 = [[VMToggleRow alloc] initWithTitle:@"Radar"    initial:v.showRadar    change:^(BOOL on){ v.showRadar = on; [v setNeedsDisplay]; }];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, r1, r2, r3, r4, r5, r6]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 4;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [self.view addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [close.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:4],
        [close.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10],
        [close.widthAnchor constraintEqualToConstant:36],
        [close.heightAnchor constraintEqualToConstant:36],
    ]];

    // Make the title bar the only draggable area so pan doesn't steal switch taps.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onDrag:)];
    pan.cancelsTouchesInView = NO;
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    title.userInteractionEnabled = YES;
    [title addGestureRecognizer:pan];
}

- (void)onClose { VMDismissMenu(); }

- (void)onDrag:(UIPanGestureRecognizer *)p {
    CGPoint t = [p translationInView:self.view.superview];
    self.view.center = CGPointMake(self.view.center.x + t.x, self.view.center.y + t.y);
    [p setTranslation:CGPointZero inView:self.view.superview];
}
@end

static UIWindowScene *vm_find_scene(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) return (UIWindowScene *)s;
    }
    return nil;
}

void VMPresentMenu(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_menuWindow) {
            g_menuWindow.hidden = NO;
            g_menuWindow.userInteractionEnabled = YES;
            [g_menuWindow makeKeyAndVisible];
            return;
        }
        UIWindowScene *scene = vm_find_scene();
        if (!scene) return;
        g_menuWindow = [[UIWindow alloc] initWithWindowScene:scene];
        g_menuWindow.frame = CGRectMake(40, 120, 300, 380);
        // Menu above the ESP overlay (10000) so its UISwitch children receive taps.
        g_menuWindow.windowLevel = (UIWindowLevel)10001;
        g_menuWindow.backgroundColor = UIColor.clearColor;
        g_menuWindow.userInteractionEnabled = YES;
        g_menuWindow.multipleTouchEnabled = YES;
        VMModMenuVC *vc = [VMModMenuVC new];
        vc.view.userInteractionEnabled = YES;
        vc.view.multipleTouchEnabled = YES;
        g_menuWindow.rootViewController = vc;
        [g_menuWindow makeKeyAndVisible];
    });
}

void VMDismissMenu(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        g_menuWindow.hidden = YES;
    });
}
