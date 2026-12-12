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
// It also disables the secondary-device (iPad) login mode: once that
// mode is entered, returning to the standard login (and account
// transfer) is not possible from inside the app, so the mode is
// disabled entirely and the standard login is always used. If the
// secondary login screen is already showing (persisted state from a
// previous build), it drives the existing return-to-primary path
// instead of merely pinning the setting off, because pinning the
// setting to NO makes that return handler see "already standard
// mode" and do nothing.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

// Dummy object returned in place of the real shared INVocabulary.
// It only needs to absorb the vocabulary registration call.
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

static atomic_bool gInstalled = false;

static void SiriVocabularyStubInstall(void) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gInstalled, &expected, true)) {
        return;
    }

    Class cls = NSClassFromString(@"INVocabulary");
    if (cls == Nil) {
        // Intents may not be loaded yet at constructor time. Load it
        // explicitly so the replacement is in place before the app
        // registers vocabulary during launch.
        void *handle = dlopen("/System/Library/Frameworks/Intents.framework/Intents",
                              RTLD_NOW | RTLD_GLOBAL);
        if (handle != NULL) {
            cls = NSClassFromString(@"INVocabulary");
        }
    }
    if (cls == Nil) {
        // Leave the flag set; the dyld callback below retries by
        // clearing it if Intents shows up later.
        atomic_store(&gInstalled, false);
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

static void SiriVocabularyStubInstallSecondaryHook(void);

static void SiriVocabularyStubImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    if (!atomic_load(&gInstalled)) {
        SiriVocabularyStubInstall();
    }
    SiriVocabularyStubInstallSecondaryHook();
}

// --- Secondary-device (iPad) login: force standard login ---
//
// Do NOT pin boolForKey: reads of RUINSecondaryLoginEnabled to NO.
// The return-to-primary handler on the secondary login screen checks
// the current value first; if it already reads NO it concludes the
// app is in standard mode and does nothing, which leaves the user
// stuck on the secondary screen with an unresponsive button.
// Instead:
//   1. Force writes of the key to NO (setBool:forKey:), so the mode
//      cannot be re-enabled from settings or the login gesture.
//   2. If the secondary login screen appears anyway (persisted state
//      from before), restore the stored value to YES through the
//      original IMP and invoke the existing return handler, so it
//      performs its designed transition (including its restart
//      prompt and data-protection checks). If that handler is absent
//      or the screen is still showing afterwards, fall back to the
//      native primary-login button action.

static NSString *const kSecondaryLoginKey = @"RUINSecondaryLoginEnabled";

static void (*gOriginalSetBoolForKey)(id, SEL, BOOL, NSString *) = NULL;

static void SiriVocabularyStubSetBoolForKey(id self, SEL _cmd, BOOL value, NSString *key) {
    if ([key isKindOfClass:[NSString class]] &&
        [key isEqualToString:kSecondaryLoginKey]) {
        value = NO;
    }
    // Call the original IMP directly; never re-enter through the
    // swizzled selector, so this cannot recurse.
    gOriginalSetBoolForKey(self, _cmd, value, key);
}

static void SiriVocabularyStubWriteSecondaryLogin(BOOL value) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (gOriginalSetBoolForKey != NULL) {
        gOriginalSetBoolForKey(defaults, @selector(setBool:forKey:),
                               value, kSecondaryLoginKey);
    } else {
        [defaults setBool:value forKey:kSecondaryLoginKey];
    }
    [defaults synchronize];
}

static void (*gOriginalSecondaryViewDidAppear)(id, SEL, BOOL) = NULL;
static const void *kReturnAttemptedKey = &kReturnAttemptedKey;

