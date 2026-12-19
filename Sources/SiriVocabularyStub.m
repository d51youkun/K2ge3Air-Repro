// SiriVocabularyStub
//
// Workaround for running inside a host process whose signature does not
// carry the com.apple.developer.siri entitlement (e.g. a LiveContainer
// guest). The host app registers Siri vocabulary strings at launch via
// INVocabulary; without the entitlement, Intents raises an exception and
// the process dies before reaching the UI.
//
// This stub replaces the two public INVocabulary entry points
// (+sharedVocabulary and -setVocabularyStrings:ofType:) with no-ops so
// vocabulary registration is silently skipped. Siri vocabulary
// suggestions simply stay unregistered.
//
// It also keeps the app in its primary-device login flow on iPad:
// the secondary-device login mode flag is pinned off at the storage
// layer (writes are forced to NO, reads are left truthful so other
// code that checks the stored value behaves consistently). The
// device idiom is deliberately NOT spoofed: reporting phone on iPad
// made the login flow inconsistent with the device registration and
// could surface a "device has been initialized" account reset alert.
// The secondary-device login entry button on the welcome screen is
// removed from the view hierarchy instead. If a secondary login
// screen still appears (state carried over from an earlier install),
// any injected "back to primary login" button is removed and the
// app's own primary-login transition is driven automatically, once.
//
// The IPA's on-disk Info.plist version carries the mod version so the
// host container's app list / update check can tell builds apart. The
// app itself must still believe (and report to its servers) that it is
// the real release it was built from: reporting the mod version in
// X-Line-Application-Version / User-Agent makes the pre-login requests
// fail with a generic error. So only the two version keys, only for
// the LINE bundle, are answered with the real values in-process. The
// file on disk is untouched.
//
// Two chat-screen repairs ride along:
// - The composer send button can end up hidden/invisible (the host
//   tweak's hide-voice-input hook targets the same input-bar button
//   class, and on this app version its kind check can catch the send
//   button too; a partially applied theme can also leave it without
//   an image). A lightweight guardian keeps send-labelled input-bar
//   buttons visible, bypassing subclass setHidden: overrides.
// - Downloaded theme backgrounds are applied by the host tweak only
//   when its "apply theme background (phone size only)" setting is
//   on. It is switched on once so a downloaded theme's background
//   shows in chats; the user can turn it back off afterwards.
//
// LYP premium client-side gates are also opened here (24-hour unsend,
// scroll preview, sticker/emoji premium download entry, message edit,
// sub-profile, silent unsend): exact-allowlist BOOL getters are
// answered YES, and exact known feature-flag keys read YES through
// boolForKey:. This only opens the client side; server-side
// membership/ownership checks may still refuse the actual
// unsend/edit/download. The boolForKey: wrapper never consults
// NSUserDefaults for its own state (cached plain BOOL + re-entry
// guard + exact allowlist), which is the lesson from an earlier
// infinite-recursion crash loop in a sibling tweak. Kill switches:
// set StubLYPDisabled=YES in defaults and relaunch (all gates), or
// StubSilentUnsendDisabled=YES (silent unsend only).
//
// Log export (0.5.4.10): the stub records its own gate hits in
// memory (per-selector/per-class counters, boolForKey:/integerForKey:
// allowlist hits, isSilentUnsend hits, hook-install results) plus a
// timestamped ring buffer of first-hit/install events, and writes a
// plain-text report to Documents/LINE-log-export.txt shortly after
// launch, every 30 seconds, and when the app resigns active. The
// report also lists RUIN*/Stub* defaults (secret-looking values
// masked), a recursive Documents listing, and the contents of small
// text/log files found there. A shake gesture exports and opens the
// share sheet. NSLog itself is NOT captured (hooking it risks
// destabilising the host); only stub events are recorded. Kill
// switch: StubLogExportDisabled=YES in defaults and relaunch.
//
// Voice/video calls can fail immediately with a microphone/speaker
// error (N1) inside a LiveContainer-style host: TCC grants belong to
// the host process, not the guest, and the call flow may never get a
// permission prompt of its own (or the host was denied earlier for a
// different guest). The guest and host Info.plists both declare the
// microphone/camera usage descriptions, so the fix here is to ask
// explicitly once at launch while the UI is visible, log the
// resulting authorization states, and if access is denied, point the
// user at the host app's Settings page (the grant lives there, not
// under the guest's name).

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>
#import <pthread.h>

#pragma mark - Log export: recording (0.5.4.10)

// Recording is deliberately boring: one mutex, two collections, no
// file I/O, no NSUserDefaults, no NSLog from inside the record path,
// so a gate hit can never recurse or block on disk. Events are only
// appended for first hits and install/export milestones, so the ring
// buffer stays a timeline instead of a flood.
static NSString *const kStubVersion = @"0.5.4.10";
static NSString *const kStubLogFileName = @"LINE-log-export.txt";

static atomic_bool gLogExportEnabled = true;
static atomic_bool gLogExportStateLoaded = false;
static NSDate *gStubLaunchDate = nil;

static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary<NSString *, NSNumber *> *gLogCounters = nil;
static NSMutableDictionary<NSString *, NSString *> *gLogLastValues = nil;
static NSMutableDictionary<NSString *, NSMutableSet<NSString *> *>
    *gLogHookedClasses = nil;
static NSMutableArray<NSString *> *gLogEvents = nil;
static const NSUInteger kLogEventCapacity = 300;

// Hook-install statistics, filled by the LYP getter scan.
static atomic_int gLogGetterScanCount = 0;
static atomic_int gLogHookedYesTotal = 0;
static atomic_int gLogHookedNoTotal = 0;
static atomic_int gLogHookedSilentTotal = 0;
static atomic_int gLogExcludedClassCount = 0;
static atomic_long gLogBoolForKeyTotal = 0;
static atomic_long gLogIntegerForKeyTotal = 0;

static BOOL StubLogEnabled(void) {
    return atomic_load(&gLogExportEnabled);
}

static void StubLogLoadState(void) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gLogExportStateLoaded,
                                        &expected, true)) {
        return;
    }
    if (gStubLaunchDate == nil) {
        gStubLaunchDate = [NSDate date];
    }
    // objectForKey: only, same rule as every other kill switch here.
    id v = [[NSUserDefaults standardUserDefaults]
        objectForKey:@"StubLogExportDisabled"];
    if ([v isKindOfClass:[NSNumber class]] && [v boolValue]) {
        atomic_store(&gLogExportEnabled, false);
    }
}

static NSString *StubLogTimestamp(NSDate *date) {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale =
            [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS ZZZ";
    });
    // NSDateFormatter is not thread-safe for concurrent formatting on
    // old systems; callers either hold gLogMutex or accept the lock
    // taken here. Export builds its header outside the mutex, so
    // take it here too (recursive use is avoided by the Locked
    // variant below).
    pthread_mutex_lock(&gLogMutex);
    NSString *result = [formatter stringFromDate:date];
    pthread_mutex_unlock(&gLogMutex);
    return result;
}

// Caller must hold gLogMutex.
static void StubLogAppendEventLocked(NSString *event) {
    if (gLogEvents == nil) {
        gLogEvents = [NSMutableArray array];
    }
    static NSDateFormatter *formatter = nil;
    if (formatter == nil) {
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale =
            [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    }
    [gLogEvents addObject:[NSString stringWithFormat:@"[%@] %@",
        [formatter stringFromDate:[NSDate date]], event]];
    while (gLogEvents.count > kLogEventCapacity) {
        [gLogEvents removeObjectAtIndex:0];
    }
}

static void StubLogEvent(NSString *event) {
    if (!StubLogEnabled() || event.length == 0) {
        return;
    }
    pthread_mutex_lock(&gLogMutex);
    StubLogAppendEventLocked(event);
    pthread_mutex_unlock(&gLogMutex);
}

// category: Y (YES getter), N (NO getter), S (isSilentUnsend),
// B (boolForKey: allowlist), I (integerForKey: allowlist).
static void StubLogRecordHit(NSString *category, NSString *name,
                             NSString *className,
                             NSString *lastValue) {
    if (!StubLogEnabled() || name.length == 0) {
        return;
    }
    NSString *key = className.length > 0
        ? [NSString stringWithFormat:@"%@|%@|%@", category, name,
                                     className]
        : [NSString stringWithFormat:@"%@|%@", category, name];
    pthread_mutex_lock(&gLogMutex);
    if (gLogCounters == nil) {
        gLogCounters = [NSMutableDictionary dictionary];
    }
    long count = gLogCounters[key].longValue + 1;
    gLogCounters[key] = @(count);
    if (lastValue != nil) {
        if (gLogLastValues == nil) {
            gLogLastValues = [NSMutableDictionary dictionary];
        }
        gLogLastValues[key] = lastValue;
    }
    if (count == 1) {
        StubLogAppendEventLocked([NSString stringWithFormat:
            @"first hit %@ %@%@",
            category, name,
            className.length > 0
                ? [NSString stringWithFormat:@" on %@", className]
                : @""]);
    }
    pthread_mutex_unlock(&gLogMutex);
}

static void StubLogRecordHookedClass(NSString *selectorName,
                                     NSString *className) {
    if (!StubLogEnabled() || selectorName.length == 0 ||
        className.length == 0) {
        return;
    }
    pthread_mutex_lock(&gLogMutex);
    if (gLogHookedClasses == nil) {
        gLogHookedClasses = [NSMutableDictionary dictionary];
    }
    NSMutableSet<NSString *> *set = gLogHookedClasses[selectorName];
    if (set == nil) {
        set = [NSMutableSet set];
        gLogHookedClasses[selectorName] = set;
    }
    if (set.count < 64) {
        [set addObject:className];
    }
    pthread_mutex_unlock(&gLogMutex);
}

static NSString *StubLogClassNameForSelf(id self) {
    if (self == nil) {
        return @"(nil)";
    }
    const char *name = class_getName(object_getClass(self));
    return name != NULL ? [NSString stringWithUTF8String:name]
                        : @"(unknown)";
}

// Defined after the LYP section (needs the allowlists and states).
static void StubLogExportNow(NSString *reason);
static void StubLogScheduleExports(void);
static void StubLogInstallShakeHandler(void);

#pragma mark - INVocabulary stub

@interface SiriVocabularyStubObject : NSObject
- (void)setVocabularyStrings:(NSSet<NSString *> *)vocabularyStrings ofType:(NSInteger)type;
@end

@implementation SiriVocabularyStubObject
- (void)setVocabularyStrings:(NSSet<NSString *> *)vocabularyStrings ofType:(NSInteger)type {
    (void)vocabularyStrings;
    (void)type;
}
@end

static id SiriVocabularyStubShared(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    static SiriVocabularyStubObject *stub = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        stub = [[SiriVocabularyStubObject alloc] init];
    });
    return stub;
}

