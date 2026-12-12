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
// code that checks the stored value behaves consistently), and the
// device idiom is reported as phone, which is the same mechanism the
// primary mode itself uses. If a secondary login screen still appears
// (e.g. state carried over from an earlier install), any injected
// "back to primary login" button is removed and the app's own
// primary-login transition is driven automatically, once.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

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

#pragma mark - Primary-device login pinning

static NSString *const kSecondaryLoginEnabledKey = @"RUINSecondaryLoginEnabled";

typedef void (*SetBoolIMP)(id, SEL, BOOL, NSString *);
typedef void (*SetObjectIMP)(id, SEL, id, NSString *);
typedef void (*ViewDidAppearIMP)(id, SEL, BOOL);

static SetBoolIMP gOrigSetBool = NULL;
static SetObjectIMP gOrigSetObject = NULL;
static ViewDidAppearIMP gOrigSecondaryViewDidAppear = NULL;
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

static UIUserInterfaceIdiom StubUserInterfaceIdiom(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return UIUserInterfaceIdiomPhone;
}

static void InstallIdiomHook(void) {
    Method m = class_getInstanceMethod([UIDevice class], @selector(userInterfaceIdiom));
    if (m != NULL && method_getImplementation(m) != (IMP)StubUserInterfaceIdiom) {
        method_setImplementation(m, (IMP)StubUserInterfaceIdiom);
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

static void RedirectToPrimaryLogin(UIViewController *vc) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gRedirectAttempted, &expected, true)) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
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
        });
    });
}

static void StubSecondaryViewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (gOrigSecondaryViewDidAppear != NULL) {
        gOrigSecondaryViewDidAppear(self, _cmd, animated);
    }
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded) {
        HideBackToPrimaryButtons(vc.view);
    }
    RedirectToPrimaryLogin(vc);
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
        Method m = class_getInstanceMethod(cls, @selector(viewDidAppear:));
        if (m == NULL) {
            continue;
        }
        if (method_getImplementation(m) != (IMP)StubSecondaryViewDidAppear) {
            gOrigSecondaryViewDidAppear =
                (ViewDidAppearIMP)method_getImplementation(m);
            // Only mutate the method if this class defines it itself.
            // If it is inherited, add an override on this class instead
            // so UIViewController's own viewDidAppear: stays untouched.
            BOOL ownMethod = NO;
            unsigned int count = 0;
            Method *methods = class_copyMethodList(cls, &count);
            for (unsigned int i = 0; i < count; i++) {
                if (method_getName(methods[i]) == @selector(viewDidAppear:)) {
                    ownMethod = YES;
                    break;
                }
            }
            free(methods);
            if (ownMethod) {
                method_setImplementation(m, (IMP)StubSecondaryViewDidAppear);
            } else {
                class_addMethod(cls, @selector(viewDidAppear:),
                                (IMP)StubSecondaryViewDidAppear,
                                method_getTypeEncoding(m));
            }
            NSLog(@"[SiriVocabularyStub] secondary login screen hook installed on %@", name);
        }
        atomic_store(&gSecondaryHookInstalled, true);
        return;
    }
}

static void InstallPrimaryLoginPinning(void) {
    InstallWriteHooks();
    PinSecondaryLoginOff();
    InstallIdiomHook();
    InstallSecondaryScreenHook();
}

static void SiriVocabularyStubImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    if (!atomic_load(&gSiriInstalled)) {
        SiriVocabularyStubInstall();
    }
    InstallIdiomHook();
    InstallSecondaryScreenHook();
    PinSecondaryLoginOff();
}

__attribute__((constructor))
static void SiriVocabularyStubInit(void) {
    SiriVocabularyStubInstall();
    InstallPrimaryLoginPinning();
    _dyld_register_func_for_add_image(SiriVocabularyStubImageAdded);
    dispatch_async(dispatch_get_main_queue(), ^{
        InstallPrimaryLoginPinning();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        InstallIdiomHook();
        InstallSecondaryScreenHook();
        PinSecondaryLoginOff();
    });
}