static BOOL SiriVocabularyStubViewIsInWindow(id viewController) {
    @try {
        id view = [viewController valueForKey:@"view"];
        return view != nil && [view valueForKey:@"window"] != nil;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static void SiriVocabularyStubReturnToPrimary(id viewController) {
    if (!SiriVocabularyStubViewIsInWindow(viewController)) {
        return;
    }
    SEL backSelector = NSSelectorFromString(@"ruin_backToPrimaryLogin");
    if ([viewController respondsToSelector:backSelector]) {
        // The handler expects to be leaving secondary mode; make the
        // stored value say so, bypassing our own write pin.
        SiriVocabularyStubWriteSecondaryLogin(YES);
        NSLog(@"[SiriVocabularyStub] invoking return-to-primary handler");
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [viewController performSelector:backSelector];
#pragma clang diagnostic pop
    } else {
        SiriVocabularyStubWriteSecondaryLogin(NO);
        NSLog(@"[SiriVocabularyStub] return handler absent, using native action");
    }

    // Fallback: if the secondary screen is still up shortly after,
    // drive the native primary-login button action directly.
    __weak id weakController = viewController;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id controller = weakController;
        if (controller == nil ||
            !SiriVocabularyStubViewIsInWindow(controller)) {
            return;
        }
        SEL primarySelector =
            NSSelectorFromString(@"showPrimaryDeviceLoginButtonPressed");
        if ([controller respondsToSelector:primarySelector]) {
            SiriVocabularyStubWriteSecondaryLogin(NO);
            NSLog(@"[SiriVocabularyStub] fallback to native primary login action");
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [controller performSelector:primarySelector];
#pragma clang diagnostic pop
        }
    });
}

static void SiriVocabularyStubSecondaryViewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (gOriginalSecondaryViewDidAppear != NULL) {
        gOriginalSecondaryViewDidAppear(self, _cmd, animated);
    }
    if (objc_getAssociatedObject(self, kReturnAttemptedKey) != nil) {
        return;
    }
    objc_setAssociatedObject(self, kReturnAttemptedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak id weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id controller = weakSelf;
        if (controller != nil) {
            SiriVocabularyStubReturnToPrimary(controller);
        }
    });
}

static atomic_bool gSecondaryHookInstalled = false;

static void SiriVocabularyStubInstallSecondaryHook(void) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gSecondaryHookInstalled, &expected, true)) {
        return;
    }
    Class cls = NSClassFromString(@"LineSecondaryLoginUI.SecondaryLoginViewController");
    if (cls == Nil) {
        cls = objc_getClass("_TtC20LineSecondaryLoginUI28SecondaryLoginViewController");
    }
    if (cls == Nil) {
        atomic_store(&gSecondaryHookInstalled, false);
        return;
    }
    Method method = class_getInstanceMethod(cls, @selector(viewDidAppear:));
    if (method == NULL) {
        atomic_store(&gSecondaryHookInstalled, false);
        return;
    }
    // Capture whatever implementation is current (the app's own, or
    // another tweak's hook installed before us) and chain to it. If
    // another hook installs after us, it chains to ours in turn.
    gOriginalSecondaryViewDidAppear =
        (void (*)(id, SEL, BOOL))method_getImplementation(method);
    method_setImplementation(method,
                             (IMP)SiriVocabularyStubSecondaryViewDidAppear);
    NSLog(@"[SiriVocabularyStub] secondary login screen hook installed");
}

static void SiriVocabularyStubPinStandardLogin(void) {
    Method method = class_getInstanceMethod([NSUserDefaults class],
                                            @selector(setBool:forKey:));
    if (method != NULL && gOriginalSetBoolForKey == NULL) {
        gOriginalSetBoolForKey =
            (void (*)(id, SEL, BOOL, NSString *))method_getImplementation(method);
        method_setImplementation(method, (IMP)SiriVocabularyStubSetBoolForKey);
    }
    // Clear any persisted secondary-login choice. If the secondary
    // screen still appears from persisted app state, the appearance
    // hook above drives the return transition.
    SiriVocabularyStubWriteSecondaryLogin(NO);
    SiriVocabularyStubInstallSecondaryHook();
    NSLog(@"[SiriVocabularyStub] secondary-device login disabled");
}

__attribute__((constructor))
static void SiriVocabularyStubInit(void) {
    SiriVocabularyStubPinStandardLogin();
    SiriVocabularyStubInstall();
    if (!atomic_load(&gInstalled) || !atomic_load(&gSecondaryHookInstalled)) {
        _dyld_register_func_for_add_image(SiriVocabularyStubImageAdded);
    }
    // Retry the screen hook once the run loop is up, in case the
    // class or another hook was not ready at constructor time. The
    // install is idempotent.
    dispatch_async(dispatch_get_main_queue(), ^{
        SiriVocabularyStubInstallSecondaryHook();
    });
}