static void SiriVocabularyStubSetStrings(id self, SEL _cmd, id strings, NSInteger type) {
    (void)self;
    (void)_cmd;
    (void)strings;
    (void)type;
}

static atomic_bool gSiriInstalled = false;

static void SiriVocabularyStubInstall(void) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gSiriInstalled, &expected, true)) {
        return;
    }
    Class cls = NSClassFromString(@"INVocabulary");
    if (cls == Nil) {
        void *handle = dlopen("/System/Library/Frameworks/Intents.framework/Intents",
                              RTLD_NOW | RTLD_GLOBAL);
        if (handle != NULL) {
            cls = NSClassFromString(@"INVocabulary");
        }
    }
    if (cls == Nil) {
        atomic_store(&gSiriInstalled, false);
        return;
    }
    Method shared = class_getClassMethod(cls, @selector(sharedVocabulary));
    if (shared != NULL) {
        method_setImplementation(shared, (IMP)SiriVocabularyStubShared);
    }
    Method setter = class_getInstanceMethod(cls, @selector(setVocabularyStrings:ofType:));
    if (setter != NULL) {
        method_setImplementation(setter, (IMP)SiriVocabularyStubSetStrings);
    }
    NSLog(@"[SiriVocabularyStub] INVocabulary entry points neutralized");
}

#pragma mark - Real app version reporting

static NSString *const kRealShortVersion = @"26.19.0";
static NSString *const kRealBundleVersion = @"2026.1123.1648";
static NSString *const kLineBundleID = @"jp.naver.line";

typedef NSDictionary *(*InfoDictIMP)(id, SEL);
typedef id (*ObjectForKeyIMP)(id, SEL, NSString *);

static InfoDictIMP gOrigInfoDictionary = NULL;
static InfoDictIMP gOrigLocalizedInfoDictionary = NULL;
static ObjectForKeyIMP gOrigObjectForInfoDictionaryKey = NULL;
// The identity bundle subclass (if present) overrides the same three
// methods to present the guest app's identity inside the host process,
// so it is wrapped separately; wrapping only NSBundle would be
// bypassed by subclass instances.
static Class gIdentityBundleClass = Nil;
static InfoDictIMP gOrigIdentityInfoDictionary = NULL;
static InfoDictIMP gOrigIdentityLocalizedInfoDictionary = NULL;
static ObjectForKeyIMP gOrigIdentityObjectForInfoDictionaryKey = NULL;
static pthread_mutex_t gVersionHookMutex = PTHREAD_MUTEX_INITIALIZER;
static __thread BOOL gInVersionHook = NO;

static BOOL IsLineBundlePath(NSBundle *bundle) {
    NSString *path = bundle.bundlePath;
    return path != nil && [path.lastPathComponent isEqualToString:@"LINE.app"];
}

static BOOL IsLineBundle(NSBundle *bundle) {
    if (IsLineBundlePath(bundle)) {
        return YES;
    }
    if (gIdentityBundleClass != Nil &&
        [bundle isKindOfClass:gIdentityBundleClass]) {
        return YES;
    }
    if (gInVersionHook) {
        return NO;
    }
    gInVersionHook = YES;
    NSString *bid = nil;
    @try {
        bid = bundle.bundleIdentifier;
    } @catch (__unused NSException *exception) {
    }
    gInVersionHook = NO;
    return [bid isEqualToString:kLineBundleID];
}

static NSDictionary *PatchedInfoDictionary(NSBundle *bundle,
                                           NSDictionary *dict,
                                           BOOL onlyExistingKeys) {
    if (dict == nil) {
        return dict;
    }
    BOOL isLine = IsLineBundlePath(bundle) ||
        (gIdentityBundleClass != Nil &&
         [bundle isKindOfClass:gIdentityBundleClass]) ||
        [dict[@"CFBundleIdentifier"] isEqualToString:kLineBundleID];
    if (!isLine) {
        return dict;
    }
    BOOL hasShort = dict[@"CFBundleShortVersionString"] != nil;
    BOOL hasBuild = dict[@"CFBundleVersion"] != nil;
    if ((!hasShort || [dict[@"CFBundleShortVersionString"]
                           isEqual:kRealShortVersion]) &&
        (!hasBuild || [dict[@"CFBundleVersion"]
                           isEqual:kRealBundleVersion]) &&
        (onlyExistingKeys || (hasShort && hasBuild))) {
        return dict;
    }
    NSMutableDictionary *patched = [dict mutableCopy];
    if (!onlyExistingKeys || hasShort) {
        patched[@"CFBundleShortVersionString"] = kRealShortVersion;
    }
    if (!onlyExistingKeys || hasBuild) {
        patched[@"CFBundleVersion"] = kRealBundleVersion;
    }
    return [patched copy];
}

static InfoDictIMP OrigInfoDictIMP(id self, BOOL localized) {
    if (!gInVersionHook && gIdentityBundleClass != Nil &&
        [self isKindOfClass:gIdentityBundleClass]) {
        InfoDictIMP identity = localized
            ? gOrigIdentityLocalizedInfoDictionary
            : gOrigIdentityInfoDictionary;
        if (identity != NULL) {
            return identity;
        }
    }
    return localized ? gOrigLocalizedInfoDictionary
                     : gOrigInfoDictionary;
}

static NSDictionary *StubInfoDictionary(id self, SEL _cmd) {
    InfoDictIMP orig = OrigInfoDictIMP(self, NO);
    if (orig == NULL) {
        return nil;
    }
    BOOL wasInHook = gInVersionHook;
    gInVersionHook = YES;
    NSDictionary *dict = orig(self, _cmd);
    NSDictionary *patched =
        PatchedInfoDictionary((NSBundle *)self, dict, NO);
    gInVersionHook = wasInHook;
    return patched;
}

static NSDictionary *StubLocalizedInfoDictionary(id self, SEL _cmd) {
    InfoDictIMP orig = OrigInfoDictIMP(self, YES);
    if (orig == NULL) {
        return nil;
    }
    BOOL wasInHook = gInVersionHook;
    gInVersionHook = YES;
    NSDictionary *dict = orig(self, _cmd);
    NSDictionary *patched =
        PatchedInfoDictionary((NSBundle *)self, dict, YES);
    gInVersionHook = wasInHook;
    return patched;
}

static id StubObjectForInfoDictionaryKey(id self, SEL _cmd, NSString *key) {
    if (!gInVersionHook) {
        if ([key isEqualToString:@"CFBundleShortVersionString"] &&
            IsLineBundle((NSBundle *)self)) {
            return kRealShortVersion;
        }
        if ([key isEqualToString:@"CFBundleVersion"] &&
            IsLineBundle((NSBundle *)self)) {
            return kRealBundleVersion;
        }
    }
    ObjectForKeyIMP orig = NULL;
    if (!gInVersionHook && gIdentityBundleClass != Nil &&
        [self isKindOfClass:gIdentityBundleClass] &&
        gOrigIdentityObjectForInfoDictionaryKey != NULL) {
        orig = gOrigIdentityObjectForInfoDictionaryKey;
    } else {
        orig = gOrigObjectForInfoDictionaryKey;
    }
    return orig != NULL ? orig(self, _cmd, key) : nil;
}

static BOOL ClassDefinesMethod(Class cls, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) {
            found = YES;
            break;
        }
    }
    free(methods);
    return found;
}

// Wraps the current implementations. Safe to call repeatedly: if
// another tweak installs its own override after us, a later call wraps
// that instead, keeping the version answer outermost. Our own IMP is
// never stored as an original, so this cannot recurse into itself.
static void InstallVersionHooks(void) {
    pthread_mutex_lock(&gVersionHookMutex);
    Class cls = [NSBundle class];
    Method method;

    method = class_getInstanceMethod(cls, @selector(infoDictionary));
    if (method != NULL &&
        method_getImplementation(method) != (IMP)StubInfoDictionary) {
        gOrigInfoDictionary =
            (InfoDictIMP)method_getImplementation(method);
        method_setImplementation(method, (IMP)StubInfoDictionary);
    }
    method = class_getInstanceMethod(cls,
                                     @selector(localizedInfoDictionary));
    if (method != NULL && method_getImplementation(method) !=
                              (IMP)StubLocalizedInfoDictionary) {
        gOrigLocalizedInfoDictionary =
            (InfoDictIMP)method_getImplementation(method);
        method_setImplementation(method,
                                 (IMP)StubLocalizedInfoDictionary);
    }
    method = class_getInstanceMethod(cls,
                                     @selector(objectForInfoDictionaryKey:));
    if (method != NULL && method_getImplementation(method) !=
                              (IMP)StubObjectForInfoDictionaryKey) {
        gOrigObjectForInfoDictionaryKey =
            (ObjectForKeyIMP)method_getImplementation(method);
        method_setImplementation(method,
                                 (IMP)StubObjectForInfoDictionaryKey);
    }

    Class identity = NSClassFromString(@"RUINIdentityBundle");
    if (identity != Nil) {
        gIdentityBundleClass = identity;
        if (ClassDefinesMethod(identity, @selector(infoDictionary))) {
            method = class_getInstanceMethod(identity,
                                             @selector(infoDictionary));
            if (method != NULL && method_getImplementation(method) !=
                                      (IMP)StubInfoDictionary) {
                gOrigIdentityInfoDictionary =
                    (InfoDictIMP)method_getImplementation(method);
                method_setImplementation(method,
                                         (IMP)StubInfoDictionary);
            }
        }
        if (ClassDefinesMethod(identity,
                               @selector(localizedInfoDictionary))) {
            method = class_getInstanceMethod(
                identity, @selector(localizedInfoDictionary));
            if (method != NULL && method_getImplementation(method) !=
                                      (IMP)StubLocalizedInfoDictionary) {
                gOrigIdentityLocalizedInfoDictionary =
                    (InfoDictIMP)method_getImplementation(method);
                method_setImplementation(
                    method, (IMP)StubLocalizedInfoDictionary);
            }
        }
        if (ClassDefinesMethod(identity,
                               @selector(objectForInfoDictionaryKey:))) {
            method = class_getInstanceMethod(
                identity, @selector(objectForInfoDictionaryKey:));
            if (method != NULL && method_getImplementation(method) !=
                                      (IMP)StubObjectForInfoDictionaryKey) {
                gOrigIdentityObjectForInfoDictionaryKey =
                    (ObjectForKeyIMP)method_getImplementation(method);
                method_setImplementation(
                    method, (IMP)StubObjectForInfoDictionaryKey);
            }
        }
    }
    pthread_mutex_unlock(&gVersionHookMutex);
}

