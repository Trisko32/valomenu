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

static BOOL g_menu_open = NO;

static void vm_install_gesture(void) {
    UIWindowScene *sc = vm_scene();
    if (!sc) return;
    // Attach gesture to EVERY window (firstObject isn't reliable mid-game).
    for (UIWindow *w in sc.windows) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:[UIApplication class]
                    action:@selector(_vmMenuToggle)];
        tap.numberOfTapsRequired = 1;
        tap.numberOfTouchesRequired = 3;   // 3-finger single tap = toggle
        tap.cancelsTouchesInView = NO;
        tap.delaysTouchesBegan = NO;
        tap.delaysTouchesEnded = NO;
        [w addGestureRecognizer:tap];
    }
}

@implementation UIApplication (VMMenu)
+ (void)_vmMenuToggle {
    if (g_menu_open) { VMDismissMenu(); g_menu_open = NO; }
    else { VMPresentMenu(); g_menu_open = YES; }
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

static void vm_bootstrap_ui(void) {
    if (!VMReaderInit()) return;
    vm_build_overlay();
    vm_install_gesture();
    // Auto-open menu on launch. Floating menu is draggable, 3-finger tap hides/shows.
    VMPresentMenu();
    g_menu_open = YES;
    NSTimeInterval interval = 1.0 / (NSTimeInterval)VM_REFRESH_HZ;
    g_tickTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                   repeats:YES
                                                     block:^(__unused NSTimer *t){
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            vm_tick();
        });
    }];
}

__attribute__((constructor))
static void vm_ctor(void) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (![bid isEqualToString:VM_TARGET_BUNDLE]) return;

    // Install evasion IMMEDIATELY (before any other framework can scan us).
    VMHideDylibFromDyld(VM_DYLIB_NAME_HINT);
    VMInstallACBypass();

    // Defer UI bootstrap — UIApplication isn't live until main() starts.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        vm_bootstrap_ui();
    });
}
