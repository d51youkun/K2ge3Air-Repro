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

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>
#import <pthread.h>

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
            BOOL nearBottom = CGRectGetMaxY(frameInWindow) >
                              window.bounds.size.height - 160.0;
            BOOL rightSide = CGRectGetMidX(frameInWindow) >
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

static void StartSendButtonGuardian(void) {
    static dispatch_once_t onceToken;
    static dispatch_source_t timer = NULL;
    dispatch_once(&onceToken, ^{
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                       dispatch_get_main_queue());
        dispatch_source_set_timer(timer,
                                  dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                                  NSEC_PER_SEC, NSEC_PER_SEC / 2);
        dispatch_source_set_event_handler(timer, ^{
            for (UIWindow *window in UIApplication.sharedApplication.windows) {
                if (window.hidden || window.alpha < 0.05) continue;
                RepairSendButtonsInView(window, window);
            }
        });
        dispatch_resume(timer);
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
}
@end

__attribute__((constructor))
static void SiriVocabularyStubInit(void) {
    InstallVersionHooks();
    SiriVocabularyStubInstall();
    InstallPrimaryLoginPinning();
    _dyld_register_func_for_add_image(SiriVocabularyStubImageAdded);
    dispatch_async(dispatch_get_main_queue(), ^{
        InstallVersionHooks();
        InstallPrimaryLoginPinning();
        EnableThemeBackgroundOnce();
        StartSendButtonGuardian();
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