#pragma mark - Primary-device login pinning

static NSString *const kSecondaryLoginEnabledKey = @"RUINSecondaryLoginEnabled";

typedef void (*SetBoolIMP)(id, SEL, BOOL, NSString *);
typedef void (*SetObjectIMP)(id, SEL, id, NSString *);
typedef void (*ViewDidAppearIMP)(id, SEL, BOOL);
typedef void (*ViewDidLoadIMP)(id, SEL);

static SetBoolIMP gOrigSetBool = NULL;
static SetObjectIMP gOrigSetObject = NULL;
static ViewDidAppearIMP gOrigSecondaryViewDidAppear = NULL;
static ViewDidAppearIMP gOrigSecondaryViewWillAppear = NULL;
static ViewDidLoadIMP gOrigSecondaryViewDidLoad = NULL;
static atomic_bool gWriteHooksInstalled = false;
static atomic_bool gRedirectAttempted = false;
static atomic_bool gSecondaryHookInstalled = false;

static void PinSecondaryLoginOff(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (gOrigSetBool != NULL) {
        gOrigSetBool(defaults, @selector(setBool:forKey:), NO, kSecondaryLoginEnabledKey);
    } else {
        [defaults setBool:NO forKey:kSecondaryLoginEnabledKey];
    }
}

static void StubSetBool(id self, SEL _cmd, BOOL value, NSString *key) {
    if ([key isEqualToString:kSecondaryLoginEnabledKey]) {
        value = NO;
    }
    if (gOrigSetBool != NULL) {
        gOrigSetBool(self, _cmd, value, key);
    }
}

static void StubSetObject(id self, SEL _cmd, id value, NSString *key) {
    if ([key isEqualToString:kSecondaryLoginEnabledKey]) {
        value = @NO;
    }
    if (gOrigSetObject != NULL) {
        gOrigSetObject(self, _cmd, value, key);
    }
}

static void InstallWriteHooks(void) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gWriteHooksInstalled, &expected, true)) {
        return;
    }
    Class cls = [NSUserDefaults class];
    Method setBool = class_getInstanceMethod(cls, @selector(setBool:forKey:));
    if (setBool != NULL) {
        gOrigSetBool = (SetBoolIMP)method_getImplementation(setBool);
        method_setImplementation(setBool, (IMP)StubSetBool);
    }
    Method setObject = class_getInstanceMethod(cls, @selector(setObject:forKey:));
    if (setObject != NULL) {
        gOrigSetObject = (SetObjectIMP)method_getImplementation(setObject);
        method_setImplementation(setObject, (IMP)StubSetObject);
    }
}


static void HideBackToPrimaryButtons(UIView *view) {
    for (UIView *sub in [view.subviews copy]) {
        if ([sub isKindOfClass:[UIButton class]]) {
            UIButton *button = (UIButton *)sub;
            NSString *title = button.currentTitle ?: button.titleLabel.text ?: @"";
            NSString *label = button.accessibilityLabel ?: @"";
            if ([title containsString:@"通常ログインに戻る"] ||
                [label containsString:@"通常ログインに戻る"] ||
                [title containsString:@"Back to Standard"] ||
                [title containsString:@"Back to Primary"]) {
                button.hidden = YES;
                [button removeFromSuperview];
                continue;
            }
        }
        HideBackToPrimaryButtons(sub);
    }
}


static BOOL IsSecondaryLoginTitle(NSString *text) {
    if (text.length == 0) return NO;
    return [text containsString:@"サブ端末ログイン"] ||
           [text containsString:@"サブ端末でログイン"] ||
           [text containsString:@"Secondary Device Login"] ||
           [text containsString:@"Log In as Secondary"] ||
           [text containsString:@"Login as Secondary"];
}

static void HideSecondaryLoginButtons(UIView *view) {
    for (UIView *sub in [view.subviews copy]) {
        if ([sub isKindOfClass:[UIButton class]]) {
            UIButton *button = (UIButton *)sub;
            NSString *title = button.currentTitle ?: button.titleLabel.text ?: @"";
            NSString *label = button.accessibilityLabel ?: @"";
            if (IsSecondaryLoginTitle(title) || IsSecondaryLoginTitle(label)) {
                button.hidden = YES;
                button.userInteractionEnabled = NO;
                [button removeFromSuperview];
                NSLog(@"[SiriVocabularyStub] removed secondary login button");
                continue;
            }
        }
        HideSecondaryLoginButtons(sub);
    }
}

static void ScanWindowsForSecondaryLoginButton(void) {
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        HideSecondaryLoginButtons(window);
    }
}

static void StartSecondaryButtonScanner(void) {
    // The welcome screen is built after launch and may be rebuilt on
    // login-state changes, so scan briefly and repeatedly. This only
    // touches buttons whose title is the secondary-login entry.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        for (int i = 0; i < 40; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.5 * i * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                ScanWindowsForSecondaryLoginButton();
            });
        }
    });
}

static void RedirectToPrimaryLogin(UIViewController *vc) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gRedirectAttempted, &expected, true)) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!vc.isViewLoaded || vc.view.window == nil) {
            return;
        }
        HideBackToPrimaryButtons(vc.view);
        SEL native = NSSelectorFromString(@"showPrimaryDeviceLoginButtonPressed");
        if ([vc respondsToSelector:native]) {
            NSLog(@"[SiriVocabularyStub] secondary login screen shown; driving primary login transition");
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [vc performSelector:native withObject:nil];
#pragma clang diagnostic pop
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!vc.isViewLoaded || vc.view.window == nil) {
                return;
            }
            HideBackToPrimaryButtons(vc.view);
            SEL back = NSSelectorFromString(@"ruin_backToPrimaryLogin");
            if ([vc respondsToSelector:back]) {
                NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
                if (gOrigSetBool != NULL) {
                    gOrigSetBool(defaults, @selector(setBool:forKey:), YES,
                                 kSecondaryLoginEnabledKey);
                }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [vc performSelector:back withObject:nil];
#pragma clang diagnostic pop
                PinSecondaryLoginOff();
            }
            // The screen was hidden before it appeared to avoid a
            // visible flash. If the transition did not happen, give
            // the screen back instead of leaving an invisible UI.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (vc.isViewLoaded && vc.view.window != nil) {
                    vc.view.alpha = 1.0;
                }
            });
        });
    });
}

static void StubSecondaryViewDidLoad(id self, SEL _cmd) {
    if (gOrigSecondaryViewDidLoad != NULL) {
        gOrigSecondaryViewDidLoad(self, _cmd);
    }
    // Hide before the screen can appear so the secondary login UI
    // does not flash on launch. Restored by RedirectToPrimaryLogin
    // if the primary-login transition does not happen.
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded) {
        vc.view.alpha = 0.0;
    }
}

static void StubSecondaryViewWillAppear(id self, SEL _cmd, BOOL animated) {
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded) {
        vc.view.alpha = 0.0;
    }
    if (gOrigSecondaryViewWillAppear != NULL) {
        gOrigSecondaryViewWillAppear(self, _cmd, animated);
    }
}

static void StubSecondaryViewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (gOrigSecondaryViewDidAppear != NULL) {
        gOrigSecondaryViewDidAppear(self, _cmd, animated);
    }
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded) {
        vc.view.alpha = 0.0;
        HideBackToPrimaryButtons(vc.view);
    }
    RedirectToPrimaryLogin(vc);
}

// Only mutate a method if this class defines it itself. If it is
// inherited, add an override on this class instead so
// UIViewController's own implementation stays untouched.
static void WrapSecondaryMethod(Class cls, SEL selector, IMP replacement,
                                IMP *origStorage) {
    Method m = class_getInstanceMethod(cls, selector);
    if (m == NULL || method_getImplementation(m) == replacement) {
        return;
    }
    *origStorage = method_getImplementation(m);
    if (ClassDefinesMethod(cls, selector)) {
        method_setImplementation(m, replacement);
    } else {
        class_addMethod(cls, selector, replacement,
                        method_getTypeEncoding(m));
    }
}

static void InstallSecondaryScreenHook(void) {
    if (atomic_load(&gSecondaryHookInstalled)) {
        return;
    }
    NSArray<NSString *> *names = @[
        @"_TtC20LineSecondaryLoginUI28SecondaryLoginViewController",
        @"SecondaryLoginViewController",
    ];
    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (cls == Nil) {
            continue;
        }
        WrapSecondaryMethod(cls, @selector(viewDidLoad),
                            (IMP)StubSecondaryViewDidLoad,
                            (IMP *)&gOrigSecondaryViewDidLoad);
        WrapSecondaryMethod(cls, @selector(viewWillAppear:),
                            (IMP)StubSecondaryViewWillAppear,
                            (IMP *)&gOrigSecondaryViewWillAppear);
        WrapSecondaryMethod(cls, @selector(viewDidAppear:),
                            (IMP)StubSecondaryViewDidAppear,
                            (IMP *)&gOrigSecondaryViewDidAppear);
        NSLog(@"[SiriVocabularyStub] secondary login screen hook installed on %@", name);
        atomic_store(&gSecondaryHookInstalled, true);
        return;
    }
}

static void InstallPrimaryLoginPinning(void) {
    InstallWriteHooks();
    PinSecondaryLoginOff();
    InstallSecondaryScreenHook();
    dispatch_async(dispatch_get_main_queue(), ^{
        StartSecondaryButtonScanner();
    });
}

#pragma mark - Chat screen repairs

