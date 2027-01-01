// VALOMENU — in-process Valorant Mobile CN ESP + mod menu.
// Load order: hide dylib (anti Vanguard dyld enumeration) → init reader → spawn
// overlay window + refresh timer → install 2-finger double-tap menu trigger.

#import <UIKit/UIKit.h>
#import "config.h"
#import "hide_dylib.h"
#import "ac_bypass.h"
#import "ue4_reader.h"
#import "esp_view.h"
#import "mod_menu.h"

static UIWindow *g_overlayWindow = nil;
static VMESPView *g_esp = nil;
static NSTimer *g_tickTimer = nil;

extern void VMSetSharedESPView(VMESPView *v);

static UIWindowScene *vm_scene(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) return (UIWindowScene *)s;
    }
    return nil;
}

static void vm_build_overlay(void) {
    UIWindowScene *sc = vm_scene();
    if (!sc) return;
    g_overlayWindow = [[UIWindow alloc] initWithWindowScene:sc];
    g_overlayWindow.frame = UIScreen.mainScreen.bounds;
    g_overlayWindow.windowLevel = UIWindowLevelAlert + 100;
    g_overlayWindow.userInteractionEnabled = NO;
    g_overlayWindow.backgroundColor = UIColor.clearColor;

    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    vc.view.userInteractionEnabled = NO;
    g_esp = [[VMESPView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    g_esp.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:g_esp];
    g_overlayWindow.rootViewController = vc;
    g_overlayWindow.hidden = NO;

    VMSetSharedESPView(g_esp);

    CGRect b = UIScreen.mainScreen.bounds;
    VMReaderSetViewport(b.size.width, b.size.height);
}

static void vm_install_gesture(void) {
    UIWindowScene *sc = vm_scene();
    if (!sc) return;
    UIWindow *key = sc.windows.firstObject;
    if (!key) return;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:[UIApplication class]
                                                                           action:@selector(_vmMenuToggle)];
    tap.numberOfTapsRequired = 2;
    tap.numberOfTouchesRequired = 2;
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesBegan = NO;
    tap.delaysTouchesEnded = NO;
    [key addGestureRecognizer:tap];
}

@implementation UIApplication (VMMenu)
+ (void)_vmMenuToggle {
    static BOOL open = NO;
    if (open) { VMDismissMenu(); open = NO; }
    else { VMPresentMenu(); open = YES; }
}
@end

static void vm_tick(void) {
    (void)VMReaderTick();
    int n = 0;
    const VMEntity *ents = VMReaderEntities(&n);
    VMCamera cam = VMReaderCamera();
    dispatch_async(dispatch_get_main_queue(), ^{
        [g_esp refreshWithEntities:ents count:n camera:cam];
    });
}

static void vm_bootstrap(void) {
    VMHideDylibFromDyld(VM_DYLIB_NAME_HINT);
    VMInstallACBypass();

    if (!VMReaderInit()) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        vm_build_overlay();
        vm_install_gesture();
        NSTimeInterval interval = 1.0 / (NSTimeInterval)VM_REFRESH_HZ;
        g_tickTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                       repeats:YES
                                                         block:^(__unused NSTimer *t){
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                vm_tick();
            });
        }];
    });
}

__attribute__((constructor))
static void vm_ctor(void) {
    // Check bundle id — only activate inside Valorant process.
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (![bid isEqualToString:VM_TARGET_BUNDLE]) return;

    // Defer to next runloop tick so UIApplication is live.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        vm_bootstrap();
    });
}
