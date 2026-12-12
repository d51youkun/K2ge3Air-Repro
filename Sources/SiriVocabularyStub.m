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
// It also pins the secondary-device (iPad) login mode off: once that
// mode is entered, returning to the standard login (and account
// transfer) is not possible from inside the app, so the mode is
// disabled entirely and the standard login is always used.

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

static void SiriVocabularyStubImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    if (!atomic_load(&gInstalled)) {
        SiriVocabularyStubInstall();
    }
}

// --- Secondary-device (iPad) login: force standard login ---

static BOOL (*gOriginalBoolForKey)(id, SEL, NSString *) = NULL;

static BOOL SiriVocabularyStubBoolForKey(id self, SEL _cmd, NSString *key) {
    if ([key isKindOfClass:[NSString class]] &&
        [key isEqualToString:@"RUINSecondaryLoginEnabled"]) {
        return NO;
    }
    // Call the original IMP directly; never re-enter through the
    // swizzled selector, so this cannot recurse.
    return gOriginalBoolForKey(self, _cmd, key);
}

static void SiriVocabularyStubPinStandardLogin(void) {
    // Clear any persisted secondary-login choice before the login
    // screen reads it, so even a device already stuck in secondary
    // mode comes up in standard mode on the next launch.
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:NO forKey:@"RUINSecondaryLoginEnabled"];

    // Also pin reads to NO, so toggling the setting (or the login
    // screen switch gesture) cannot re-enable secondary mode.
    Method method = class_getInstanceMethod([NSUserDefaults class],
                                            @selector(boolForKey:));
    if (method != NULL && gOriginalBoolForKey == NULL) {
        gOriginalBoolForKey = (BOOL (*)(id, SEL, NSString *))
            method_getImplementation(method);
        method_setImplementation(method, (IMP)SiriVocabularyStubBoolForKey);
    }
    NSLog(@"[SiriVocabularyStub] secondary-device login pinned off");
}

__attribute__((constructor))
static void SiriVocabularyStubInit(void) {
    SiriVocabularyStubPinStandardLogin();
    SiriVocabularyStubInstall();
    if (!atomic_load(&gInstalled)) {
        _dyld_register_func_for_add_image(SiriVocabularyStubImageAdded);
    }
}