static NSString *const kThemeBackgroundPhoneKey = @"RUINInterfaceThemeBackgroundPhone";
static NSString *const kThemeBackgroundForcedMarker = @"StubThemeBackgroundForced546";

static void EnableThemeBackgroundOnce(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:kThemeBackgroundForcedMarker]) {
        return;
    }
    [defaults setBool:YES forKey:kThemeBackgroundPhoneKey];
    [defaults setBool:YES forKey:kThemeBackgroundForcedMarker];
    NSLog(@"[SiriVocabularyStub] theme background setting enabled");
}

static BOOL IsSendButtonLabel(NSString *text) {
    if (text.length == 0) return NO;
    return [text containsString:@"送信"] ||
           [text isEqualToString:@"Send"] ||
           [text containsString:@"Send message"];
}

static BOOL IsVoiceButtonLabel(NSString *text) {
    if (text.length == 0) return NO;
    return [text containsString:@"音声"] ||
           [text containsString:@"ボイス"] ||
           [text containsString:@"マイク"] ||
           [text containsString:@"Voice"] ||
           [text containsString:@"Microphone"];
}

static BOOL IsInputBarButton(UIView *view) {
    NSString *name = NSStringFromClass([view class]);
    return [name hasSuffix:@"ChatInputBarButton"];
}

static void ForceViewVisible(UIView *view) {
    // Call UIView's own implementations directly so a subclass
    // setHidden:/setAlpha: override cannot re-hide the button.
    typedef void (*SetHiddenIMP)(id, SEL, BOOL);
    typedef void (*SetAlphaIMP)(id, SEL, CGFloat);
    SetHiddenIMP setHidden = (SetHiddenIMP)class_getMethodImplementation(
        [UIView class], @selector(setHidden:));
    SetAlphaIMP setAlpha = (SetAlphaIMP)class_getMethodImplementation(
        [UIView class], @selector(setAlpha:));
    if (setHidden != NULL) setHidden(view, @selector(setHidden:), NO);
    if (setAlpha != NULL) setAlpha(view, @selector(setAlpha:), 1.0);
    view.userInteractionEnabled = YES;
}

static void RepairSendButtonsInView(UIView *view, UIWindow *window) {
    for (UIView *sub in [view.subviews copy]) {
        if ([sub isKindOfClass:[UIButton class]]) {
            UIButton *button = (UIButton *)sub;
            NSString *label = button.accessibilityLabel ?: @"";
            NSString *title = button.currentTitle ?: @"";
            BOOL sendLabelled = IsSendButtonLabel(label) ||
                                IsSendButtonLabel(title);
            BOOL inputBarButton = IsInputBarButton(button);
            CGRect frameInWindow = [button convertRect:button.bounds
                                                toView:window];
            BOOL nearBottom = frameInWindow.origin.y +
                                  frameInWindow.size.height >
                              window.bounds.size.height - 160.0;
            BOOL rightSide = frameInWindow.origin.x +
                                 frameInWindow.size.width / 2.0 >
                             window.bounds.size.width * 0.45;
            if (sendLabelled ||
                (inputBarButton && nearBottom && rightSide &&
                 !IsVoiceButtonLabel(label) &&
                 (button.hidden || button.alpha < 0.05))) {
                if (button.hidden || button.alpha < 0.05) {
                    ForceViewVisible(button);
                    NSLog(@"[SiriVocabularyStub] send button restored (label=%@)",
                          label);
                }
                if (sendLabelled && button.currentImage == nil &&
                    button.currentTitle.length == 0) {
                    UIImage *image = [UIImage systemImageNamed:@"paperplane.fill"];
                    if (image != nil) {
                        [button setImage:image forState:UIControlStateNormal];
                        NSLog(@"[SiriVocabularyStub] send button image restored");
                    }
                }
            }
        }
        RepairSendButtonsInView(sub, window);
    }
}

static void SendButtonGuardianTick(void) {
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.hidden || window.alpha < 0.05) continue;
        RepairSendButtonsInView(window, window);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
        SendButtonGuardianTick();
    });
}

static void StartSendButtonGuardian(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            SendButtonGuardianTick();
        });
    });
}

#pragma mark - LYP premium client-side gates

// Evidence (LINE 26.19.0 binary strings, docs/ANALYSIS.md):
// - 24h unsend: supportsPremiumUnsend / isPremiumUnsendEnabled,
//   IsPremiumUnsendEnabledKey, MessageUnsendPremiumTimeLimitKey vs
//   MessageUnsendTimeLimitKey, isWithinUnsendableTimeLimit. The
//   client picks the premium time limit when the premium gate is
//   open; the server can still reject with unsendTimeLimitExceeded.
// - Scroll preview: LineScrollPreview module, scrollPreviewEnabled,
//   ScrollPreviewSettingsKey, DefaultScrollPreviewPolicy.
// - Sticker premium: isStickerPremiumEnabled,
//   isStickerPremiumBasicEligible, IsStickerPremiumEnabledKey,
//   PremiumStickerPackageAvailabilityManager. Download ownership
//   (MyPremiumStickers) is server-side and may still refuse.
// - 0.5.4.9 additions, all exact strings verified in the LINE
//   26.19.0 binary (2026-12-19):
//   * Emoji premium is part of sticker premium (no separate
//     isEmojiPremium gate exists; strings show
//     category.premiumsticker.emojicount, settings.stickers.
//     premium.tab.emoji, OwnedSubscribedSticker/Sticon). Added
//     hasActiveStickerPremiumSubscription / isStickersPremiumEnabled
//     / hasValidPremiumSubscription /
//     isUserProfilePremiumBenefitEnabled.
//   * Message edit: isLabsMessageEditEnabled(+Settings),
//     RawPremiumMessageEditEnabledKey(+MarkEntry),
//     IsLabsMessageEditEnabledKey, and the time-limit keys
//     MessageEditTimeLimitChatKey / MessageEditTimeLimitKeepMemoKey
//     (plus MessageUnsendPremiumTimeLimitKey) via integerForKey:.
//   * Sub-profile: canUseSubProfile, isAllowedToManageSubProfiles,
//     isSubProfileEnabled / EntryPointEnabled /
//     GroupChatCreateEnabled / MenuVisible,
//     isShowCreateSubProfileButton. No IsLYPSubProfileEnabledKey
//     flag key exists in the binary, so none is added. Creation
//     itself is server-side and may still refuse.
//   * Silent (trace-less) unsend: LineSilentlyUnsendMessageRequest
//     and the ObjC property isSilentUnsend (TB,N,GisSilentUnsend)
//     plus silentlyUnsendable and RawPremiumUnsendEnabledKey exist.
//     isSilentUnsend is answered YES by a dedicated IMP so every
//     unsend attempts the silent route; the binary also contains
//     silentUnsendFellBackToNormalUnsend, i.e. the client can fall
//     back to a normal unsend if the server refuses. Whether the
//     other side sees no trace is ultimately server behaviour and
//     is NOT verified here. Kill switch: StubSilentUnsendDisabled.
static atomic_bool gLYPEnabled = true;
static atomic_bool gLYPStateLoaded = false;

static BOOL LYPEnabled(void) {
    bool expected = false;
    if (atomic_compare_exchange_strong(&gLYPStateLoaded, &expected, true)) {
        // Read via objectForKey: only, before/without the boolForKey:
        // wrapper ever being consulted for our own state.
        id v = [[NSUserDefaults standardUserDefaults]
            objectForKey:@"StubLYPDisabled"];
        if ([v isKindOfClass:[NSNumber class]] && [v boolValue]) {
            atomic_store(&gLYPEnabled, false);
        }
        NSLog(@"[SiriVocabularyStub] LYP client gates %@",
              atomic_load(&gLYPEnabled) ? @"enabled" : @"disabled");
    }
    return atomic_load(&gLYPEnabled);
}

static NSArray<NSString *> *LYPYesSelectors(void) {
    return @[
        @"isPremium", @"isPremiumUser", @"isPremiumActive",
        @"isPremiumAvailable", @"isPremiumEnabled",
        @"isPremiumFeatureEnabled", @"isPremiumBenefitEligible",
        @"isPremiumBackupEnabled", @"isPremiumBackupActive",
        @"isPremiumBackupBenefitIncluded", @"isPremiumBackupESCEnabled",
        @"isPremiumAlbumFeatureEnabled", @"isPremiumMuteMessage",
        @"isPremiumMuteMessageEnabled", @"isPremiumUnsendEnabled",
        @"isPremiumBlockEnabled", @"isPremiumBlockFeatureEnabled",
        @"isPremiumFontEligible", @"isPremiumFontEnabled",
        @"isPremiumSupported", @"isLYPPremiumSubscribed",
        @"isLYPMembershipActive", @"isLYPPremiumFeatureEnabled",
        @"isLYPSubProfileEnabled", @"isLYPPremiumAppIconEnabled",
        @"isLYPAgreementEnabled", @"supportsPremiumUnsend",
        @"supportsMessageEdit", @"isMuteMessageAvailable",
        @"isSilentMessageAvailable", @"isSilentMessageEnabled",
        @"isAlbumPremiumEnabled", @"isPremiumEntryEnabled",
        @"isPremiumLiteEntryEnjoyEnabled", @"isValidPremiumUser",
        @"isStickerPremiumEnabled", @"isStickerPremiumBasicEligible",
        @"scrollPreviewEnabled",
        // 0.5.4.9: sticker/emoji premium, sub-profile, message edit,
        // silent unsend availability (exact strings, see above).
        @"hasActiveStickerPremiumSubscription",
        @"isStickersPremiumEnabled", @"hasValidPremiumSubscription",
        @"isUserProfilePremiumBenefitEnabled",
        @"canUseSubProfile", @"isAllowedToManageSubProfiles",
        @"isSubProfileEnabled", @"isSubProfileEntryPointEnabled",
        @"isSubProfileGroupChatCreateEnabled",
        @"isSubProfileMenuVisible", @"isShowCreateSubProfileButton",
        @"isLabsMessageEditEnabled",
        @"isLabsMessageEditSettingsEnabled",
        @"silentlyUnsendable",
    ];
}

static NSArray<NSString *> *LYPNoSelectors(void) {
    return @[
        @"isPremiumBadgeHidden", @"isPremiumStatusExpired",
        @"isPremiumSubscriptionCancelled", @"isPremiumBlocked",
    ];
}

