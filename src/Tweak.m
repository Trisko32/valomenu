// VALOMENU — in-process Valorant Mobile CN ESP + mod menu.
// Load order: hide dylib (anti Vanguard dyld enumeration) → init reader → spawn
// overlay window + refresh timer → install 2-finger double-tap menu trigger.

#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import "config.h"
#import "hide_dylib.h"
#import "ac_bypass.h"
#import "ue4_reader.h"
#import "esp_view.h"
#import "mod_menu.h"

static UIWindow *g_overlayWindow = nil;
static VMESPView *g_esp = nil;
static NSTimer *g_tickTimer = nil;
static UILabel *g_statusLabel = nil;
static UIView *g_statusDot = nil;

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
    g_overlayWindow.windowLevel = (UIWindowLevel)10000;  // above everything
    g_overlayWindow.userInteractionEnabled = NO;
    g_overlayWindow.backgroundColor = UIColor.clearColor;

    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    vc.view.userInteractionEnabled = NO;
    g_esp = [[VMESPView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    g_esp.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:g_esp];

    // Persistent status bar (top-left) — always visible, updates each tick.
    g_statusDot = [[UIView alloc] initWithFrame:CGRectMake(20, 60, 14, 14)];
    g_statusDot.backgroundColor = [UIColor colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0];
    g_statusDot.layer.cornerRadius = 7;
    g_statusDot.layer.borderColor = UIColor.blackColor.CGColor;
    g_statusDot.layer.borderWidth = 1.5;
    [vc.view addSubview:g_statusDot];

    g_statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(40, 54, 380, 28)];
    g_statusLabel.text = @"VM: loaded (waiting for game)";
    g_statusLabel.textColor = UIColor.whiteColor;
    g_statusLabel.shadowColor = UIColor.blackColor;
    g_statusLabel.shadowOffset = CGSizeMake(1, 1);
    g_statusLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightBold];
    [vc.view addSubview:g_statusLabel];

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

static uint64_t g_tickCounter = 0;
static BOOL g_ever_locked = NO;

static void vm_tick(void) {
    g_tickCounter++;
    int tickResult = VMReaderTick();
    int n = 0;
    const VMEntity *ents = VMReaderEntities(&n);
    VMCamera cam = VMReaderCamera();
    dispatch_async(dispatch_get_main_queue(), ^{
        [g_esp refreshWithEntities:ents count:n camera:cam];
        if (g_statusLabel) {
            NSString *state;
            UIColor *dotColor;
            // Rotating spinner glyph proves the tick loop is running live.
            static const char spin[] = "|/-\\";
            char s = spin[g_tickCounter % 4];
            VMReaderStats st = VMReaderLastStats();
            if (tickResult >= 1) {
                state = [NSString stringWithFormat:@"%c act=%d ps=%d rt=%d os=%d  t=%llu",
                         s, st.totalActors, st.passedPlayerState, st.passedRoot, st.passedOnScreen, g_tickCounter];
                dotColor = [UIColor colorWithRed:0.20 green:0.90 blue:0.30 alpha:1.0];
                if (!g_ever_locked) {
                    g_ever_locked = YES;
                    VMPresentMenu();
                    g_menu_open = YES;
                    AudioServicesPlayAlertSound(1013);
                    // One-shot: dump the UEngine/UWorld memory layout to
                    // Documents/valomenu_dump.txt so we can reverse v1.26 offsets.
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                        VMReaderDumpToFile();
                    });
                }
            } else if (tickResult == 0) {
                // GEngine found but no pawn yet = main menu or loading
                state = [NSString stringWithFormat:@"%c VM GEngine OK (waiting lobby)  tick=%llu",
                         s, g_tickCounter];
                dotColor = [UIColor colorWithRed:0.30 green:0.70 blue:1.0 alpha:1.0]; // blue
            } else if (tickResult == -1 || tickResult == -2) {
                state = [NSString stringWithFormat:@"%c VM scanning GEngine...  tick=%llu",
                         s, g_tickCounter];
                dotColor = [UIColor colorWithRed:1.0 green:0.6 blue:0.0 alpha:1.0];
            } else {
                state = [NSString stringWithFormat:@"%c VM wait (err=%d)  tick=%llu",
                         s, tickResult, g_tickCounter];
                dotColor = [UIColor colorWithRed:0.95 green:0.20 blue:0.20 alpha:1.0];
            }
            g_statusLabel.text = state;
            g_statusDot.backgroundColor = dotColor;
        }
    });
}

