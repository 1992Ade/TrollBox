#import <UIKit/UIKit.h>
#import <unistd.h>
#import <dlfcn.h>
#import "TBAppDelegate.h"

// Elevate to root BEFORE UIKit spins up. TrollStore's platform-application +
// no-sandbox + no-container entitlements give us the RIGHT to elevate, but
// LaunchServices starts us at uid=501 (mobile) for compatibility — we have
// to make the setuid(0)/setgid(0) call ourselves, same pattern Andromeda
// uses in its own main.m. Without this, every root-owned path write
// (/Library/ControlCenter/Bundles for ClearShot, /Library/LaunchDaemons for
// ResSetter, /private/var/log for Reclaim Space, /var/Managed Preferences
// for the Don't Lock After Respring toggle) silently fails and rootSpawn
// returns exit=-1 because the kernel SIGKILLs the persona-overridden child.
//
// After these two lines: getuid() == geteuid() == 0, and NSFileManager
// writes/removes anywhere / allows us to write.
// Captured once at launch so the Diagnostics screen can report the exact
// reason setuid(0) refused — without this we'd see "euid=501" with no way
// to tell EPERM (not platformized) from EINVAL (persona mgmt not up) from
// anything else. The symbol is read by TBDiagnosticsManager.
int kTBSetuidErrno = 0;
int kTBSetgidErrno = 0;

#if TB_LEGACY
// iOS 12 jailbreaks that run jailbreakd (Chimera / Amethyst, Electra,
// unc0ver) don't let an app setuid(0) straight away, even with
// platform-application: ask jailbreakd, through /usr/lib/libjailbreak.dylib,
// to platformize us and patch setuid first (documented pattern, see
// theapplewiki.com/wiki/Dev:Running_as_root). No-op if the dylib is absent.
int kTBJailbreakdFix = 0;   // 0 = no libjailbreak, 1 = called
static void TBLegacyFixSetuid(void) {
    void *h = dlopen("/usr/lib/libjailbreak.dylib", RTLD_LAZY);
    if (!h) return;
    typedef void (*entitle_t)(pid_t, uint32_t);
    typedef void (*fixsetuid_t)(pid_t);
    entitle_t entitle = (entitle_t)dlsym(h, "jb_oneshot_entitle_now");
    fixsetuid_t fix = (fixsetuid_t)dlsym(h, "jb_oneshot_fix_setuid_now");
    if (entitle) entitle(getpid(), 1 << 1 /* FLAG_PLATFORMIZE */);
    if (fix) fix(getpid());
    if (entitle || fix) kTBJailbreakdFix = 1;
}
#endif

int main(int argc, char *argv[]) {
#if TB_LEGACY
    TBLegacyFixSetuid();
#endif
    errno = 0;
    if (setuid(0) != 0) kTBSetuidErrno = errno;
    errno = 0;
    if (setgid(0) != 0) kTBSetgidErrno = errno;
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([TBAppDelegate class]));
    }
}