// Exact feature-flag keys answered YES via boolForKey:. No substring
// matching, ever.
static NSSet<NSString *> *LYPFlagKeys(void) {
    static NSSet<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSSet setWithArray:@[
            @"IsPremiumUnsendEnabledKey",
            @"IsPremiumMuteMessageEnabledKey",
            @"IsPremiumMessageEditEnabledKey",
            @"IsPremiumMessageEditMarkEntryEnabledKey",
            @"IsPremiumBackupEnabledKey",
            @"IsPremiumMessageSchedulingEnabledKey",
            @"IsLYPPremiumAppIconEnabledKey",
            @"IsLYPAgreementEnabledKey",
            @"IsLYPLiteEnjoyEntryEnabledKey",
            @"RawPremiumMuteMessageEnabledKey",
            @"IsStickerPremiumEnabledKey",
            @"ScrollPreviewSettingsKey",
            // 0.5.4.9 additions (exact strings, see above).
            @"RawPremiumUnsendEnabledKey",
            @"RawPremiumMessageEditEnabledKey",
            @"RawPremiumMessageEditMarkEntryEnabledKey",
            @"IsLabsMessageEditEnabledKey",
            @"PremiumFeatureEnabledKey",
        ]];
    });
    return keys;
}

static BOOL LYPReturnYES(id self, SEL _cmd) {
    StubLogRecordHit(@"Y", NSStringFromSelector(_cmd),
                     StubLogClassNameForSelf(self), nil);
    return YES;
}

static BOOL LYPReturnNO(id self, SEL _cmd) {
    StubLogRecordHit(@"N", NSStringFromSelector(_cmd),
                     StubLogClassNameForSelf(self), nil);
    return NO;
}

// Silent unsend has its own kill switch so it can be turned off
// without disabling every LYP gate. State is cached in an atomic at
// install time; the IMP itself never touches NSUserDefaults.
static atomic_bool gSilentUnsendEnabled = true;
static atomic_bool gSilentUnsendStateLoaded = false;

static void LYPloadSilentUnsendState(void) {
    bool expected = false;
    if (atomic_compare_exchange_strong(&gSilentUnsendStateLoaded,
                                       &expected, true)) {
        id v = [[NSUserDefaults standardUserDefaults]
            objectForKey:@"StubSilentUnsendDisabled"];
        if ([v isKindOfClass:[NSNumber class]] && [v boolValue]) {
            atomic_store(&gSilentUnsendEnabled, false);
        }
        NSLog(@"[SiriVocabularyStub] silent unsend %@",
              atomic_load(&gSilentUnsendEnabled) ? @"enabled"
                                                 : @"disabled");
    }
}

static BOOL LYPReturnSilentUnsend(id self, SEL _cmd) {
    BOOL result = atomic_load(&gSilentUnsendEnabled) ? YES : NO;
    StubLogRecordHit(@"S", NSStringFromSelector(_cmd),
                     StubLogClassNameForSelf(self),
                     result ? @"returned YES" : @"returned NO "
                     @"(kill switch)");
    return result;
}

static BOOL LYPIsBoolGetter(Method m) {
    char *t = method_copyReturnType(m);
    BOOL ok = (t != NULL && t[0] == 'B');
    if (t != NULL) free(t);
    return ok && method_getNumberOfArguments(m) == 2;
}

static BOOL LYPIsExcludedClassName(NSString *cn) {
    static NSArray<NSString *> *prefixes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        prefixes = @[@"NS", @"UI", @"CA", @"WK", @"_", @"AV", @"MK",
                     @"SK", @"PH", @"CL", @"CI", @"MTL", @"CF", @"OS_",
                     @"SwiftUI", @"Combine", @"Foundation", @"UIKit",
                     @"RUIN", @"SiriVocabulary", @"K2"];
    });
    for (NSString *pfx in prefixes) {
        if ([cn hasPrefix:pfx]) return YES;
    }
    return NO;
}

static int LYPWrapGettersOnClass(Class cls, NSString *displayName,
                                 NSSet<NSString *> *yesSet,
                                 NSSet<NSString *> *noSet, int *outNo,
                                 int *outSilent) {
    int hookedYes = 0;
    unsigned int mc = 0;
    Method *methods = class_copyMethodList(cls, &mc);
    for (unsigned int j = 0; j < mc; j++) {
        NSString *sn = NSStringFromSelector(method_getName(methods[j]));
        BOOL isSilent = [sn isEqualToString:@"isSilentUnsend"];
        BOOL isYes = isSilent || [yesSet containsObject:sn];
        BOOL isNo = !isYes && [noSet containsObject:sn];
        if (!isYes && !isNo) continue;
        if (!LYPIsBoolGetter(methods[j])) continue;
        IMP target = isSilent ? (IMP)LYPReturnSilentUnsend
                              : (IMP)(isYes ? LYPReturnYES : LYPReturnNO);
        if (method_getImplementation(methods[j]) == target) continue;
        method_setImplementation(methods[j], target);
        StubLogRecordHookedClass(sn, displayName);
        if (isSilent) (*outSilent)++;
        else if (isYes) hookedYes++;
        else (*outNo)++;
    }
    if (methods != NULL) free(methods);
    return hookedYes;
}

static void LYPInstallGetterHooks(void) {
    if (!LYPEnabled()) return;
    NSSet<NSString *> *yesSet =
        [NSSet setWithArray:LYPYesSelectors()];
    NSSet<NSString *> *noSet =
        [NSSet setWithArray:LYPNoSelectors()];
    int n = objc_getClassList(NULL, 0);
    if (n <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (unsigned)n);
    objc_getClassList(classes, n);
    int hookedYes = 0, hookedNo = 0, hookedSilent = 0, skipped = 0;
    for (int i = 0; i < n; i++) {
        NSString *cn = NSStringFromClass(classes[i]);
        if (LYPIsExcludedClassName(cn)) {
            skipped++;
            continue;
        }
        hookedYes += LYPWrapGettersOnClass(classes[i], cn, yesSet,
                                           noSet, &hookedNo,
                                           &hookedSilent);
        Class meta = object_getClass(classes[i]);
        if (meta != Nil) {
            hookedYes += LYPWrapGettersOnClass(
                meta, [@"+" stringByAppendingString:cn], yesSet, noSet,
                &hookedNo, &hookedSilent);
        }
    }
    free(classes);
    atomic_fetch_add(&gLogGetterScanCount, 1);
    atomic_fetch_add(&gLogHookedYesTotal, hookedYes);
    atomic_fetch_add(&gLogHookedNoTotal, hookedNo);
    atomic_fetch_add(&gLogHookedSilentTotal, hookedSilent);
    atomic_store(&gLogExcludedClassCount, skipped);
    StubLogEvent([NSString stringWithFormat:
        @"getter scan #%d: newly hooked YES=%d NO=%d silent=%d "
        @"(cumulative YES=%d NO=%d silent=%d, excluded classes=%d)",
        atomic_load(&gLogGetterScanCount), hookedYes, hookedNo,
        hookedSilent, atomic_load(&gLogHookedYesTotal),
        atomic_load(&gLogHookedNoTotal),
        atomic_load(&gLogHookedSilentTotal), skipped]);
    NSLog(@"[SiriVocabularyStub] LYP getter hooks: YES=%d NO=%d "
          @"(excluded classes=%d)", hookedYes, hookedNo, skipped);
}

typedef BOOL (*BoolForKeyIMP)(id, SEL, NSString *);
static BoolForKeyIMP gOrigBoolForKey = NULL;
static atomic_bool gBoolForKeyHookInstalled = false;
static __thread BOOL gInBoolForKeyHook = NO;

static BOOL StubBoolForKey(id self, SEL _cmd, NSString *key) {
    // Never consult NSUserDefaults here: cached atomic state, exact
    // allowlist, type check, re-entry guard. This is the recursion
    // lesson from the sibling tweak's crash loop.
    if (!gInBoolForKeyHook) {
        atomic_fetch_add(&gLogBoolForKeyTotal, 1);
    }
    if (!gInBoolForKeyHook && atomic_load(&gLYPEnabled) &&
        [key isKindOfClass:[NSString class]] &&
        ![key hasPrefix:@"Stub"] &&
        [LYPFlagKeys() containsObject:key]) {
        StubLogRecordHit(@"B", key, nil, @"returned YES");
        return YES;
    }
    if (gOrigBoolForKey != NULL) {
        BOOL wasInHook = gInBoolForKeyHook;
        gInBoolForKeyHook = YES;
        BOOL result = gOrigBoolForKey(self, _cmd, key);
        gInBoolForKeyHook = wasInHook;
        return result;
    }
    return NO;
}

static void LYPInstallBoolForKeyHook(void) {
    if (!LYPEnabled()) return;
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gBoolForKeyHookInstalled,
                                        &expected, true)) {
        return;
    }
    Class cls = [NSUserDefaults class];
    Method m = class_getInstanceMethod(cls, @selector(boolForKey:));
    if (m != NULL &&
        method_getImplementation(m) != (IMP)StubBoolForKey) {
        gOrigBoolForKey = (BoolForKeyIMP)method_getImplementation(m);
        method_setImplementation(m, (IMP)StubBoolForKey);
        NSLog(@"[SiriVocabularyStub] LYP boolForKey allowlist hook installed");
    }
}

// Time-limit keys (message edit / premium unsend) are integers, not
// bools, so they get their own exact-allowlist integerForKey: hook.
// The answer is max(original, 86400): if the stored unit is seconds
// this opens a 24h window; if it is a larger unit (e.g. ms) the
// original value is never shrunk. Same rules as boolForKey: cached
// atomic state, exact allowlist, re-entry guard, and the wrapper
// never consults NSUserDefaults for its own state.
static NSSet<NSString *> *LYPTimeLimitKeys(void) {
    static NSSet<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSSet setWithArray:@[
            @"MessageEditTimeLimitChatKey",
            @"MessageEditTimeLimitKeepMemoKey",
            @"MessageUnsendPremiumTimeLimitKey",
        ]];
    });
    return keys;
}

typedef NSInteger (*IntegerForKeyIMP)(id, SEL, NSString *);
static IntegerForKeyIMP gOrigIntegerForKey = NULL;
static atomic_bool gIntegerForKeyHookInstalled = false;
static __thread BOOL gInIntegerForKeyHook = NO;

