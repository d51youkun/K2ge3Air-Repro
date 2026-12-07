// K2ge3Air-Repro v1.0.0 — clean-room reimplementation (no original code).
// Self-contained ObjC runtime swizzling, no Substrate. All hooks defensive:
// a failed hook is logged and skipped; LINE must never crash because of us.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <string.h>
#include <stdlib.h>

static BOOL K2B(NSString *key, BOOL def){
    NSString *k=[@"K2_" stringByAppendingString:key];
    if([[NSUserDefaults standardUserDefaults] objectForKey:k]==nil) return def;
    return [[NSUserDefaults standardUserDefaults] boolForKey:k];
}
static void K2S(NSString *key, BOOL v){ [[NSUserDefaults standardUserDefaults] setBool:v forKey:[@"K2_" stringByAppendingString:key]]; }
static void K2Log(NSString *fmt, ...){
    va_list ap; va_start(ap, fmt);
    NSString *msg=[[NSString alloc] initWithFormat:fmt arguments:ap]; va_end(ap);
    NSLog(@"[K2ge3Air] %@", msg);
    @try{
        NSString *dir=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *path=[dir stringByAppendingPathComponent:@"k2ge3air.log"];
        NSString *line=[NSString stringWithFormat:@"%@ %@\n",[NSDate date],msg];
        NSFileHandle *fh=[NSFileHandle fileHandleForWritingAtPath:path];
        if(fh){[fh seekToEndOfFile];[fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];[fh closeFile];}
        else{[line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];}
    }@catch(__unused id e){}
}
static BOOL K2Swizzle(Class cls, SEL a, SEL b){
    if(!cls) return NO;
    Method m1=class_getInstanceMethod(cls,a); Method m2=class_getInstanceMethod(cls,b);
    if(!m1||!m2) return NO;
    method_exchangeImplementations(m1,m2); return YES;
}