static void vm_try_bootstrap(int attempt);

static void vm_bootstrap_ui(void) {
    // Init reader (optional — we still want UI even if reader can't find game yet)
    (void)VMReaderInit();
    vm_build_overlay();
    if (!g_overlayWindow) {
        // Scene not ready — retry
        return;
    }
    vm_install_gesture();
    g_menu_open = NO;

    // Safety net: always dump after 45 seconds so we get diagnostics
    // even when GEngine chain isn't confirmed. User can pull this file
    // via iMazing to let us reverse v1.26 offsets.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(45 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        VMReaderDumpToFile();
    });

    AudioServicesPlayAlertSound(1013);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        AudioServicesPlayAlertSound(1013);
    });
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);

    // Heartbeat pulse on the status dot — proves the dylib is alive every tick.
    [UIView animateWithDuration:0.6
                          delay:0
                        options:UIViewAnimationOptionRepeat | UIViewAnimationOptionAutoreverse | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ g_statusDot.alpha = 0.25; }
                     completion:nil];

    NSTimeInterval interval = 1.0 / (NSTimeInterval)VM_REFRESH_HZ;
    g_tickTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                   repeats:YES
                                                     block:^(__unused NSTimer *t){
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            vm_tick();
        });
    }];
}

static void vm_try_bootstrap(int attempt) {
    dispatch_async(dispatch_get_main_queue(), ^{
        vm_bootstrap_ui();
        if (!g_overlayWindow && attempt < 30) {
            // Scene not ready yet. Retry every 500ms, up to 15s total.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(500 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                vm_try_bootstrap(attempt + 1);
            });
        }
    });
}

__attribute__((constructor))
static void vm_ctor(void) {
    // Sideloadly MANGLES the bundle ID on iOS 27+ (appends team ID suffix).
    // Match on substring "codev" so we handle both original and mangled forms.
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (bid && [bid rangeOfString:@"codev" options:NSCaseInsensitiveSearch].location == NSNotFound
            && [bid rangeOfString:@"tencent" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        return;
    }

    // DISABLED (crashes auth flow — probably the TssSDK stub breaks Tencent login):
    // VMHideDylibFromDyld(VM_DYLIB_NAME_HINT);
    // VMInstallACBypass();

    // Immediate proof-of-load marker — if this file exists in Documents/
    // after launching once, the dylib is DEFINITELY being loaded.
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (dirs.firstObject) {
        NSString *marker = [dirs.firstObject stringByAppendingPathComponent:@"valomenu_hello.txt"];
        NSString *body = [NSString stringWithFormat:@"valomenu loaded @ %@\nbundle=%@\nprocess=%@\n",
                          [NSDate date], NSBundle.mainBundle.bundleIdentifier,
                          NSProcessInfo.processInfo.processName];
        [body writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }

    // Wait 60 seconds before installing UI — lets the WeChat/QQ login flow
    // complete without our overlay interfering with scene transitions.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        vm_try_bootstrap(0);
    });
    // Multiple dumps over time — captures loader / lobby / in-game separately.
    // Each dump saved with unique name: valomenu_dump_<seconds>s_<state>.txt
    int64_t schedule[] = { 90, 180, 300, 480 };  // 1.5, 3, 5, 8 min
    for (size_t i = 0; i < sizeof(schedule)/sizeof(schedule[0]); i++) {
        int64_t when = schedule[i];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, when * NSEC_PER_SEC),
                       dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            VMReaderInit();
            VMReaderLocate();
            VMReaderTick();
            VMReaderDumpToFile();
        });
    }
}