static NSInteger StubIntegerForKey(id self, SEL _cmd, NSString *key) {
    NSInteger result = 0;
    if (gOrigIntegerForKey != NULL) {
        BOOL wasInHook = gInIntegerForKeyHook;
        gInIntegerForKeyHook = YES;
        result = gOrigIntegerForKey(self, _cmd, key);
        gInIntegerForKeyHook = wasInHook;
    }
    if (!gInIntegerForKeyHook) {
        atomic_fetch_add(&gLogIntegerForKeyTotal, 1);
    }
    if (!gInIntegerForKeyHook && atomic_load(&gLYPEnabled) &&
        [key isKindOfClass:[NSString class]] &&
        [LYPTimeLimitKeys() containsObject:key]) {
        NSInteger answer = result < 86400 ? 86400 : result;
        StubLogRecordHit(@"I", key, nil,
            [NSString stringWithFormat:@"original=%ld returned=%ld",
                                       (long)result, (long)answer]);
        return answer;
    }
    return result;
}

static void LYPInstallIntegerForKeyHook(void) {
    if (!LYPEnabled()) return;
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gIntegerForKeyHookInstalled,
                                        &expected, true)) {
        return;
    }
    Class cls = [NSUserDefaults class];
    Method m = class_getInstanceMethod(cls, @selector(integerForKey:));
    if (m != NULL &&
        method_getImplementation(m) != (IMP)StubIntegerForKey) {
        gOrigIntegerForKey =
            (IntegerForKeyIMP)method_getImplementation(m);
        method_setImplementation(m, (IMP)StubIntegerForKey);
        NSLog(@"[SiriVocabularyStub] LYP integerForKey time-limit "
              @"allowlist hook installed");
    }
}

static void LYPApplyFlagDefaults(void) {
    if (!LYPEnabled()) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    for (NSString *key in LYPFlagKeys()) {
        // ScrollPreviewSettingsKey may hold a settings object rather
        // than a bool; only the boolForKey: answer is forced for it.
        if ([key isEqualToString:@"ScrollPreviewSettingsKey"]) continue;
        [defaults setBool:YES forKey:key];
    }
}

static void LYPInstall(void) {
    if (!LYPEnabled()) {
        StubLogEvent(@"LYP gates DISABLED (StubLYPDisabled)");
        return;
    }
    LYPloadSilentUnsendState();
    StubLogEvent([NSString stringWithFormat:
        @"LYP install (silent unsend %@)",
        atomic_load(&gSilentUnsendEnabled) ? @"enabled"
                                           : @"DISABLED"]);
    LYPInstallBoolForKeyHook();
    LYPInstallIntegerForKeyHook();
    LYPApplyFlagDefaults();
    // Getter scan off the launch path; rescan a few times because
    // feature modules register their classes lazily.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        LYPInstallGetterHooks();
    });
    for (NSNumber *delay in @[@3.0, @10.0, @30.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(delay.doubleValue *
                                               NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            LYPInstallGetterHooks();
        });
    }
}

#pragma mark - Log export: writing the report (0.5.4.10)

static NSString *StubLogDocumentsPath(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    return paths.firstObject;
}

static NSString *StubLogExportFilePath(void) {
    NSString *documents = StubLogDocumentsPath();
    return documents != nil
        ? [documents stringByAppendingPathComponent:kStubLogFileName]
        : nil;
}

static BOOL StubLogKeyLooksSecret(NSString *key) {
    NSString *lower = key.lowercaseString;
    for (NSString *needle in @[@"token", @"password", @"passwd",
                               @"secret", @"auth", @"credential",
                               @"keychain", @"session", @"cookie",
                               @"privatekey", @"private_key"]) {
        if ([lower containsString:needle]) {
            return YES;
        }
    }
    return NO;
}

static NSString *StubLogDescribeValue(id value) {
    if (value == nil) {
        return @"(nil)";
    }
    if ([value isKindOfClass:[NSData class]]) {
        return [NSString stringWithFormat:@"<data %lu bytes>",
                                          (unsigned long)
                                              [(NSData *)value length]];
    }
    NSString *text = [NSString stringWithFormat:@"%@ (%@)", value,
                                                NSStringFromClass(
                                                    [value class])];
    if (text.length > 300) {
        text = [[text substringToIndex:300]
            stringByAppendingString:@"...<truncated>"];
    }
    return text;
}

// Mask the value part of lines that mention secrets, in attached
// text files. Line-based and conservative: the key name stays so
// the shape of the log is still visible.
static NSString *StubLogMaskSecretLines(NSString *content) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in
         [content componentsSeparatedByString:@"\n"]) {
        NSString *lower = line.lowercaseString;
        BOOL secret = NO;
        for (NSString *needle in @[@"token", @"password", @"secret",
                                   @"authorization", @"cookie"]) {
            if ([lower containsString:needle]) {
                secret = YES;
                break;
            }
        }
        if (secret) {
            NSRange eq = [line rangeOfString:@"="];
            NSRange colon = [line rangeOfString:@":"];
            NSUInteger cut = NSNotFound;
            if (eq.location != NSNotFound) {
                cut = eq.location;
            } else if (colon.location != NSNotFound) {
                cut = colon.location;
            }
            if (cut != NSNotFound) {
                [lines addObject:[[line substringToIndex:cut + 1]
                    stringByAppendingString:@" <masked>"]];
                continue;
            }
            [lines addObject:@"<masked line>"];
            continue;
        }
        [lines addObject:line];
    }
    return [lines componentsJoinedByString:@"\n"];
}

static void StubLogAppendSelectorSection(
    NSMutableString *out, NSString *title, NSString *category,
    NSArray<NSString *> *selectorNames,
    NSDictionary<NSString *, NSNumber *> *counters,
    NSDictionary<NSString *, NSString *> *lastValues,
    NSDictionary<NSString *, NSSet<NSString *> *> *hookedClasses) {
    [out appendFormat:@"\n-- %@ --\n", title];
    for (NSString *name in selectorNames) {
        NSString *prefix =
            [NSString stringWithFormat:@"%@|%@|", category, name];
        long total = 0;
        NSMutableArray<NSString *> *perClass = [NSMutableArray array];
        for (NSString *key in counters) {
            if ([key hasPrefix:prefix]) {
                long count = counters[key].longValue;
                total += count;
                NSString *cls =
                    [key substringFromIndex:prefix.length];
                NSString *last = lastValues[key];
                [perClass addObject:last != nil
                    ? [NSString stringWithFormat:@"%@ x%ld (%@)",
                                                 cls, count, last]
                    : [NSString stringWithFormat:@"%@ x%ld",
                                                 cls, count]];
            }
        }
        [perClass sortUsingSelector:@selector(compare:)];
        NSSet<NSString *> *hooked = hookedClasses[name];
        NSString *hookedText = hooked.count > 0
            ? [[hooked.allObjects
                  sortedArrayUsingSelector:@selector(compare:)]
                  componentsJoinedByString:@", "]
            : @"(none - no class had this BOOL getter)";
        [out appendFormat:@"%@: hits=%ld hookedOn=[%@]%@\n", name,
                          total, hookedText,
                          perClass.count > 0
                              ? [NSString stringWithFormat:
                                    @" calledOn=[%@]",
                                    [perClass componentsJoinedByString:
                                                  @", "]]
                              : @""];
    }
}