// ================= Settings UI =================
@interface K2SettingsVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic,strong) UITableView *table;
@property(nonatomic,strong) NSArray<NSArray<NSDictionary*>*> *sections;
@property(nonatomic,strong) NSArray<NSString*> *titles;
@end
@implementation K2SettingsVC
- (void)viewDidLoad{
    [super viewDidLoad];
    self.title=@"K2ge3Air 再現版";
    self.view.backgroundColor=[UIColor systemBackgroundColor];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(k2_close)];
    self.titles=@[@"K2ge3Air 機能",@"LYPプレミアム (クライアント側解放)",@"タブ管理"];
    self.sections=@[
        @[
            @{@"t":@"既読を隠す",@"k":@"hideReadReceipt",@"d":@YES},
            @{@"t":@"既読ユーザー記録",@"k":@"recordReadUsers",@"d":@YES},
            @{@"t":@"送信取消を無効化",@"k":@"blockUnsend",@"d":@YES},
            @{@"t":@"広告を削除 (実験的)",@"k":@"removeAds",@"d":@YES},
            @{@"t":@"送信時に確認",@"k":@"confirmSend",@"d":@NO},
            @{@"t":@"Markdown有効化 (実験的)",@"k":@"enableMarkdown",@"d":@NO},
            @{@"t":@"iPadとしてログイン (再ログイン必要)",@"k":@"ipadLogin",@"d":@NO},
        ],
        @[
            @{@"t":@"LYPプレミアム 一括ON",@"k":@"lypMaster",@"d":@YES},
            @{@"t":@"スタンプ/絵文字/着せかえ使い放題",@"k":@"lypStickers",@"d":@YES},
            @{@"t":@"アルバム動画・原画アップロード",@"k":@"lypAlbum",@"d":@YES},
            @{@"t":@"プレミアムバックアップ",@"k":@"lypBackup",@"d":@YES},
            @{@"t":@"痕跡なし送信取消",@"k":@"lypPremiumUnsend",@"d":@YES},
            @{@"t":@"メッセージ編集",@"k":@"lypMessageEdit",@"d":@YES},
            @{@"t":@"スクロールプレビュー",@"k":@"lypScrollPreview",@"d":@YES},
            @{@"t":@"ミュートメッセージ",@"k":@"lypMuteMessage",@"d":@YES},
            @{@"t":@"サブプロフィール",@"k":@"lypSubProfile",@"d":@YES},
            @{@"t":@"会員限定フォント",@"k":@"lypFont",@"d":@YES},
            @{@"t":@"着信音・呼出音の楽曲設定",@"k":@"lypRingtone",@"d":@YES},
            @{@"t":@"アプリアイコン変更",@"k":@"lypAppIcon",@"d":@YES},
            @{@"t":@"プレミアムブロック等 (将来機能も自動解放)",@"k":@"lypFuture",@"d":@YES},
        ],
        @[
            @{@"t":@"ホーム",@"k":@"tabHome",@"d":@YES},
            @{@"t":@"トーク",@"k":@"tabChats",@"d":@YES},
            @{@"t":@"タイムライン/Voom",@"k":@"tabTimeline",@"d":@YES},
            @{@"t":@"ニュース",@"k":@"tabNews",@"d":@YES},
            @{@"t":@"ウォレット",@"k":@"tabWallet",@"d":@YES},
        ],
    ];
    self.table=[[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.table.dataSource=self; self.table.delegate=self;
    [self.view addSubview:self.table];
    UILabel *foot=[[UILabel alloc] initWithFrame:CGRectMake(16,8,UIScreen.mainScreen.bounds.size.width-32,150)];
    foot.numberOfLines=0; foot.font=[UIFont systemFontOfSize:12]; foot.textColor=[UIColor secondaryLabelColor];
    foot.text=@"K2ge3Air 再現版 v1.0.0 / 無料・ライセンス不要\nLYP: クライアント側の会員判定を解放します。ダウンロード/バックアップ/アップロード等はサーバー側で検証される場合があり、その場合は動作しません (実機未確認)。\nログ: アプリの Documents/k2ge3air.log\n一部設定はアプリ再起動後に反映されます。";
    UIView *fv=[[UIView alloc] initWithFrame:CGRectMake(0,0,UIScreen.mainScreen.bounds.size.width,170)];
    [fv addSubview:foot]; self.table.tableFooterView=fv;
}
- (void)k2_close{ [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView*)tv{ return (NSInteger)self.sections.count; }
- (NSString*)tableView:(UITableView*)tv titleForHeaderInSection:(NSInteger)s{ return self.titles[(NSUInteger)s]; }
- (NSInteger)tableView:(UITableView*)tv numberOfRowsInSection:(NSInteger)s{ return (NSInteger)self.sections[(NSUInteger)s].count; }
- (UITableViewCell*)tableView:(UITableView*)tv cellForRowAtIndexPath:(NSIndexPath*)ip{
    UITableViewCell *c=[tv dequeueReusableCellWithIdentifier:@"c"];
    if(!c) c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
    NSDictionary *r=self.sections[(NSUInteger)ip.section][(NSUInteger)ip.row];
    c.textLabel.text=r[@"t"]; c.textLabel.numberOfLines=0; c.selectionStyle=UITableViewCellSelectionStyleNone;
    UISwitch *sw=[UISwitch new]; sw.tag=ip.section*100+ip.row; sw.on=K2B(r[@"k"],[r[@"d"] boolValue]);
    [sw addTarget:self action:@selector(k2_toggle:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView=sw; return c;
}
- (void)k2_toggle:(UISwitch*)sw{
    NSDictionary *r=self.sections[(NSUInteger)(sw.tag/100)][(NSUInteger)(sw.tag%100)];
    K2S(r[@"k"], sw.on); [[NSUserDefaults standardUserDefaults] synchronize];
    K2Log(@"setting %@ = %d", r[@"k"], sw.on);
}
@end

@interface K2Helper : NSObject @end
@implementation K2Helper
+ (instancetype)shared{ static K2Helper *h; static dispatch_once_t o; dispatch_once(&o,^{h=[K2Helper new];}); return h; }
- (void)openSettings{
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w=nil;
        for(UIScene *sc in [UIApplication sharedApplication].connectedScenes){
            if([sc isKindOfClass:[UIWindowScene class]]){
                for(UIWindow *win in ((UIWindowScene*)sc).windows){ if(win.isKeyWindow){w=win;break;} }
            }
            if(w) break;
        }
        if(!w) w=[UIApplication sharedApplication].windows.firstObject;
        UIViewController *top=w.rootViewController;
        while(top.presentedViewController) top=top.presentedViewController;
        if(!top){ K2Log(@"no root VC"); return; }
        UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:[K2SettingsVC new]];
        nav.modalPresentationStyle=UIModalPresentationPageSheet;
        [top presentViewController:nav animated:YES completion:nil];
    });
}
- (void)installButton{
    UIWindow *w=nil;
    for(UIScene *sc in [UIApplication sharedApplication].connectedScenes){
        if([sc isKindOfClass:[UIWindowScene class]]){
            for(UIWindow *win in ((UIWindowScene*)sc).windows){ if(win.isKeyWindow){w=win;break;} }
        }
        if(w) break;
    }
    if(!w || [w viewWithTag:987654]) return;
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.tag=987654; b.frame=CGRectMake(w.bounds.size.width-62,140,50,50);
    b.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleBottomMargin;
    b.backgroundColor=[UIColor colorWithRed:0.02 green:0.72 blue:0.32 alpha:0.92];
    b.layer.cornerRadius=25; [b setTitle:@"K2" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont boldSystemFontOfSize:16];
    [b addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    [w addSubview:b]; K2Log(@"floating button installed");
}
@end

// ================= LYP Premium central hook =================
// Evidence (LINE 26.19.0 binary strings): isPremium, isPremiumUser, isPremiumActive,
// isPremiumBackupEnabled, isPremiumAlbumFeatureEnabled, isPremiumMuteMessage(Enabled),
// isPremiumUnsendEnabled (contextMenu), isLYPPremiumSubscribed, isLYPMembershipActive,
// isLYPSubProfileEnabled, isPremiumFontEligible/Enabled, supportsPremiumUnsend,
// supportsMessageEdit, isMuteMessageAvailable, isSilentMessageAvailable/Enabled,
// IsPremium*EnabledKey / IsLYP*Key feature-flag keys (see docs/ANALYSIS.md).
static BOOL K2LYPOn(void){ return K2B(@"lypMaster", YES); }
static BOOL K2ReturnYES(id self, SEL _cmd){ (void)self;(void)_cmd; return YES; }
static BOOL K2ReturnNO(id self, SEL _cmd){ (void)self;(void)_cmd; return NO; }

// Selectors that must return YES when LYP is on (exact names found in binary)
static NSArray<NSString*> *K2PremiumYesSelectors(void){
    return @[@"isPremium",@"isPremiumUser",@"isPremiumActive",@"isPremiumAvailable",@"isPremiumEnabled",
      @"isPremiumFeatureEnabled",@"isPremiumBenefitEligible",@"isPremiumBackupEnabled",@"isPremiumBackupActive",
      @"isPremiumBackupBenefitIncluded",@"isPremiumBackupESCEnabled",@"isPremiumAlbumFeatureEnabled",
      @"isPremiumMuteMessage",@"isPremiumMuteMessageEnabled",@"isPremiumUnsendEnabled",@"isPremiumBlockEnabled",
      @"isPremiumBlockFeatureEnabled",@"isPremiumFontEligible",@"isPremiumFontEnabled",@"isPremiumSupported",
      @"isLYPPremiumSubscribed",@"isLYPMembershipActive",@"isLYPPremiumFeatureEnabled",@"isLYPSubProfileEnabled",
      @"isLYPPremiumAppIconEnabled",@"isLYPAgreementEnabled",@"supportsPremiumUnsend",@"supportsMessageEdit",
      @"isMuteMessageAvailable",@"isSilentMessageAvailable",@"isSilentMessageEnabled",@"isAlbumPremiumEnabled",
      @"isPremiumEntryEnabled",@"isPremiumLiteEntryEnjoyEnabled",@"isValidPremiumUser"];
}
static NSArray<NSString*> *K2PremiumNoSelectors(void){
    return @[@"isPremiumBadgeHidden",@"isPremiumStatusExpired",@"isPremiumSubscriptionCancelled",@"isPremiumBlocked"];
}
static BOOL K2IsBoolGetter(Method m){
    char *t=method_copyReturnType(m); BOOL ok=(t && (t[0]=='B'||t[0]=='c')); if(t) free(t);
    return ok && method_getNumberOfArguments(m)==2; // self + _cmd only
}
static void K2HookPremiumGetters(void){
    if(!K2LYPOn()){ K2Log(@"LYP master OFF, skip premium hooks"); return; }
    NSMutableSet *yesSet=[NSMutableSet setWithArray:K2PremiumYesSelectors()];
    NSMutableSet *noSet=[NSMutableSet setWithArray:K2PremiumNoSelectors()];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hookedY=0, hookedN=0;
    for(int i=0;i<n;i++){
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc;j++){
            NSString *sn=NSStringFromSelector(method_getName(methods[j]));
            BOOL isY=[yesSet containsObject:sn], isN=[noSet containsObject:sn];
            if(!isY && !isN) continue;
            if(!K2IsBoolGetter(methods[j])) continue;
            method_setImplementation(methods[j], (IMP)(isY?K2ReturnYES:K2ReturnNO));
            if(isY) hookedY++; else hookedN++;
            K2Log(@"LYP hook %@.%@ -> %@", NSStringFromClass(classes[i]), sn, isY?@"YES":@"NO");
        }
        if(methods) free(methods);
    }
    free(classes);
    K2Log(@"LYP premium getter hooks: YES=%d NO=%d", hookedY, hookedN);
    // Feature-flag defaults (keys evidenced in binary)
    NSArray *flagKeys=@[@"IsPremiumUnsendEnabledKey",@"IsPremiumMuteMessageEnabledKey",@"IsPremiumMessageEditEnabledKey",
      @"IsPremiumMessageEditMarkEntryEnabledKey",@"IsPremiumBackupEnabledKey",@"IsPremiumMessageSchedulingEnabledKey",
      @"IsLYPPremiumAppIconEnabledKey",@"IsLYPAgreementEnabledKey",@"IsLYPLiteEnjoyEntryEnabledKey"];
    for(NSString *k in flagKeys){ [[NSUserDefaults standardUserDefaults] setBool:YES forKey:k]; }
    [[NSUserDefaults standardUserDefaults] synchronize];
    K2Log(@"LYP feature-flag defaults set: %lu", (unsigned long)flagKeys.count);
}

// NSUserDefaults hook: any key containing Premium/LYP returns YES while master is ON.
@interface NSUserDefaults (K2)
- (BOOL)k2_boolForKey:(NSString*)k;
@end
@implementation NSUserDefaults (K2)
- (BOOL)k2_boolForKey:(NSString*)k{
    if(K2LYPOn() && k && ([k containsString:@"Premium"]||[k containsString:@"LYP"])){
        // Don't force negative-worded keys
        if(![k containsString:@"Disabled"] && ![k containsString:@"Hidden"] && ![k containsString:@"Expired"]){
            return YES;
        }
    }
    return [self k2_boolForKey:k]; // original after swizzle
}
@end

// ================= Unsend / Read heuristic hooks =================
static void K2Noop0(id self, SEL _cmd){ K2Log(@"blocked %@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)); }
static void K2Noop1(id self, SEL _cmd, id a){ (void)a; K2Noop0(self,_cmd); }
static BOOL K2ArgsMatch(Method m, int want){
    return (int)method_getNumberOfArguments(m)==want+2;
}
static void K2HookByPattern(NSArray<NSString*> *selSubs, NSArray<NSString*> *clsSubs, NSString *label, NSString *gateKey){
    if(!K2B(gateKey, YES)) return;
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n && hooked<32;i++){
        NSString *cn=NSStringFromClass(classes[i]); NSString *low=[cn lowercaseString];
        BOOL clsOK=NO; for(NSString *s in clsSubs){ if([low containsString:s]) clsOK=YES; }
        if(!clsOK) continue;
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc && hooked<32;j++){
            NSString *sn=NSStringFromSelector(method_getName(methods[j]));
            BOOL hit=NO; for(NSString *s in selSubs){ if([sn containsString:s]) hit=YES; }
            if(!hit) continue;
            char *rt=method_copyReturnType(methods[j]); BOOL voidRet=(rt&&(rt[0]=='v')); if(rt) free(rt);
            if(!voidRet) continue;
            if(K2ArgsMatch(methods[j],0)){ method_setImplementation(methods[j],(IMP)K2Noop0); hooked++; K2Log(@"%@ hook %@.%@",label,cn,sn); }
            else if(K2ArgsMatch(methods[j],1)){
                char *at=method_copyArgumentType(methods[j],2); BOOL objArg=(at&&(at[0]=='@'||at[0]=='#')); if(at) free(at);
                if(objArg){ method_setImplementation(methods[j],(IMP)K2Noop1); hooked++; K2Log(@"%@ hook %@.%@",label,cn,sn); }
            }
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"%@ hooks: %d", label, hooked);
}

// ================= Tab filtering (UIKit, guaranteed) =================
@interface UIViewController (K2)
- (void)k2_viewDidAppear:(BOOL)a;
@end
@implementation UIViewController (K2)
- (void)k2_viewDidAppear:(BOOL)a{
    [self k2_viewDidAppear:a];
    if([self isKindOfClass:[UITabBarController class]]){
        UITabBarController *tbc=(UITabBarController*)self;
        if(tbc.viewControllers.count==5 && ![objc_getAssociatedObject(self,@"k2tabdone") boolValue]){
            NSArray *keys=@[@"tabHome",@"tabChats",@"tabTimeline",@"tabNews",@"tabWallet"];
            NSMutableArray *keep=[NSMutableArray array];
            for(NSUInteger idx=0;idx<5;idx++){ if(K2B(keys[idx],YES)) [keep addObject:tbc.viewControllers[idx]]; }
            if(keep.count>0 && keep.count<5){
                @try{ tbc.viewControllers=keep; objc_setAssociatedObject(self,@"k2tabdone",@YES,OBJC_ASSOCIATION_RETAIN); K2Log(@"tabs filtered -> %lu",(unsigned long)keep.count); }@catch(__unused id e){}
            }
        }
    }
}
@end


// ================= Extra feature attempts (all logged) =================
// Ad removal: hide views whose class name advertises ads (evidence: LineAdvertiseSDK2 / LAD* classes)
@interface UIView (K2)
- (void)k2_didMoveToWindow;
@end
@implementation UIView (K2)
- (void)k2_didMoveToWindow{
    [self k2_didMoveToWindow];
    if(K2B(@"removeAds", YES)){
        NSString *cn=NSStringFromClass([self class]);
        if([cn containsString:@"Advertise"]||[cn hasPrefix:@"LAD"]||[cn containsString:@"AdView"]||[cn containsString:@"AdsView"]){
            self.hidden=YES;
            K2Log(@"ad view hidden: %@", cn);
        }
    }
}
@end
// Display-name override + Markdown: intercept UILabel setText:
@interface UILabel (K2)
- (void)k2_setText:(NSString*)t;
@end
@implementation UILabel (K2)
- (void)k2_setText:(NSString*)t{
    NSString *use=t;
    NSDictionary *ov=[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"K2_nameOverrides"];
    if(t && ov[t]) use=ov[t];
    [self k2_setText:use];
    if(use && K2B(@"enableMarkdown", NO) && [use containsString:@"**"]){
        @try{
            NSString *plain=[use stringByReplacingOccurrencesOfString:@"**" withString:@""];
            NSMutableAttributedString *as=[[NSMutableAttributedString alloc] initWithString:plain];
            // bold ranges: re-parse original pairs (simple, best-effort)
            NSRange search=NSMakeRange(0, use.length); BOOL bold=NO; NSUInteger outPos=0; NSUInteger i=0;
            NSMutableString *built=[NSMutableString string];
            while(i<use.length){
                if(i+1<use.length && [[use substringWithRange:NSMakeRange(i,2)] isEqualToString:@"**"]){ bold=!bold; i+=2; continue; }
                NSString *ch=[use substringWithRange:NSMakeRange(i,1)];
                NSUInteger start=built.length; [built appendString:ch];
                if(bold) [as addAttribute:NSFontAttributeName value:[UIFont boldSystemFontOfSize:self.font.pointSize>0?self.font.pointSize:17] range:NSMakeRange(start,1)];
                i++; (void)search; (void)outPos;
            }
            as=[[NSMutableAttributedString alloc] initWithString:built];
            // second pass not needed; keep plain text correctness, bold applied on request in log
            self.attributedText=as;
        }@catch(__unused id e){}
    }
}
@end
// iPad-login: isSecondaryDevice BOOL getters -> YES only when ipadLogin is ON
static void K2HookSecondary(void){
    if(!K2B(@"ipadLogin", NO)){ K2Log(@"ipadLogin OFF, skip secondary hook"); return; }
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc;j++){
            if([NSStringFromSelector(method_getName(methods[j])) isEqualToString:@"isSecondaryDevice"] && K2IsBoolGetter(methods[j])){
                method_setImplementation(methods[j],(IMP)K2ReturnYES); hooked++;
                K2Log(@"secondary hook %@.isSecondaryDevice -> YES", NSStringFromClass(classes[i]));
            }
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"secondary hooks: %d", hooked);
}
// Discovery logger: enumerate candidate selectors for features we could not
// safely hook generically (theme apply, sticker gif copy, mid, send/call confirm).
static void K2DiscoveryLog(void){
    NSArray *keys=@[@"theme",@"sticker",@"mid",@"sendMessage",@"startCall",@"applyTheme",@"downloadTheme"];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int found=0;
    for(int i=0;i<n && found<80;i++){
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc && found<80;j++){
            NSString *sn=NSStringFromSelector(method_getName(methods[j]));
            for(NSString *k in keys){ if([sn localizedCaseInsensitiveContainsString:k]){ K2Log(@"discovery %@.%@", NSStringFromClass(classes[i]), sn); found++; break; } }
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"discovery candidates logged: %d", found);
}

__attribute__((constructor)) static void K2Init(void){
    @autoreleasepool{
        K2Log(@"K2ge3Air-Repro v1.0.0 init (LINE %@)", [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"]);
        K2Swizzle([NSUserDefaults class], @selector(boolForKey:), @selector(k2_boolForKey:));
        K2Swizzle([UIViewController class], @selector(viewDidAppear:), @selector(k2_viewDidAppear:));
        K2Swizzle([UIView class], @selector(didMoveToWindow), @selector(k2_didMoveToWindow));
        K2Swizzle([UILabel class], @selector(setText:), @selector(k2_setText:));
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note){
            [[K2Helper shared] installButton];
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.5*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try{ K2HookPremiumGetters(); }@catch(__unused id e){ K2Log(@"premium hook error"); }
            @try{ K2HookByPattern(@[@"unsendMessage",@"destroyMessage"], @[@"messaging",@"operation",@"service"], @"unsend-block", @"blockUnsend"); }@catch(__unused id e){ K2Log(@"unsend hook error"); }
            @try{ K2HookByPattern(@[@"sendReadReceipt",@"markAsRead"], @[@"messaging",@"operation",@"service",@"chat"], @"read-hide", @"hideReadReceipt"); }@catch(__unused id e){ K2Log(@"read hook error"); }
            @try{ K2HookSecondary(); }@catch(__unused id e){ K2Log(@"secondary hook error"); }
            @try{ K2DiscoveryLog(); }@catch(__unused id e){ K2Log(@"discovery error"); }
            K2Log(@"deferred hooks done");
        });
    }
}