static NSString *StubLogBuildReport(NSString *reason) {
    // Snapshot the recording state, then build outside the mutex.
    pthread_mutex_lock(&gLogMutex);
    NSDictionary<NSString *, NSNumber *> *counters =
        [gLogCounters copy] ?: @{};
    NSDictionary<NSString *, NSString *> *lastValues =
        [gLogLastValues copy] ?: @{};
    NSMutableDictionary *hookedCopy = [NSMutableDictionary dictionary];
    for (NSString *key in gLogHookedClasses) {
        hookedCopy[key] = [gLogHookedClasses[key] copy];
    }
    NSArray<NSString *> *events = [gLogEvents copy] ?: @[];
    pthread_mutex_unlock(&gLogMutex);

    NSMutableString *out = [NSMutableString string];
    [out appendString:@"LINE log export (RUIN + SiriVocabularyStub)\n"];
    [out appendFormat:@"exported: %@\n",
                      StubLogTimestamp([NSDate date])];
    [out appendFormat:@"reason: %@\n", reason ?: @"(none)"];
    [out appendFormat:@"stub version: %@\n", kStubVersion];
    if (gStubLaunchDate != nil) {
        [out appendFormat:@"stub loaded: %@ (%.0f s ago)\n",
                          StubLogTimestamp(gStubLaunchDate),
                          -[gStubLaunchDate timeIntervalSinceNow]];
    }
    // On-disk plist read directly from the file, bypassing the
    // in-process version answer, so this proves which build is
    // actually installed.
    NSString *bundlePath = [NSBundle mainBundle].bundlePath;
    NSDictionary *diskPlist = nil;
    if (bundlePath != nil) {
        diskPlist = [NSDictionary dictionaryWithContentsOfFile:
            [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    }
    [out appendFormat:@"bundle path: %@\n", bundlePath ?: @"(nil)"];
    [out appendFormat:@"on-disk CFBundleIdentifier: %@\n",
                      diskPlist[@"CFBundleIdentifier"] ?: @"(unknown)"];
    [out appendFormat:@"on-disk CFBundleShortVersionString: %@\n",
                      diskPlist[@"CFBundleShortVersionString"]
                          ?: @"(unknown)"];
    [out appendFormat:@"on-disk CFBundleVersion: %@\n",
                      diskPlist[@"CFBundleVersion"] ?: @"(unknown)"];
    [out appendFormat:@"reported to LINE/servers: %@ (%@)\n",
                      kRealShortVersion, kRealBundleVersion];
    UIDevice *device = [UIDevice currentDevice];
    [out appendFormat:@"device: %@ / %@ %@ / idiom=%ld\n",
                      device.model, device.systemName,
                      device.systemVersion,
                      (long)device.userInterfaceIdiom];
    [out appendFormat:@"process: %@ pid=%d\n",
                      [NSProcessInfo processInfo].processName,
                      [NSProcessInfo processInfo].processIdentifier];
    [out appendString:@"note: NSLog output is NOT captured; this "
                      @"file contains stub gate recording, defaults, "
                      @"and Documents contents only.\n"];

    [out appendString:@"\n== stub state ==\n"];
    [out appendFormat:@"log export: %@ (kill switch "
                      @"StubLogExportDisabled)\n",
                      StubLogEnabled() ? @"enabled" : @"DISABLED"];
    [out appendFormat:@"LYP gates: %@ (kill switch "
                      @"StubLYPDisabled)\n",
                      atomic_load(&gLYPEnabled) ? @"enabled"
                                                : @"DISABLED"];
    [out appendFormat:@"silent unsend: %@ (kill switch "
                      @"StubSilentUnsendDisabled)\n",
                      atomic_load(&gSilentUnsendEnabled)
                          ? @"enabled" : @"DISABLED"];
    [out appendFormat:@"boolForKey: hook installed: %@ "
                      @"(total calls seen: %ld)\n",
                      atomic_load(&gBoolForKeyHookInstalled)
                          ? @"yes" : @"no",
                      atomic_load(&gLogBoolForKeyTotal)];
    [out appendFormat:@"integerForKey: hook installed: %@ "
                      @"(total calls seen: %ld)\n",
                      atomic_load(&gIntegerForKeyHookInstalled)
                          ? @"yes" : @"no",
                      atomic_load(&gLogIntegerForKeyTotal)];
    [out appendFormat:@"getter scans: %d, cumulative hooked "
                      @"YES=%d NO=%d isSilentUnsend=%d, excluded "
                      @"classes in last scan=%d\n",
                      atomic_load(&gLogGetterScanCount),
                      atomic_load(&gLogHookedYesTotal),
                      atomic_load(&gLogHookedNoTotal),
                      atomic_load(&gLogHookedSilentTotal),
                      atomic_load(&gLogExcludedClassCount)];

    [out appendString:@"\n== gate hits (0 = never called; that is "
                      @"diagnostic information) ==\n"];
    StubLogAppendSelectorSection(out, @"YES getters", @"Y",
                                 LYPYesSelectors(), counters,
                                 lastValues, hookedCopy);
    StubLogAppendSelectorSection(out, @"NO getters", @"N",
                                 LYPNoSelectors(), counters,
                                 lastValues, hookedCopy);
    StubLogAppendSelectorSection(out, @"silent unsend", @"S",
                                 @[@"isSilentUnsend"], counters,
                                 lastValues, hookedCopy);

    [out appendString:@"\n-- boolForKey: allowlist keys "
                      @"(answered YES) --\n"];
    NSArray<NSString *> *flagKeys =
        [LYPFlagKeys().allObjects
            sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in flagKeys) {
        NSString *counterKey =
            [NSString stringWithFormat:@"B|%@", key];
        [out appendFormat:@"%@: hits=%ld\n", key,
                          counters[counterKey].longValue];
    }
    [out appendString:@"\n-- integerForKey: time-limit keys "
                      @"(answered max(original, 86400)) --\n"];
    NSArray<NSString *> *timeKeys =
        [LYPTimeLimitKeys().allObjects
            sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in timeKeys) {
        NSString *counterKey =
            [NSString stringWithFormat:@"I|%@", key];
        NSString *last = lastValues[counterKey];
        [out appendFormat:@"%@: hits=%ld%@\n", key,
                          counters[counterKey].longValue,
                          last != nil
                              ? [NSString stringWithFormat:
                                    @" last: %@", last]
                              : @""];
    }

    [out appendString:@"\n== recent stub events (first hits, "
                      @"installs, exports) ==\n"];
    if (events.count == 0) {
        [out appendString:@"(none)\n"];
    } else {
        for (NSString *event in events) {
            [out appendFormat:@"%@\n", event];
        }
    }

    [out appendString:@"\n== NSUserDefaults RUIN* / Stub* "
                      @"(secret-looking values masked) ==\n"];
    NSDictionary *defaults =
        [[NSUserDefaults standardUserDefaults]
            dictionaryRepresentation];
    NSMutableArray<NSString *> *defaultKeys = [NSMutableArray array];
    for (NSString *key in defaults) {
        if ([key hasPrefix:@"RUIN"] || [key hasPrefix:@"Stub"]) {
            [defaultKeys addObject:key];
        }
    }
    [defaultKeys sortUsingSelector:@selector(compare:)];
    if (defaultKeys.count == 0) {
        [out appendString:@"(none)\n"];
    }
    for (NSString *key in defaultKeys) {
        if (StubLogKeyLooksSecret(key)) {
            [out appendFormat:@"%@ = <masked>\n", key];
        } else {
            [out appendFormat:@"%@ = %@\n", key,
                              StubLogDescribeValue(defaults[key])];
        }
    }

    NSString *documents = StubLogDocumentsPath();
    [out appendFormat:@"\n== Documents listing (%@) ==\n",
                      documents ?: @"(nil)"];
    NSMutableArray<NSString *> *relativePaths =
        [NSMutableArray array];
    if (documents != nil) {
        NSDirectoryEnumerator *enumerator =
            [[NSFileManager defaultManager]
                enumeratorAtPath:documents];
        NSString *relative = nil;
        while ((relative = [enumerator nextObject]) != nil) {
            [relativePaths addObject:relative];
            if (relativePaths.count >= 5000) {
                break;
            }
        }
    }
    [relativePaths sortUsingSelector:@selector(compare:)];
    const NSUInteger kListingCap = 2000;
    NSUInteger listed = 0;
    NSMutableArray<NSString *> *attachCandidates =
        [NSMutableArray array];
    for (NSString *relative in relativePaths) {
        NSString *full =
            [documents stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [[NSFileManager defaultManager]
            attributesOfItemAtPath:full error:nil];
        BOOL isDirectory =
            [attrs[NSFileType] isEqualToString:NSFileTypeDirectory];
        if (listed < kListingCap) {
            NSDate *modified = attrs[NSFileModificationDate];
            [out appendFormat:@"%@%@ %llu bytes%@\n", relative,
                              isDirectory ? @"/" : @"",
                              [attrs[NSFileSize] unsignedLongLongValue],
                              modified != nil
                                  ? [NSString stringWithFormat:
                                        @" modified %@",
                                        StubLogTimestamp(modified)]
                                  : @""];
            listed++;
        }
        if (!isDirectory &&
            ![relative.lastPathComponent
                isEqualToString:kStubLogFileName]) {
            NSString *ext = relative.pathExtension.lowercaseString;
            if ([@[@"txt", @"log", @"json", @"md", @"csv"]
                    containsObject:ext]) {
                [attachCandidates addObject:relative];
            }
        }
    }
    if (relativePaths.count > listed) {
        [out appendFormat:@"... listing truncated: %lu of %lu "
                          @"entries shown\n",
                          (unsigned long)listed,
                          (unsigned long)relativePaths.count];
    }
    if (relativePaths.count == 0) {
        [out appendString:@"(empty)\n"];
    }

    [out appendString:@"\n== attached small text/log files from "
                      @"Documents (secret lines masked) ==\n"];
    const unsigned long long kAttachFileCap = 64 * 1024;
    const unsigned long long kAttachTotalCap = 512 * 1024;
    unsigned long long attachedTotal = 0;
    NSUInteger attachedCount = 0;
    for (NSString *relative in attachCandidates) {
        NSString *full =
            [documents stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [[NSFileManager defaultManager]
            attributesOfItemAtPath:full error:nil];
        unsigned long long size =
            [attrs[NSFileSize] unsignedLongLongValue];
        if (size > kAttachFileCap) {
            [out appendFormat:@"\n--- %@ (%llu bytes, skipped: "
                              @"over %llu byte per-file cap) ---\n",
                              relative, size, kAttachFileCap];
            continue;
        }
        if (attachedTotal + size > kAttachTotalCap) {
            [out appendFormat:@"\n--- %@ (%llu bytes, skipped: "
                              @"total attach cap reached) ---\n",
                              relative, size];
            continue;
        }
        NSData *data = [NSData dataWithContentsOfFile:full];
        if (data == nil) {
            continue;
        }
        NSString *content = [[NSString alloc]
            initWithData:data encoding:NSUTF8StringEncoding];
        if (content == nil) {
            content = [[NSString alloc]
                initWithData:data
                    encoding:NSISOLatin1StringEncoding];
        }
        if (content == nil) {
            [out appendFormat:@"\n--- %@ (%llu bytes, skipped: "
                              @"not decodable as text) ---\n",
                              relative, size];
            continue;
        }
        attachedTotal += size;
        attachedCount++;
        [out appendFormat:@"\n--- %@ (%llu bytes) ---\n%@\n",
                          relative, size,
                          StubLogMaskSecretLines(content)];
    }
    if (attachedCount == 0) {
        [out appendString:@"(no small text/log files attached)\n"];
    }
    [out appendString:@"\n== end of LINE log export ==\n"];
    return out;
}

static atomic_bool gLogExportInFlight = false;

static void StubLogExportNow(NSString *reason) {
    if (!StubLogEnabled()) {
        return;
    }
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gLogExportInFlight,
                                        &expected, true)) {
        return;
    }
    @try {
        NSString *path = StubLogExportFilePath();
        if (path != nil) {
            NSString *report = StubLogBuildReport(reason);
            NSError *error = nil;
            BOOL ok = [report writeToFile:path
                               atomically:YES
                                 encoding:NSUTF8StringEncoding
                                    error:&error];
            StubLogEvent([NSString stringWithFormat:
                @"log export (%@) %@%@",
                reason ?: @"?", ok ? @"written" : @"FAILED",
                ok ? @"" : [NSString stringWithFormat:
                               @": %@", error.localizedDescription
                                           ?: @"unknown error"]]);
        }
    } @catch (__unused NSException *exception) {
        // Logging must never take the app down with it.
    }
    atomic_store(&gLogExportInFlight, false);
}

static void StubLogExportAsync(NSString *reason) {
    if (!StubLogEnabled()) {
        return;
    }
    dispatch_async(
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            StubLogExportNow(reason);
        });
}

static void StubLogScheduleExports(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!StubLogEnabled()) {
            return;
        }
        StubLogEvent(@"log export scheduled (launch +2s/+10s, "
                     @"then every 30s, on resign-active, shake "
                     @"to share)");
        for (NSNumber *delay in @[@2.0, @10.0]) {
            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW,
                              (int64_t)(delay.doubleValue *
                                        NSEC_PER_SEC)),
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                    StubLogExportNow([NSString stringWithFormat:
                        @"launch +%@s", delay]);
                });
        }
        // Periodic refresh so the file is current whenever it is
        // pulled out through file sharing.
        __block void (^tick)(void) = nil;
        void (^tickImpl)(void) = ^{
            StubLogExportNow(@"periodic 30s");
            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW,
                              (int64_t)(30.0 * NSEC_PER_SEC)),
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                tick);
        };
        tick = tickImpl;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(30.0 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY,
                                                 0),
                       tick);
        NSNotificationCenter *center =
            [NSNotificationCenter defaultCenter];
        [center addObserverForName:
                    UIApplicationWillResignActiveNotification
                            object:nil
                             queue:nil
                        usingBlock:^(__unused NSNotification *note) {
                            StubLogExportAsync(@"resign active");
                        }];
        [center addObserverForName:
                    UIApplicationDidBecomeActiveNotification
                            object:nil
                             queue:nil
                        usingBlock:^(__unused NSNotification *note) {
                            StubLogExportAsync(@"became active");
                        }];
    });
}

#pragma mark - Log export: shake to share

typedef void (*MotionEndedIMP)(id, SEL, UIEventSubtype, UIEvent *);
static MotionEndedIMP gOrigMotionEnded = NULL;
static atomic_bool gLogSharePresenting = false;

static UIViewController *StubLogTopViewController(void) {
    UIWindow *keyWindow = nil;
    for (UIWindow *window in
         UIApplication.sharedApplication.windows) {
        if (window.isKeyWindow) {
            keyWindow = window;
            break;
        }
    }
    if (keyWindow == nil) {
        keyWindow =
            UIApplication.sharedApplication.windows.firstObject;
    }
    UIViewController *vc = keyWindow.rootViewController;
    while (vc.presentedViewController != nil) {
        vc = vc.presentedViewController;
    }
    return vc;
}

static void StubLogShareExport(void) {
    if (!StubLogEnabled()) {
        return;
    }
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gLogSharePresenting,
                                        &expected, true)) {
        return;
    }
    dispatch_async(
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            StubLogExportNow(@"shake");
            dispatch_async(dispatch_get_main_queue(), ^{
                NSString *path = StubLogExportFilePath();
                UIViewController *top = StubLogTopViewController();
                if (path == nil || top == nil ||
                    top.view.window == nil ||
                    ![[NSFileManager defaultManager]
                        fileExistsAtPath:path]) {
                    atomic_store(&gLogSharePresenting, false);
                    return;
                }
                NSURL *url = [NSURL fileURLWithPath:path];
                UIActivityViewController *share =
                    [[UIActivityViewController alloc]
                        initWithActivityItems:@[url]
                        applicationActivities:nil];
                share.completionWithItemsHandler =
                    ^(__unused UIActivityType activityType,
                      __unused BOOL completed,
                      __unused NSArray *returnedItems,
                      __unused NSError *activityError) {
                        atomic_store(&gLogSharePresenting, false);
                    };
                // iPad popover anchor; without it presentation
                // throws on iPad.
                share.popoverPresentationController.sourceView =
                    top.view;
                share.popoverPresentationController.sourceRect =
                    CGRectMake(top.view.bounds.size.width / 2.0,
                               top.view.bounds.size.height / 2.0,
                               1.0, 1.0);
                [top presentViewController:share
                                  animated:YES
                                completion:nil];
                StubLogEvent(@"shake: share sheet presented");
            });
        });
}

static void StubMotionEnded(id self, SEL _cmd, UIEventSubtype motion,
                            UIEvent *event) {
    if (gOrigMotionEnded != NULL) {
        gOrigMotionEnded(self, _cmd, motion, event);
    }
    if (motion == UIEventSubtypeMotionShake) {
        StubLogShareExport();
    }
}

static void StubLogInstallShakeHandler(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!StubLogEnabled()) {
            return;
        }
        Method m = class_getInstanceMethod(
            [UIWindow class], @selector(motionEnded:withEvent:));
        if (m != NULL &&
            method_getImplementation(m) != (IMP)StubMotionEnded) {
            gOrigMotionEnded =
                (MotionEndedIMP)method_getImplementation(m);
            method_setImplementation(m, (IMP)StubMotionEnded);
            StubLogEvent(@"shake handler installed on UIWindow");
        }
    });
}

#pragma mark - Call permission priming

static NSString *const kCallPermissionGuidanceMarker =
    @"StubCallPermissionGuidanceShown548";

static UIViewController *StubTopViewController(void) {
    UIWindow *keyWindow = nil;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.isKeyWindow) {
            keyWindow = window;
            break;
        }
    }
    if (keyWindow == nil) {
        keyWindow = UIApplication.sharedApplication.windows.firstObject;
    }
    UIViewController *vc = keyWindow.rootViewController;
    while (vc.presentedViewController != nil) {
        vc = vc.presentedViewController;
    }
    return vc;
}

static void ShowCallPermissionGuidanceIfNeeded(BOOL micGranted,
                                               BOOL cameraGranted) {
    if (micGranted && cameraGranted) {
        return;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:kCallPermissionGuidanceMarker]) {
        return;
    }
    [defaults setBool:YES forKey:kCallPermissionGuidanceMarker];
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = StubTopViewController();
        if (top == nil || top.view.window == nil) {
            return;
        }
        NSString *message =
            @"音声・ビデオ通話にはマイクとカメラの許可が必要です。"
            @"このアプリはホストアプリ（AppNext）の中で動いているため、"
            @"許可はLINEではなくAppNext側に付きます。"
            @"設定 → AppNext → マイク／カメラをオンにしてから、"
            @"もう一度通話を試してください。";
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"通話の許可が必要です"
                             message:message
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction
            actionWithTitle:@"設定を開く"
                      style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *action) {
                        NSURL *url = [NSURL URLWithString:
                            UIApplicationOpenSettingsURLString];
                        if (url != nil) {
                            [UIApplication.sharedApplication
                                openURL:url
                                options:@{}
                                completionHandler:nil];
                        }
                    }]];
        [alert addAction:[UIAlertAction
            actionWithTitle:@"あとで"
                      style:UIAlertActionStyleCancel
                    handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
}

static void RequestCameraPermissionThenGuide(BOOL micGranted) {
    AVAuthorizationStatus status =
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    NSLog(@"[SiriVocabularyStub] camera authorization status=%ld",
          (long)status);
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice
            requestAccessForMediaType:AVMediaTypeVideo
                    completionHandler:^(BOOL granted) {
                        NSLog(@"[SiriVocabularyStub] camera request "
                              @"granted=%d", granted);
                        ShowCallPermissionGuidanceIfNeeded(micGranted,
                                                           granted);
                    }];
    } else {
        ShowCallPermissionGuidanceIfNeeded(
            micGranted, status == AVAuthorizationStatusAuthorized);
    }
}

static void PrimeCallPermissions(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW,
                          (int64_t)(2.5 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (UIApplication.sharedApplication.applicationState !=
                    UIApplicationStateActive) {
                    return;
                }
                // AVAudioApplication is the iOS 17+ record-permission
                // API; fall back to AVAudioSession on older systems.
                // Neither touches the audio session category, so the
                // app's own call setup stays in charge.
                Class appClass = NSClassFromString(@"AVAudioApplication");
                SEL requestSelector =
                    NSSelectorFromString(
                        @"requestRecordPermissionWithCompletionHandler:");
                if (appClass != Nil &&
                    [appClass respondsToSelector:requestSelector]) {
                    typedef void (*RequestIMP)(id, SEL,
                                               void (^)(BOOL));
                    RequestIMP request =
                        (RequestIMP)[appClass
                            methodForSelector:requestSelector];
                    NSLog(@"[SiriVocabularyStub] requesting microphone "
                          @"permission (AVAudioApplication)");
                    request(appClass, requestSelector, ^(BOOL granted) {
                        NSLog(@"[SiriVocabularyStub] microphone request "
                              @"granted=%d", granted);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            RequestCameraPermissionThenGuide(granted);
                        });
                    });
                } else {
                    NSLog(@"[SiriVocabularyStub] requesting microphone "
                          @"permission (AVAudioSession)");
                    [[AVAudioSession sharedInstance]
                        requestRecordPermission:^(BOOL granted) {
                            NSLog(@"[SiriVocabularyStub] microphone "
                                  @"request granted=%d", granted);
                            dispatch_async(dispatch_get_main_queue(), ^{
                                RequestCameraPermissionThenGuide(granted);
                            });
                        }];
                }
            });
    });
}

static void SiriVocabularyStubImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    if (!atomic_load(&gSiriInstalled)) {
        SiriVocabularyStubInstall();
    }
    InstallVersionHooks();
    InstallSecondaryScreenHook();
    PinSecondaryLoginOff();
}

// +load of a dependency runs before the main executable's own +load
// methods, so the version answer is in place before the app can cache
// its version during startup. The constructor below re-checks in case
// another tweak wrapped the same methods after us.
@interface SiriVocabularyStubLoader : NSObject
@end

@implementation SiriVocabularyStubLoader
+ (void)load {
    InstallVersionHooks();
    EnableThemeBackgroundOnce();
    if (LYPEnabled()) {
        LYPInstallBoolForKeyHook();
        LYPApplyFlagDefaults();
    }
}
@end

__attribute__((constructor))
static void SiriVocabularyStubInit(void) {
    StubLogLoadState();
    StubLogEvent([NSString stringWithFormat:
        @"stub %@ constructor (log export %@)", kStubVersion,
        StubLogEnabled() ? @"enabled" : @"DISABLED"]);
    InstallVersionHooks();
    SiriVocabularyStubInstall();
    InstallPrimaryLoginPinning();
    LYPInstall();
    StubLogScheduleExports();
    _dyld_register_func_for_add_image(SiriVocabularyStubImageAdded);
    dispatch_async(dispatch_get_main_queue(), ^{
        InstallVersionHooks();
        InstallPrimaryLoginPinning();
        EnableThemeBackgroundOnce();
        StartSendButtonGuardian();
        PrimeCallPermissions();
        StubLogInstallShakeHandler();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        InstallVersionHooks();
        InstallSecondaryScreenHook();
        PinSecondaryLoginOff();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        InstallVersionHooks();
        InstallSecondaryScreenHook();
    });
}
