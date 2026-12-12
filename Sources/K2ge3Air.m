// K2ge3Air-Repro v1.4.0 — clean-room reimplementation (no original code).
// v1.4.0 (device crash-loop fix + settings entry): the 2026-12-12 report
// "touch an LYP setting and it crashes from the next launch" is explained
// by infinite recursion in the NSUserDefaults boolForKey: swizzle: it
// consulted K2LYPOn(), which read the saved K2_lypMaster value through
// the swizzled boolForKey:, re-entering itself forever (stack overflow).
// Before the switch was ever touched the key was absent, K2B returned the
// default without calling boolForKey:, and launches worked — exactly the
// reported trigger. Fixes: K2B/K2I read via objectForKey: (never through
// the swizzled selector), the LYP master state is cached in a plain BOOL
// refreshed at stage 0 / on toggle, boolForKey: answers YES only for an
// exact allowlist of known premium flag keys (K2_ keys excluded, type
// checked, re-entrancy guarded), and the swizzle is installed only when
// LYP is ON. Premium getter replacement is stricter (exact BOOL return
// type, system/K2 classes skipped) and split from flag-default writes
// into separate checkpointed steps; a crash during a step auto-disables
// that step (LYP: master persisted OFF) so the next launch recovers.
// The build also switches to ARC (-fobjc-arc) and drops the manual
// retain/release the MRC build required. Settings entry: a "LINE Mod"
// button is pinned to the bottom of LINE's own settings screen when it
// is detected (exploratory, logged); the floating K2 button is hidden
// only after that entry installs successfully, otherwise it stays.
// v1.3.0: RUIN features not yet ported, all exploratory and default OFF
// (settings search is always on, own-UI only): read-up-to-this-message
// from the long-press menu (explicit tap only; the message/room/receiver
// must all be verified at runtime or nothing is called), profile-image
// save from image viewers, Flex JSON copy (developer), chat input capped
// at 3 lines, local notification on observed incoming messages, and
// seasonal chat effects as discovery logging only (the period-window
// rewrite still needs LINE's Thrift request context — not faked).
// v1.2.1 (crash fix + isolation instrumentation, no new features): the
// 2026-12-09 .ips files (5 crashes) all point at K2HitSummary —
// doesNotRecognizeSelector (SIGABRT) and objc_msgSend bad access. Root
// cause: this file is built WITHOUT ARC, and K2Hits()/K2LogDir()/
// K2OrigIMPs()/K2SendButtons() stored autoreleased objects in statics
// without retaining them, so after the pool drained they were dangling
// pointers; messaging freed/reused memory then threw or faulted. All
// statics now own their objects (+1), pending-confirmation and theme
// context references are retained, and K2Hit/K2HitSummary are fully
// type-checked and @try-guarded so summary generation can never crash.
// Device report 2026-12-10 — v1.2.0 in AppNext/LiveContainer shows the
// login screen, then drops to the home screen ~1 s later (stage-3 log and
// settings footer both call K2HitSummary, so likely the same root cause).
// Each stage-2 hook now writes its name synchronously
// (fflush+fsync) to Documents/LINEMod/last_hook.txt before installing
// ("ALL_DONE" when finished), installs are dispersed 0.25 s apart, and the
// next launch logs the previous launch's final checkpoint — so one more
// crash identifies the exact hook. Safe-mode launches checkpoint
// "SAFE_MODE" so a crash there proves the hooks are not involved.
// v1.2.0: RUIN 0.5.23/0.5.4 analysis applied (see docs/RUIN.md): generic
// pending-record confirmation for call start / camera on / call end,
// experimental My-Themes registration via the captured OwnedThemeProduct
// CoreData context (registration only — applying stays with LINE's own
// My Themes screen, exactly RUIN's shipping behaviour), mute-send via the
// native SendButtonLongPress view-model gate, and a secondary-login mode
// toggle wired into the login screen. Seasonal chat effects are deferred
// (discovery logging only): the meta-rewrite needs LINE's Thrift request
// context, which we cannot capture safely yet.
// v1.1.1 (device-report fixes): settings table rewritten with a dedicated
// cell subclass + prepareForReuse (v1.1.0 ghost/double-drawn rows on scroll);
// log folder Documents/LINEMod/ is created at the very start of the
// constructor and the launch log file is written immediately (paired with
// UIFileSharingEnabled patched into the host Info.plist at inject time so
// the Files app can actually see it); launch-guard safe mode hardened
// (marker cleared only after 15 s AND main UI reached, threshold 2 unstable
// launches) and all hook installs deferred until after the main UI is up,
// each individually guarded and reach-logged.
// v1.1.0: hook points re-derived from a static analysis of the RUIN 0.5.16
// tweak's *approach* (see docs/RUIN.md); every target was cross-checked
// against the LINE 26.19.0 binary. No RUIN code or binary is reused.
// Self-contained ObjC runtime swizzling, no Substrate. All hooks defensive:
// a failed hook is logged and skipped; LINE must never crash because of us.
// Feature hooks are installed lazily (only when their setting is ON) and
// every hook records hit counts to Documents/k2ge3air.log. A launch-guard
// safe mode disables all hooks after repeated unstable launches.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>
#import <CoreText/CoreText.h>
#import <CoreData/CoreData.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>

#define K2_VERSION @"1.4.0"

// ================= prefs / log / hits =================
// v1.4.0: read prefs via objectForKey: only. boolForKey: is swizzled by
// the LYP hook, and reading our own keys through it recursed infinitely
// once K2_lypMaster had been saved (the 2026-12-12 crash loop).
static BOOL K2B(NSString *key, BOOL def){
    NSString *k=[@"K2_" stringByAppendingString:key];
    id v=[[NSUserDefaults standardUserDefaults] objectForKey:k];
    if(![v isKindOfClass:[NSNumber class]]) return def;
    return [v boolValue];
}
static void K2S(NSString *key, BOOL v){ [[NSUserDefaults standardUserDefaults] setBool:v forKey:[@"K2_" stringByAppendingString:key]]; }
static NSInteger K2I(NSString *key, NSInteger def){
    NSString *k=[@"K2_" stringByAppendingString:key];
    id v=[[NSUserDefaults standardUserDefaults] objectForKey:k];
    if(![v isKindOfClass:[NSNumber class]]) return def;
    return [v integerValue];
}
// v1.1.1: the log lives in its own folder, Documents/LINEMod/, which is
// created before anything else runs (see K2BootstrapFiles in the ctor).
static NSString *K2LogDir(void){
    static NSString *dir; static dispatch_once_t o;
    dispatch_once(&o,^{
        NSString *docs=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        dir=[docs stringByAppendingPathComponent:@"LINEMod"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return dir;
}
static NSString *K2LogPath(void){ return [K2LogDir() stringByAppendingPathComponent:@"k2ge3air.log"]; }
// Called as the very first step of the constructor: makes sure the folder
// and the log file exist on disk from the moment the dylib is loaded, even
// if every later stage fails. Also drops a small README so the folder is
// self-explanatory when browsed from the Files app.
static void K2BootstrapFiles(void){
    @try{
        NSString *path=K2LogPath();
        NSFileManager *fm=[NSFileManager defaultManager];
        if(![fm fileExistsAtPath:path]) [@"LINE Mod log\n" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSString *readme=[K2LogDir() stringByAppendingPathComponent:@"README.txt"];
        if(![fm fileExistsAtPath:readme])
            [@"LINE Mod (K2ge3Air-Repro) のログフォルダです。\nk2ge3air.log を開発側へ送ると、効いていない機能の特定に役立ちます。\nstate/ にはセーフモード判定用の状態ファイルが入ります。\n" writeToFile:readme atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }@catch(__unused id e){}
}
static void K2Log(NSString *fmt, ...){
    va_list ap; va_start(ap, fmt);
    NSString *msg=[[NSString alloc] initWithFormat:fmt arguments:ap]; va_end(ap);
    NSLog(@"[K2ge3Air] %@", msg);
    @try{
        NSString *path=K2LogPath();
        NSString *line=[NSString stringWithFormat:@"%@ %@\n",[NSDate date],msg];
        NSFileHandle *fh=[NSFileHandle fileHandleForWritingAtPath:path];
        if(fh){[fh seekToEndOfFile];[fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];[fh closeFile];}
        else{[line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];}
    }@catch(__unused id e){}
}
// v1.2.1: per-hook checkpoint file. Written synchronously (fflush+fsync)
// immediately BEFORE each hook install, so if the process dies during an
// install the file still names that hook on the next launch.
static NSString *K2LastHookPath(void){ return [K2LogDir() stringByAppendingPathComponent:@"last_hook.txt"]; }
static void K2Checkpoint(NSString *name){
    @try{
        FILE *f=fopen([K2LastHookPath() UTF8String],"w");
        if(f){ fprintf(f,"%s\n",[name UTF8String]); fflush(f); fsync(fileno(f)); fclose(f); }
    }@catch(__unused id e){}
}
static NSString *K2ReadCheckpoint(void){
    @try{
        NSString *s=[NSString stringWithContentsOfFile:K2LastHookPath() encoding:NSUTF8StringEncoding error:nil];
        return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }@catch(__unused id e){ return nil; }
}
static NSMutableDictionary<NSString*,NSNumber*> *K2Hits(void){
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o,^{ d=[[NSMutableDictionary alloc] init]; });
    return d;
}
static void K2Hit(NSString *name){
    if(![name isKindOfClass:[NSString class]] || name.length==0) return;
    @try{
        @synchronized(K2Hits()){
            id cur=K2Hits()[name];
            NSInteger n=[cur isKindOfClass:[NSNumber class]]? [cur integerValue] : 0;
            K2Hits()[name]=@(n+1);
        }
    }@catch(__unused id e){}
}
// Must never crash: called from the settings viewDidLoad and init timers.
static NSString *K2HitSummary(void){
    @try{
        @synchronized(K2Hits()){
            NSDictionary *snap=[K2Hits() copy];
            if(![snap isKindOfClass:[NSDictionary class]] || snap.count==0) return @"(no hits yet)";
            NSMutableArray *keys=[NSMutableArray array];
            for(id k in snap.allKeys) if([k isKindOfClass:[NSString class]]) [keys addObject:k];
            [keys sortUsingSelector:@selector(compare:)];
            NSMutableArray *parts=[NSMutableArray array];
            for(NSString *k in keys){
                id v=snap[k];
                [parts addObject:[NSString stringWithFormat:@"%@=%@",k,
                    [v isKindOfClass:[NSNumber class]]? v : @"?"]];
            }
            return parts.count? [parts componentsJoinedByString:@", "] : @"(no hits yet)";
        }
    }@catch(__unused id e){ return @"(hit summary unavailable)"; }
}
static BOOL K2Swizzle(Class cls, SEL a, SEL b){
    if(!cls) return NO;
    Method m1=class_getInstanceMethod(cls,a); Method m2=class_getInstanceMethod(cls,b);
    if(!m1||!m2) return NO;
    method_exchangeImplementations(m1,m2); return YES;
}
static BOOL K2SwizzleClass(Class cls, SEL a, SEL b){
    if(!cls) return NO;
    Method m1=class_getClassMethod(cls,a); Method m2=class_getClassMethod(cls,b);
    if(!m1||!m2) return NO;
    method_exchangeImplementations(m1,m2); return YES;
}
static NSString *K2DataDir(void){
    // v1.1.1: state/readers/themes/fonts now live under Documents/LINEMod/state
    // so everything the tweak writes is in the one Files-visible folder.
    NSString *dir=[K2LogDir() stringByAppendingPathComponent:@"state"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
static BOOL K2IsMID(NSString *s){
    if(![s isKindOfClass:[NSString class]] || s.length!=33 || ![s hasPrefix:@"u"]) return NO;
    NSCharacterSet *hex=[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    for(NSUInteger i=1;i<s.length;i++){ if(![hex characterIsMember:[s characterAtIndex:i]]) return NO; }
    return YES;
}

// ================= safe mode (launch guard) =================
static BOOL K2SafeMode=NO;
static void K2RefreshLYPCache(void); // defined in the LYP section
static NSString *K2StatePath(void){ return [K2DataDir() stringByAppendingPathComponent:@"state.plist"]; }
static NSMutableDictionary *K2State(void){
    NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:K2StatePath()];
    return d? [d mutableCopy] : [NSMutableDictionary dictionary];
}
static void K2StateSave(NSDictionary *d){ [d writeToFile:K2StatePath() atomically:YES]; }

// ================= readers store (RUIN-style local record) =================
// RUIN records LineOperation type 55 (read-up-to: param2=reader MID,
// param3=messageID) into a local store and shows name+time per message.
// We keep the same model: {chatMID: {messageID: [{mid, ts}]}} in a plist.
@interface K2Readers : NSObject
+ (void)recordChat:(NSString*)chat message:(NSString*)msg mid:(NSString*)mid;
+ (NSDictionary*)all;
+ (void)clear;
@end
@implementation K2Readers
+ (NSString*)path{ return [K2DataDir() stringByAppendingPathComponent:@"readers.plist"]; }
+ (NSMutableDictionary*)loadStore{
    NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:[self path]];
    return d? [d mutableCopy] : [NSMutableDictionary dictionary];
}
+ (void)recordChat:(NSString*)chat message:(NSString*)msg mid:(NSString*)mid{
    if(!chat || !msg || !K2IsMID(mid)) return;
    @synchronized(self){
        NSMutableDictionary *all=[self loadStore];
        NSMutableDictionary *byMsg=[all[chat] mutableCopy] ?: [NSMutableDictionary dictionary];
        NSMutableArray *list=[byMsg[msg] mutableCopy] ?: [NSMutableArray array];
        for(NSDictionary *e in list){ if([e[@"mid"] isEqualToString:mid]) return; }
        [list addObject:@{@"mid":mid, @"ts":@([[NSDate date] timeIntervalSince1970])}];
        byMsg[msg]=list; all[chat]=byMsg;
        [all writeToFile:[self path] atomically:YES];
        K2Hit(@"readers.record"); K2Log(@"readers record chat=%@ msg=%@ mid=%@", chat, msg, mid);
    }
}
+ (NSDictionary*)all{ @synchronized(self){ return [self loadStore]; } }
+ (void)clear{ @synchronized(self){ [[NSFileManager defaultManager] removeItemAtPath:[self path] error:nil]; } }
@end

// ================= forward decls =================
@interface K2Helper : NSObject
+ (instancetype)shared;
- (void)openSettings;
- (void)installButton;
- (void)tryInstallSettingsEntry:(UIViewController*)vc;
- (void)toast:(NSString*)msg;
- (UIViewController*)topVC;
- (void)k2_toggleLoginMode;
@end
// Implemented in the v1.2.0 section below; called from the viewDidAppear hook.
static void K2OnVCAppeared(UIViewController *vc);
// Implemented in the v1.2.0 section below; called from K2ThemeVC.
static void K2ThemeRegisterDownloaded(NSArray<NSDictionary*> *jobs, void (^done)(NSString *summary));

// ================= sub VCs =================
@interface K2ReadersVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic,strong) UITableView *table;
@property(nonatomic,strong) NSArray<NSString*> *rows;
@end
@implementation K2ReadersVC
- (void)viewDidLoad{
    [super viewDidLoad]; self.title=@"既読ユーザー記録";
    self.view.backgroundColor=[UIColor systemBackgroundColor];
    NSMutableArray *rows=[NSMutableArray array];
    NSDictionary *all=[K2Readers all];
    for(NSString *chat in all){
        for(NSString *msg in all[chat]){
            for(NSDictionary *e in all[chat][msg]){
                NSDate *d=[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]];
                [rows addObject:[NSString stringWithFormat:@"chat %@\nmsg %@\n%@  %@", [chat substringToIndex:MIN(13,chat.length)], msg, e[@"mid"], d]];
            }
        }
    }
    self.rows=rows;
    self.table=[[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.table.dataSource=self; self.table.delegate=self;
    [self.view addSubview:self.table];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"全消去" style:UIBarButtonItemStylePlain target:self action:@selector(k2_clear)];
}
- (void)k2_clear{ [K2Readers clear]; self.rows=@[]; [self.table reloadData]; }
- (NSInteger)tableView:(UITableView*)tv numberOfRowsInSection:(NSInteger)s{ return self.rows.count>0?(NSInteger)self.rows.count:1; }
- (UITableViewCell*)tableView:(UITableView*)tv cellForRowAtIndexPath:(NSIndexPath*)ip{
    UITableViewCell *c=[tv dequeueReusableCellWithIdentifier:@"c"];
    if(!c) c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
    c.textLabel.numberOfLines=0; c.selectionStyle=UITableViewCellSelectionStyleNone;
    c.textLabel.text=self.rows.count>0? self.rows[(NSUInteger)ip.row] : @"記録はまだありません。\n記録はこの端末で観測できた既読イベントのみです (RUIN方式: 受信オペレーション type55 の観測)。観測できない経路の既読は記録されません。";
    return c;
}
@end

@interface K2ThemeVC : UIViewController <UITextFieldDelegate>
@property(nonatomic,strong) UITextField *pidField;
@property(nonatomic,strong) UITextField *verField;
@property(nonatomic,strong) UILabel *status;
@end
@implementation K2ThemeVC
- (NSString*)themesDir{ NSString *d=[K2DataDir() stringByAppendingPathComponent:@"themes"]; [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil]; return d; }
- (UIButton*)btn:(NSString*)t y:(CGFloat)y action:(SEL)a{
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.frame=CGRectMake(20,y,self.view.bounds.size.width-40,44);
    b.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [b setTitle:t forState:UIControlStateNormal]; b.titleLabel.font=[UIFont systemFontOfSize:16];
    [b addTarget:self action:a forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b]; return b;
}
- (void)viewDidLoad{
    [super viewDidLoad]; self.title=@"テーマ (RUIN方式DL)";
    self.view.backgroundColor=[UIColor systemBackgroundColor];
    CGFloat w=self.view.bounds.size.width;
    self.pidField=[[UITextField alloc] initWithFrame:CGRectMake(20,90,w-40,40)];
    self.pidField.placeholder=@"テーマのプロダクトID (UUID形式)";
    self.pidField.borderStyle=UITextBorderStyleRoundedRect; self.pidField.autocapitalizationType=UITextAutocapitalizationTypeNone; self.pidField.autocorrectionType=UITextAutocorrectionTypeNo;
    [self.view addSubview:self.pidField];
    self.verField=[[UITextField alloc] initWithFrame:CGRectMake(20,140,w-40,40)];
    self.verField.placeholder=@"バージョン (例: 1000000)"; self.verField.borderStyle=UITextBorderStyleRoundedRect; self.verField.keyboardType=UIKeyboardTypeNumberPad;
    [self.view addSubview:self.verField];
    [self btn:@"theme.zip をダウンロード" y:195 action:@selector(k2_download)];
    [self btn:@"テーマショップを開く" y:245 action:@selector(k2_shop)];
    [self btn:@"LINEのテーマ設定を開く" y:295 action:@selector(k2_themeSettings)];
    [self btn:@"ダウンロード済み一覧をログに出力" y:345 action:@selector(k2_list)];
    [self btn:@"ダウンロード済みをマイテーマに登録 (実験的)" y:395 action:@selector(k2_register)];
    self.status=[[UILabel alloc] initWithFrame:CGRectMake(20,450,w-40,220)];
    self.status.numberOfLines=0; self.status.font=[UIFont systemFontOfSize:12]; self.status.textColor=[UIColor secondaryLabelColor];
    self.status.text=@"RUIN方式: shop.line-scdn.net の theme.zip URLを組み立てて直接取得します。\n【v1.2.0】マイテーマ登録 (実験的): 先に「LINEのテーマ設定を開く」から純正のテーマ管理画面を一度開いてください (登録先のCoreDataコンテキストを捕捉します)。その後この画面に戻って登録ボタンを押すと、OwnedThemeProduct へ書き込みを試みます。登録できても適用はされません — 適用は純正のマイテーマ画面で選んでください (RUINでも自動適用は未成立)。サーバーが応答しない場合は取得できません。";
    [self.view addSubview:self.status];
}
+ (NSString*)themeURLForID:(NSString*)pid version:(NSString*)ver{
    if(pid.length<6 || ver.length==0) return nil;
    // RUIN template: /themeshop/v1/products/{id[0:2]}/{id[2:2]}/{id[4:2]}/{id}/{latestVersion}/IOS/theme.zip
    NSString *a=[pid substringWithRange:NSMakeRange(0,2)];
    NSString *b=[pid substringWithRange:NSMakeRange(2,2)];
    NSString *c=[pid substringWithRange:NSMakeRange(4,2)];
    return [NSString stringWithFormat:@"https://shop.line-scdn.net/themeshop/v1/products/%@/%@/%@/%@/%@/IOS/theme.zip", a,b,c,pid,ver];
}
- (void)k2_download{
    NSString *pid=[self.pidField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *ver=[self.verField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *url=[K2ThemeVC themeURLForID:pid version:ver];
    if(!url){ [[K2Helper shared] toast:@"プロダクトIDとバージョンを入力してください"]; return; }
    K2Log(@"theme DL start %@", url); self.status.text=[@"取得中: " stringByAppendingString:url];
    NSURL *u=[NSURL URLWithString:url];
    [[[NSURLSession sharedSession] downloadTaskWithURL:u completionHandler:^(NSURL *loc, NSURLResponse *resp, NSError *err){
        dispatch_async(dispatch_get_main_queue(), ^{
            NSHTTPURLResponse *h=(NSHTTPURLResponse*)resp;
            if(err || !loc || h.statusCode!=200){
                self.status.text=[NSString stringWithFormat:@"取得失敗 (HTTP %ld) %@", (long)h.statusCode, err?err.localizedDescription:@""];
                K2Log(@"theme DL failed status=%ld err=%@", (long)h.statusCode, err); return;
            }
            NSString *dest=[[self themesDir] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.zip", pid, ver]];
            [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
            NSError *mv=nil; [[NSFileManager defaultManager] moveItemAtPath:loc.path toPath:dest error:&mv];
            NSDictionary *attr=[[NSFileManager defaultManager] attributesOfItemAtPath:dest error:nil];
            self.status.text=[NSString stringWithFormat:@"保存しました: %@ (%@ bytes)\nLINEのテーマ設定から適用を確認してください。", dest.lastPathComponent, attr[NSFileSize]];
            K2Hit(@"theme.download"); K2Log(@"theme DL saved %@ size=%@", dest, attr[NSFileSize]);
        });
    }] resume];
}
- (void)k2_open:(NSString*)url{ [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url] options:@{} completionHandler:^(BOOL ok){ K2Log(@"open %@ -> %d", url, ok); }]; }
- (void)k2_shop{ [self k2_open:@"line://shop/theme"]; }
- (void)k2_themeSettings{ [self k2_open:@"line://nv/themeSettingsMenu"]; }
- (void)k2_list{
    NSArray *files=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self themesDir] error:nil];
    K2Log(@"theme files: %@", files); [[K2Helper shared] toast:[NSString stringWithFormat:@"%lu 件 (詳細はログ)", (unsigned long)files.count]];
}
// v1.2.0: hand the downloaded zips to the registration bridge implemented
// in the v1.2.0 section (K2ThemeRegisterDownloaded). Result comes back as
// a human-readable summary string for the status label + the log.
- (void)k2_register{
    NSArray *files=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self themesDir] error:nil];
    NSMutableArray *jobs=[NSMutableArray array];
    for(NSString *f in files){
        if(![f hasSuffix:@".zip"]) continue;
        NSString *base=[f stringByDeletingPathExtension]; // "<pid>-<version>"
        NSRange r=[base rangeOfString:@"-" options:NSBackwardsSearch];
        if(r.location==NSNotFound) continue;
        [jobs addObject:@{@"pid":[base substringToIndex:r.location], @"path":[[self themesDir] stringByAppendingPathComponent:f]}];
    }
    if(jobs.count==0){ self.status.text=@"登録対象の theme.zip がありません。先にダウンロードしてください。"; return; }
    self.status.text=@"登録を試みています… (結果はログにも残ります)";
    K2ThemeRegisterDownloaded(jobs, ^(NSString *summary){
        self.status.text=summary;
    });
}
@end

@interface K2MidVC : UIViewController
@property(nonatomic,strong) UITextField *midField;
@end
@implementation K2MidVC
- (void)viewDidLoad{
    [super viewDidLoad]; self.title=@"MID検索・コピー";
    self.view.backgroundColor=[UIColor systemBackgroundColor];
    CGFloat w=self.view.bounds.size.width;
    self.midField=[[UITextField alloc] initWithFrame:CGRectMake(20,90,w-40,40)];
    self.midField.placeholder=@"MID (u + 32桁の16進数)";
    self.midField.borderStyle=UITextBorderStyleRoundedRect; self.midField.autocapitalizationType=UITextAutocapitalizationTypeNone; self.midField.autocorrectionType=UITextAutocorrectionTypeNo;
    [self.view addSubview:self.midField];
    UIButton *b1=[UIButton buttonWithType:UIButtonTypeSystem]; b1.frame=CGRectMake(20,145,w-40,44);
    [b1 setTitle:@"このMIDのプロフィールを開く" forState:UIControlStateNormal];
    [b1 addTarget:self action:@selector(k2_openProfile) forControlEvents:UIControlEventTouchUpInside]; [self.view addSubview:b1];
    UIButton *b2=[UIButton buttonWithType:UIButtonTypeSystem]; b2.frame=CGRectMake(20,195,w-40,44);
    [b2 setTitle:@"表示中チャットのMIDをコピー" forState:UIControlStateNormal];
    [b2 addTarget:self action:@selector(k2_copyChatMID) forControlEvents:UIControlEventTouchUpInside]; [self.view addSubview:b2];
    UILabel *note=[[UILabel alloc] initWithFrame:CGRectMake(20,250,w-40,140)];
    note.numberOfLines=0; note.font=[UIFont systemFontOfSize:12]; note.textColor=[UIColor secondaryLabelColor];
    note.text=@"検索は RUIN方式 (line://nv/profilePopup/mid=...) でLINEに表示を依頼します。友だち追加やメッセージ送信はしません。";
    [self.view addSubview:note];
}
- (void)k2_openProfile{
    NSString *mid=[self.midField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if(!K2IsMID(mid)){ [[K2Helper shared] toast:@"MIDの形式が違います (u+32桁16進数)"]; return; }
    NSString *url=[@"line://nv/profilePopup/mid=" stringByAppendingString:mid];
    K2Log(@"mid search %@", mid); K2Hit(@"mid.search");
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url] options:@{} completionHandler:^(BOOL ok){
        K2Log(@"mid profile open -> %d", ok);
        if(!ok) [[K2Helper shared] toast:@"プロフィールを開けませんでした"];
    }];
}
// RUIN: Chat.mid from the active ChatViewController.chat
+ (NSString*)currentChatMID{
    UIViewController *top=[[K2Helper shared] topVC];
    NSMutableArray *stack=[NSMutableArray array]; if(top) [stack addObject:top];
    while(stack.count){
        UIViewController *vc=stack.lastObject; [stack removeLastObject];
        if([NSStringFromClass([vc class]) containsString:@"ChatViewController"]){
            @try{
                id chat=[vc valueForKey:@"chat"];
                for(NSString *k in @[@"mid",@"chatMID",@"id"]){
                    @try{ id v=[chat valueForKey:k]; if(K2IsMID(v)) return v; }@catch(__unused id e){}
                }
            }@catch(__unused id e){}
        }
        for(UIViewController *ch in vc.childViewControllers) [stack addObject:ch];
        if(vc.presentedViewController) [stack addObject:vc.presentedViewController];
    }
    return nil;
}
- (void)k2_copyChatMID{
    NSString *mid=[K2MidVC currentChatMID];
    if(mid){ [UIPasteboard generalPasteboard].string=mid; K2Hit(@"mid.copy"); K2Log(@"mid copied %@", mid); [[K2Helper shared] toast:@"MIDをコピーしました"]; }
    else{ K2Log(@"mid copy: current chat MID not found"); [[K2Helper shared] toast:@"表示中チャットのMIDを取得できませんでした (ログ参照)"]; }
}
@end

// ================= Settings UI =================
// v1.1.1: dedicated cell subclass. v1.1.0 configured dequeued cells inline
// and never reset accessoryType, so a cell first used for a disclosure row
// kept stale accessory state when reused for a switch row (and vice versa),
// producing the doubled/offset "ghost" rows seen on device while scrolling.
// Here every visual property is cleared in prepareForReuse AND fully set in
// every configuration branch, so reuse cannot leak state between rows.
@interface K2Cell : UITableViewCell
@end
@implementation K2Cell
- (void)prepareForReuse{
    [super prepareForReuse];
    self.textLabel.text=nil;
    self.detailTextLabel.text=nil;
    self.accessoryView=nil;
    self.accessoryType=UITableViewCellAccessoryNone;
    self.selectionStyle=UITableViewCellSelectionStyleDefault;
}
@end

@interface K2SettingsVC: UIViewController <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate, UISearchBarDelegate>
@property(nonatomic,strong) UITableView *table;
@property(nonatomic,strong) NSArray<NSArray<NSDictionary*>*> *sections;
@property(nonatomic,strong) NSArray<NSString*> *titles;
@property(nonatomic,copy) NSString *k2Query;
- (NSArray<NSArray<NSDictionary*>*>*)k2VisibleSections;
- (NSArray<NSString*>*)k2VisibleTitles;
@end
@implementation K2SettingsVC
- (void)viewDidLoad{
[super viewDidLoad];
self.title=@"LINE Mod 設定";
self.view.backgroundColor=[UIColor systemBackgroundColor];
self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(k2_close)];
self.titles=@[@"K2ge3Air 機能",@"RUIN未移植 (探索型/既定OFF)",@"LYPプレミアム (クライアント側)",@"タブ管理"];
self.sections=@[
@[
@{@"t":@"既読を隠す (RUIN方式: readUpTo遮断)",@"k":@"hideReadReceipt",@"d":@YES},
@{@"t":@"既読ユーザー記録 (RUIN方式)",@"k":@"recordReadUsers",@"d":@YES},
@{@"t":@"既読ユーザー記録を表示",@"act":@"readers"},
@{@"t":@"送信取消を無効化",@"k":@"blockUnsend",@"d":@YES},
@{@"t":@"広告を削除",@"k":@"removeAds",@"d":@YES},
@{@"t":@"ホームおすすめ欄を削除",@"k":@"hideRecommendations",@"d":@YES},
@{@"t":@"音声入力ボタンを隠す (実験的)",@"k":@"hideVoiceInput",@"d":@NO},
@{@"t":@"送信時に確認",@"k":@"confirmSend",@"d":@NO},
@{@"t":@"送信確認する最低人数 (0=全グループ)",@"intk":@"confirmMinMembers"},
@{@"t":@"通話開始時に確認 (RUIN方式)",@"k":@"confirmCall",@"d":@NO},
@{@"t":@"カメラON時に確認 (RUIN方式)",@"k":@"confirmCamera",@"d":@NO},
@{@"t":@"通話終了時に確認 (RUIN方式)",@"k":@"confirmEndCall",@"d":@NO},
@{@"t":@"年齢確認をスキップ",@"k":@"bypassAge",@"d":@NO},
@{@"t":@"カスタムフォント (OTF/TTF)",@"k":@"customFont",@"d":@NO},
@{@"t":@"フォントファイルを選択",@"act":@"font"},
@{@"t":@"Markdown有効化 (実験的)",@"k":@"enableMarkdown",@"d":@NO},
@{@"t":@"iPadとしてログイン (再ログイン必要)",@"k":@"ipadLogin",@"d":@NO},
@{@"t":@"サブ端末モード (ON=サブ端末 / 切替は再起動後)",@"k":@"secondaryMode",@"d":@YES},
@{@"t":@"テーマDL・管理 (RUIN方式)",@"act":@"themes"},
@{@"t":@"MID検索・コピー",@"act":@"mid"},
@{@"t":@"次回起動をセーフモードにする",@"k":@"forceSafeNext",@"d":@NO},
],
@[
@{@"t":@"このメッセージまで既読 (長押しメニュー・探索型)",@"k":@"readUpToHere",@"d":@NO},
@{@"t":@"プロフィール画像を保存 (ビューア・探索型)",@"k":@"profileImageSave",@"d":@NO},
@{@"t":@"Flex JSONコピー (開発者向け・探索型)",@"k":@"flexJSONCopy",@"d":@NO},
@{@"t":@"入力欄の拡張は最大3行まで (探索型)",@"k":@"inputMax3Lines",@"d":@NO},
@{@"t":@"新着メッセージのローカル通知 (起動中のみ・探索型)",@"k":@"localNotify",@"d":@NO},
@{@"t":@"季節・トークエフェクト調査ログ (期間解除は未成立)",@"k":@"seasonalDiscovery",@"d":@NO},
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
@{@"t":@"サイレントメッセージ (ラボ有効化)",@"k":@"silentMessage",@"d":@YES},
@{@"t":@"サブプロフィール",@"k":@"lypSubProfile",@"d":@YES},
@{@"t":@"会員限定フォント",@"k":@"lypFont",@"d":@YES},
@{@"t":@"着信音・呼出音の楽曲設定",@"k":@"lypRingtone",@"d":@YES},
@{@"t":@"アプリアイコン変更",@"k":@"lypAppIcon",@"d":@YES},
@{@"t":@"プレミアムブロック等 (将来機能も自動)",@"k":@"lypFuture",@"d":@YES},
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
self.table.backgroundColor=[UIColor systemBackgroundColor];
self.table.rowHeight=UITableViewAutomaticDimension;
self.table.estimatedRowHeight=56;
[self.table registerClass:[K2Cell class] forCellReuseIdentifier:@"c"];
self.table.dataSource=self; self.table.delegate=self;
[self.view addSubview:self.table];
// v1.3.0: settings search (own UI only, always available). Filters rows by
// title across all sections; empty query shows everything.
UISearchBar *sb=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.view.bounds.size.width,52)];
sb.placeholder=@"設定を検索";
sb.delegate=self; sb.autocapitalizationType=UITextAutocapitalizationTypeNone; sb.autocorrectionType=UITextAutocorrectionTypeNo;
sb.searchBarStyle=UISearchBarStyleMinimal;
self.table.tableHeaderView=sb;
UILabel *foot=[[UILabel alloc] initWithFrame:CGRectMake(16,8,UIScreen.mainScreen.bounds.size.width-32,190)];
foot.numberOfLines=0; foot.font=[UIFont systemFontOfSize:12]; foot.textColor=[UIColor secondaryLabelColor];
foot.text=[NSString stringWithFormat:@"K2ge3Air 再現版 v%@ / 無料・ライセンス不要\n%@LYP: クライアント側の会員判定を解放します。ダウンロード/バックアップ/アップロード等はサーバー側で検証される場合があり、その場合は動作しません (実機未確認)。\nフック ヒット数: %@\nログ: ファイル App → LINE → LINEMod/k2ge3air.log\n一部設定はアプリ再起動後に反映されます。", K2_VERSION, K2SafeMode?@"【セーフモード中: 全フックOFFで起動しています】\n":@"", K2HitSummary()];
UIView *fv=[[UIView alloc] initWithFrame:CGRectMake(0,0,UIScreen.mainScreen.bounds.size.width,210)];
[fv addSubview:foot]; self.table.tableFooterView=fv;
}
- (void)k2_close{ [self dismissViewControllerAnimated:YES completion:nil];}
- (NSArray<NSArray<NSDictionary*>*>*)k2VisibleSections{
NSString *q=[self.k2Query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
if(q.length==0) return self.sections;
NSMutableArray *out=[NSMutableArray array];
for(NSArray<NSDictionary*> *sec in self.sections){
NSMutableArray *rows=[NSMutableArray array];
for(NSDictionary *r in sec){ if([r[@"t"] localizedCaseInsensitiveContainsString:q]) [rows addObject:r]; }
if(rows.count) [out addObject:rows];
}
return out;
}
- (NSArray<NSString*>*)k2VisibleTitles{
NSString *q=[self.k2Query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
if(q.length==0) return self.titles;
NSMutableArray *out=[NSMutableArray array];
for(NSUInteger i=0;i<self.sections.count;i++){
BOOL any=NO;
for(NSDictionary *r in self.sections[i]){ if([r[@"t"] localizedCaseInsensitiveContainsString:q]){ any=YES; break; } }
if(any) [out addObject:self.titles[i]];
}
return out;
}
- (void)searchBar:(UISearchBar*)sb textDidChange:(NSString*)text{
self.k2Query=text;
[self.table reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar*)sb{ [sb resignFirstResponder]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView*)tv{ return (NSInteger)[self k2VisibleSections].count;}
- (NSString*)tableView:(UITableView*)tv titleForHeaderInSection:(NSInteger)s{ return [self k2VisibleTitles][(NSUInteger)s];}
- (NSInteger)tableView:(UITableView*)tv numberOfRowsInSection:(NSInteger)s{ return (NSInteger)[self k2VisibleSections][(NSUInteger)s].count;}
- (UITableViewCell*)tableView:(UITableView*)tv cellForRowAtIndexPath:(NSIndexPath*)ip{
K2Cell *c=[tv dequeueReusableCellWithIdentifier:@"c" forIndexPath:ip];
NSDictionary *r=[self k2VisibleSections][(NSUInteger)ip.section][(NSUInteger)ip.row];
// Full configuration in every branch (prepareForReuse already cleared all
// of these; nothing is left at whatever a previous row set).
c.textLabel.text=r[@"t"]; c.textLabel.numberOfLines=0;
c.detailTextLabel.text=nil;
c.accessoryView=nil; c.accessoryType=UITableViewCellAccessoryNone;
if(r[@"k"]){
c.selectionStyle=UITableViewCellSelectionStyleNone;
UISwitch *sw=[UISwitch new]; sw.on=K2B(r[@"k"],[r[@"d"] boolValue]);
// Row identity travels with the switch (search filtering reorders rows, so
// a section/row tag would point at the wrong setting).
objc_setAssociatedObject(sw,@"k2key",r[@"k"],OBJC_ASSOCIATION_COPY_NONATOMIC);
[sw addTarget:self action:@selector(k2_toggle:) forControlEvents:UIControlEventValueChanged];
c.accessoryView=sw;
} else if(r[@"intk"]){
c.selectionStyle=UITableViewCellSelectionStyleDefault;
c.detailTextLabel.text=[NSString stringWithFormat:@"現在: %ld人", (long)K2I(r[@"intk"],0)];
c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
} else {
c.selectionStyle=UITableViewCellSelectionStyleDefault;
c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
}
return c;
}
- (void)k2_toggle:(UISwitch*)sw{
NSString *key=objc_getAssociatedObject(sw,@"k2key");
if(![key isKindOfClass:[NSString class]] || key.length==0) return;
K2S(key, sw.on); [[NSUserDefaults standardUserDefaults] synchronize];
if([key isEqualToString:@"lypMaster"]){
    K2RefreshLYPCache();
    if(sw.on){ // manual re-ON clears any crash auto-disable for LYP steps
        NSMutableDictionary *st=K2State();
        NSMutableArray *dis=[st[@"disabledSteps"] mutableCopy] ?: [NSMutableArray array];
        [dis removeObject:@"premium getters"]; [dis removeObject:@"lyp flag defaults"]; [dis removeObject:@"stage1-boolForKey"];
        st[@"disabledSteps"]=dis; K2StateSave(st);
        K2Log(@"LYP master re-enabled by user; auto-disable cleared (applies after relaunch)");
    }
}
K2Log(@"setting %@ = %d (some features apply after relaunch)", key, sw.on);
}
- (void)tableView:(UITableView*)tv didSelectRowAtIndexPath:(NSIndexPath*)ip{
[tv deselectRowAtIndexPath:ip animated:YES];
NSDictionary *r=[self k2VisibleSections][(NSUInteger)ip.section][(NSUInteger)ip.row];
if(r[@"intk"]){
UIAlertController *ac=[UIAlertController alertControllerWithTitle:r[@"t"] message:@"グループの総人数 (自分を含む) がこの人数以上のときだけ送信確認を出します。0で全グループ対象。" preferredStyle:UIAlertControllerStyleAlert];
[ac addTextFieldWithConfigurationHandler:^(UITextField *tf){ tf.keyboardType=UIKeyboardTypeNumberPad; tf.text=[NSString stringWithFormat:@"%ld",(long)K2I(r[@"intk"],0)];}];
[ac addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:nil]];
[ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){
NSInteger v=[ac.textFields.firstObject.text integerValue]; if(v<0) v=0;
[[NSUserDefaults standardUserDefaults] setInteger:v forKey:[@"K2_" stringByAppendingString:r[@"intk"]]];
[[NSUserDefaults standardUserDefaults] synchronize];
K2Log(@"setting %@ = %ld", r[@"intk"], (long)v);
[self.table reloadData];
}]];
[self presentViewController:ac animated:YES completion:nil];
return;
}
NSString *act=r[@"act"]; if(!act) return;
if([act isEqualToString:@"readers"]) [self.navigationController pushViewController:[K2ReadersVC new] animated:YES];
else if([act isEqualToString:@"themes"]) [self.navigationController pushViewController:[K2ThemeVC new] animated:YES];
else if([act isEqualToString:@"mid"]) [self.navigationController pushViewController:[K2MidVC new] animated:YES];
else if([act isEqualToString:@"font"]) [self k2_pickFont];
}
- (void)k2_pickFont{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
UIDocumentPickerViewController *p=[[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.font",@"org.opentype.openfont",@"public.truetype-ttf-font",@"public.data"] inMode:UIDocumentPickerModeOpen];
#pragma clang diagnostic pop
p.delegate=self; p.allowsMultipleSelection=NO;
[self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController*)controller didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls{
NSURL *u=urls.firstObject; if(!u) return;
BOOL scoped=[u startAccessingSecurityScopedResource];
NSString *dir=[K2DataDir() stringByAppendingPathComponent:@"fonts"];
[[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
NSString *dest=[dir stringByAppendingPathComponent:u.lastPathComponent];
[[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
NSError *err=nil; [[NSFileManager defaultManager] copyItemAtPath:u.path toPath:dest error:&err];
if(scoped) [u stopAccessingSecurityScopedResource];
if(err){ K2Log(@"font copy failed %@", err); [[K2Helper shared] toast:@"フォントをコピーできませんでした"]; return;}
[[NSUserDefaults standardUserDefaults] setObject:dest forKey:@"K2_fontFile"];
[[NSUserDefaults standardUserDefaults] synchronize];
K2Log(@"font selected %@", dest);
[[K2Helper shared] toast:@"フォントを保存しました。再起動後に反映されます"];
}
@end

@implementation K2Helper
+ (instancetype)shared{ static K2Helper *h; static dispatch_once_t o; dispatch_once(&o,^{h=[K2Helper new];}); return h;}
- (UIWindow*)keyWindow{
for(UIScene *sc in [UIApplication sharedApplication].connectedScenes){
if([sc isKindOfClass:[UIWindowScene class]]){
for(UIWindow *win in ((UIWindowScene*)sc).windows){ if(win.isKeyWindow) return win;}
}
}
return [UIApplication sharedApplication].windows.firstObject;
}
- (UIViewController*)topVC{
UIViewController *top=[self keyWindow].rootViewController;
while(top.presentedViewController) top=top.presentedViewController;
return top;
}
- (void)openSettings{
dispatch_async(dispatch_get_main_queue(), ^{
UIViewController *top=[self topVC];
if(!top){ K2Log(@"no root VC"); return;}
// Never stack a second settings sheet on top of an existing one.
for(UIViewController *p=top; p; p=p.presentingViewController){
if([p isKindOfClass:[K2SettingsVC class]]) return;
if([p isKindOfClass:[UINavigationController class]] && [[(UINavigationController*)p viewControllers].firstObject isKindOfClass:[K2SettingsVC class]]) return;
}
UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:[K2SettingsVC new]];
nav.modalPresentationStyle=UIModalPresentationPageSheet;
[top presentViewController:nav animated:YES completion:nil];
});
}
- (void)toast:(NSString*)msg{
dispatch_async(dispatch_get_main_queue(), ^{
UIViewController *top=[self topVC]; if(!top) return;
UIAlertController *ac=[UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
[top presentViewController:ac animated:YES completion:nil];
dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.6*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ac dismissViewControllerAnimated:YES completion:nil];});
});
}
static BOOL K2SettingsEntryInstalled=NO;
- (void)installButton{
if(K2SettingsEntryInstalled) return; // entry in LINE settings replaces it
UIWindow *w=[self keyWindow];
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
- (void)hideFloatingButton{
    UIWindow *w=[self keyWindow];
    UIView *b=[w viewWithTag:987654];
    if(b){ b.hidden=YES; [b removeFromSuperview]; K2Log(@"floating button hidden (settings entry installed)"); }
}
// v1.4.0: pin a "LINE Mod" entry to the bottom of LINE's own settings
// screen (RUIN-style placement). Exploratory: only when the VC looks
// like LINE's settings (class name / title), logged either way. The
// floating button is hidden only after this succeeds.
- (void)tryInstallSettingsEntry:(UIViewController*)vc{
    if(K2SettingsEntryInstalled || K2SafeMode) return;
    NSString *cn=NSStringFromClass([vc class]);
    if([cn hasPrefix:@"K2"]) return;
    BOOL looksSettings=[cn containsString:@"Setting"] &&
        ([cn containsString:@"Line"] || [cn containsString:@"LINE"] ||
         [vc.title containsString:@"設定"] || [vc.navigationItem.title containsString:@"設定"]);
    if(!looksSettings){
        if([cn containsString:@"Setting"]){
            static NSMutableSet *seen=nil; static dispatch_once_t o;
            dispatch_once(&o,^{ seen=[[NSMutableSet alloc] init]; });
            if(![seen containsObject:cn]){ [seen addObject:cn]; K2Log(@"settings-entry candidate skipped: %@ title=%@", cn, vc.title ?: @"(nil)"); }
        }
        return;
    }
    UIView *view=vc.view;
    if(!view || [view viewWithTag:987660]){ if([view viewWithTag:987660]) K2SettingsEntryInstalled=YES; return; }
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.tag=987660;
    b.translatesAutoresizingMaskIntoConstraints=NO;
    b.backgroundColor=[UIColor secondarySystemGroupedBackgroundColor];
    b.layer.cornerRadius=10;
    [b setTitle:@"LINE Mod" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:16];
    b.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
    b.contentEdgeInsets=UIEdgeInsetsMake(0,16,0,16);
    [b addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:b];
    [NSLayoutConstraint activateConstraints:@[
        [b.leadingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [b.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [b.bottomAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.bottomAnchor constant:-12],
        [b.heightAnchor constraintEqualToConstant:50],
    ]];
    K2SettingsEntryInstalled=YES;
    K2Hit(@"settings.entry");
    K2Log(@"settings entry installed at bottom of %@ (title=%@)", cn, vc.title ?: @"(nil)");
    [self hideFloatingButton];
}
@end

// ================= LYP Premium central hook =================
// Evidence (LINE 26.19.0 binary strings): isPremium, isPremiumUser, isPremiumActive,
// isPremiumBackupEnabled, isPremiumAlbumFeatureEnabled, isPremiumMuteMessage(Enabled),
// isLYPPremiumSubscribed, isLYPMembershipActive, isLYPSubProfileEnabled,
// isPremiumFontEligible/Enabled, supportsPremiumUnsend, supportsMessageEdit,
// isMuteMessageAvailable, isSilentMessageAvailable/Enabled, IsPremium*EnabledKey /
// IsLYP*Key feature-flag keys (see docs/ANALYSIS.md).
// v1.4.0: LYP master state cached in a plain BOOL. The boolForKey:
// swizzle must never consult NSUserDefaults (that was the recursion).
static BOOL K2LYPCached=YES;
static BOOL K2LYPCacheValid=NO;
static void K2RefreshLYPCache(void){ K2LYPCached=K2B(@"lypMaster", YES); K2LYPCacheValid=YES; }
static BOOL K2LYPOn(void){ return K2LYPCacheValid? K2LYPCached : K2B(@"lypMaster", YES); }
static BOOL K2ReturnYES(id self, SEL _cmd){ (void)self;(void)_cmd; return YES;}
static BOOL K2ReturnNO(id self, SEL _cmd){ (void)self;(void)_cmd; return NO;}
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
// Exact known premium feature-flag keys (docs/ANALYSIS.md). v1.4.0: the
// boolForKey: hook answers YES only for these — no substring matching.
static NSArray<NSString*> *K2PremiumFlagKeys(void){
return @[@"IsPremiumUnsendEnabledKey",@"IsPremiumMuteMessageEnabledKey",@"IsPremiumMessageEditEnabledKey",
@"IsPremiumMessageEditMarkEntryEnabledKey",@"IsPremiumBackupEnabledKey",@"IsPremiumMessageSchedulingEnabledKey",
@"IsLYPPremiumAppIconEnabledKey",@"IsLYPAgreementEnabledKey",@"IsLYPLiteEnjoyEntryEnabledKey",
@"RawPremiumMuteMessageEnabledKey"];
}
static BOOL K2IsBoolGetter(Method m){
char *t=method_copyReturnType(m); BOOL ok=(t && t[0]=='B'); if(t) free(t);
return ok && method_getNumberOfArguments(m)==2;
}
static BOOL K2IsSystemClassName(NSString *cn){
static NSArray<NSString*> *prefixes=nil;
static dispatch_once_t o; dispatch_once(&o,^{ prefixes=@[@"NS",@"UI",@"CA",@"WK",@"_",@"K2",@"AV",@"MK",@"SK",@"PH",@"CL",@"CI",@"MTL",@"CF",@"OS_",@"SwiftUI",@"Combine",@"Foundation",@"UIKit"]; });
for(NSString *pfx in prefixes) if([cn hasPrefix:pfx]) return YES;
return NO;
}
static void K2HookPremiumGetters(void){
if(!K2LYPOn()){ K2Log(@"LYP master OFF, skip premium getter hooks"); return;}
NSSet *yesSet=[NSSet setWithArray:K2PremiumYesSelectors()];
NSSet *noSet=[NSSet setWithArray:K2PremiumNoSelectors()];
int n=objc_getClassList(NULL,0); if(n<=0) return;
Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
int hookedY=0, hookedN=0, skippedSystem=0;
for(int i=0;i<n;i++){
NSString *cn=NSStringFromClass(classes[i]);
if(K2IsSystemClassName(cn)){ skippedSystem++; continue; }
unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
for(unsigned int j=0;j<mc;j++){
NSString *sn=NSStringFromSelector(method_getName(methods[j]));
BOOL isY=[yesSet containsObject:sn], isN=[noSet containsObject:sn];
if(!isY &&!isN) continue;
if(!K2IsBoolGetter(methods[j])) continue;
method_setImplementation(methods[j], (IMP)(isY?K2ReturnYES:K2ReturnNO));
if(isY) hookedY++; else hookedN++;
K2Log(@"LYP hook %@.%@ -> %@", cn, sn, isY?@"YES":@"NO");
}
if(methods) free(methods);
}
free(classes);
K2Log(@"LYP premium getter hooks: YES=%d NO=%d (system classes skipped=%d)", hookedY, hookedN, skippedSystem);
}
// Separate checkpointed step (v1.4.0): flag-default writes, so a crash
// here is distinguishable from the getter replacement above.
static void K2ApplyPremiumFlagDefaults(void){
if(!K2LYPOn()){ K2Log(@"LYP master OFF, skip premium flag defaults"); return;}
NSArray *flagKeys=K2PremiumFlagKeys();
for(NSString *k in flagKeys){ [[NSUserDefaults standardUserDefaults] setBool:YES forKey:k];}
// RUIN: silent message goes through the Labs flag + chat.silentmessage setting.
if(K2B(@"silentMessage", YES)) [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"LabsSilentMessageEnabledKey"];
[[NSUserDefaults standardUserDefaults] synchronize];
K2Log(@"LYP feature-flag defaults set: %lu (+silent labs=%d)", (unsigned long)flagKeys.count, K2B(@"silentMessage", YES));
}

// NSUserDefaults hook (v1.4.0, crash-loop fix): exact allowlist only,
// our own K2_ keys excluded, key type-checked, master state from the
// cached BOOL (never re-read through defaults), re-entrancy guarded.
@interface NSUserDefaults (K2)
- (BOOL)k2_boolForKey:(NSString*)k;
@end
@implementation NSUserDefaults (K2)
- (BOOL)k2_boolForKey:(NSString*)k{
static _Thread_local BOOL inHook=NO;
if(!inHook && !K2SafeMode && K2LYPCacheValid && K2LYPCached
   && [k isKindOfClass:[NSString class]] && ![k hasPrefix:@"K2_"]
   && [K2PremiumFlagKeys() containsObject:k]){
    inHook=YES; K2Hit(@"lyp.boolForKey"); inHook=NO;
    return YES;
}
return [self k2_boolForKey:k];
}
@end

// ================= Read gate (RUIN core selector) =================
// RUIN gates read receipts at -readUpToMessage:inRoom:completion:
// (evidenced in both RUIN and the LINE 26.19.0 binary).
// v1.3.0: explicit "read up to here" taps set this so the gate below lets
// exactly that one call through to the original implementation.
static BOOL K2ManualReadPass=NO;
static NSMutableDictionary<NSString*,NSValue*> *K2OrigIMPs(void); // defined below
static void K2ReadUpToBlocked(id self, SEL _cmd, id msg, id room, id completion){
    if(K2ManualReadPass){
        NSString *key=[NSString stringWithFormat:@"%@|readUpToMessage:inRoom:completion:", NSStringFromClass([self class])];
        NSValue *v=K2OrigIMPs()[key]; IMP orig=v? (IMP)[v pointerValue] : NULL;
        K2Hit(@"read.manual.pass");
        K2Log(@"read gate: manual read-up-to passed through on %@", NSStringFromClass([self class]));
        if(orig) ((void(*)(id,SEL,id,id,id))orig)(self,_cmd,msg,room,completion);
        return;
    }
    K2Hit(@"read.block");
    if([K2Hits()[@"read.block"] integerValue]<=20) K2Log(@"read blocked %@.readUpToMessage (hit %@)", NSStringFromClass([self class]), K2Hits()[@"read.block"]);
}
static void K2HookReadUpTo(void){
    if(!K2B(@"hideReadReceipt", YES)){ K2Log(@"hideRead OFF, skip readUpTo hook"); return; }
    SEL sel=NSSelectorFromString(@"readUpToMessage:inRoom:completion:");
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        Method m=class_getInstanceMethod(classes[i], sel);
        if(!m) continue;
        char *rt=method_copyReturnType(m); BOOL voidRet=(rt&&rt[0]=='v'); if(rt) free(rt);
        if(!voidRet || method_getNumberOfArguments(m)!=5) { K2Log(@"readUpTo found on %@ but signature mismatch (skip)", NSStringFromClass(classes[i])); continue; }
        NSString *key=[NSString stringWithFormat:@"%@|readUpToMessage:inRoom:completion:", NSStringFromClass(classes[i])];
        if(!K2OrigIMPs()[key]) K2OrigIMPs()[key]=[NSValue valueWithPointer:(void*)method_getImplementation(m)];
        method_setImplementation(m,(IMP)K2ReadUpToBlocked); hooked++;
        K2Log(@"readUpTo hook installed on %@", NSStringFromClass(classes[i]));
    }
    free(classes); K2Log(@"readUpTo hooks: %d", hooked);
}

// ================= Operation observer (RUIN方式) =================
// RUIN observes operations at FetchOperationService: type 55 = read-up-to
// (param1=table, param2=reader MID, param3=messageID), type 64/65 = destroy
// (param1=chat, param2=messageID). We wrap void 1-object-arg methods on
// *FetchOperation* classes, probe the argument via KVC defensively, record
// readers, and skip the original call for destroy ops when blockUnsend is ON.
static NSMutableDictionary<NSString*,NSValue*> *K2OrigIMPs(void){
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o,^{ d=[[NSMutableDictionary alloc] init]; });
    return d;
}
static id K2Probe(id obj, NSArray<NSString*> *keys){
    for(NSString *k in keys){ @try{ id v=[obj valueForKey:k]; if(v) return v; }@catch(__unused id e){} }
    return nil;
}
static NSString *K2ProbeString(id obj, NSArray<NSString*> *keys){
    id v=K2Probe(obj,keys);
    if([v isKindOfClass:[NSString class]]) return v;
    if([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return nil;
}
// v1.3.0 local notification (exploratory, default OFF): only for observed
// operations that carry a non-empty text body, a valid sender MID and a
// message id, are not read/destroy ops, and are not marked as own. The
// notification body is generic (no message content is copied into it).
// Deduped by message id and rate-limited, so history sync cannot spam.
static NSMutableSet<NSString*> *K2NotifiedIDs(void){
    static NSMutableSet *s; static dispatch_once_t o;
    dispatch_once(&o,^{ s=[[NSMutableSet alloc] init]; });
    return s;
}
static void K2MaybeLocalNotify(id arg, NSInteger type){
    if(K2SafeMode || !K2B(@"localNotify", NO)) return;
    if(type==55 || type==64 || type==65) return;
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive) return;
    @try{
        for(NSString *k in @[@"isMine",@"isOwn",@"fromMe",@"isSelf"]){
            @try{ id v=[arg valueForKey:k]; if([v respondsToSelector:@selector(boolValue)] && [v boolValue]) return; }@catch(__unused id e){}
        }
        NSString *text=K2ProbeString(arg,@[@"text",@"body",@"messageText",@"content"]);
        NSString *sender=K2ProbeString(arg,@[@"senderMID",@"fromMID",@"sender",@"from"]);
        NSString *msgID=K2ProbeString(arg,@[@"messageID",@"messageId",@"id"]);
        if(text.length==0 || !K2IsMID(sender) || msgID.length==0) return;
        static NSTimeInterval last=0;
        NSTimeInterval now=[[NSDate date] timeIntervalSince1970];
        @synchronized(K2NotifiedIDs()){
            if([K2NotifiedIDs() containsObject:msgID]) return;
            if(now-last<5) return;
            last=now;
            if(K2NotifiedIDs().count>500) [K2NotifiedIDs() removeAllObjects];
            [K2NotifiedIDs() addObject:[msgID copy]];
        }
        K2Hit(@"notify.local");
        K2Log(@"local notify: op type=%ld sender=%@ msg=%@ (body not logged)", (long)type, sender, msgID);
        UNMutableNotificationContent *content=[[UNMutableNotificationContent alloc] init];
        content.title=@"LINE";
        content.body=@"新しいメッセージがあります";
        content.sound=[UNNotificationSound defaultSound];
        UNNotificationRequest *req=[UNNotificationRequest requestWithIdentifier:[@"k2-" stringByAppendingString:msgID] content:content trigger:nil];
        [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:req withCompletionHandler:^(NSError *err){
            if(err) K2Log(@"local notify failed: %@", err);
        }];
    }@catch(__unused id e){}
}
static void K2AnalyzeOperation(id arg, BOOL *isDestroy){
    *isDestroy=NO;
    if(!arg) return;
    if([arg isKindOfClass:[NSArray class]]){
        for(id el in (NSArray*)arg){ BOOL d=NO; K2AnalyzeOperation(el,&d); if(d) *isDestroy=YES; }
        return;
    }
    static NSInteger dumps=0;
    id typeV=K2Probe(arg, @[@"type",@"operationType",@"opType"]);
    NSInteger type=[typeV respondsToSelector:@selector(integerValue)]? [typeV integerValue] : -1;
    if(dumps<10){
        dumps++;
        K2Log(@"op observe: class=%@ type=%@ param1=%@ param2=%@ param3=%@",
            NSStringFromClass([arg class]), typeV,
            K2ProbeString(arg,@[@"param1",@"chatMID",@"chatId",@"chat"]),
            K2ProbeString(arg,@[@"param2",@"mid",@"messageID",@"messageId"]),
            K2ProbeString(arg,@[@"param3",@"messageID",@"messageId"]));
    }
    K2MaybeLocalNotify(arg, type);
    if(type==55 && K2B(@"recordReadUsers", YES)){
        NSString *chat=K2ProbeString(arg,@[@"param1",@"chatMID",@"chatId"]);
        NSString *reader=K2ProbeString(arg,@[@"param2",@"mid",@"readerMID"]);
        NSString *msg=K2ProbeString(arg,@[@"param3",@"messageID",@"messageId"]);
        if(chat && reader && msg) [K2Readers recordChat:chat message:msg mid:reader];
    }
    if(type==64 || type==65){
        *isDestroy=YES;
        K2Log(@"op destroy detected type=%ld chat=%@ msg=%@", (long)type,
            K2ProbeString(arg,@[@"param1",@"chatMID",@"chatId"]),
            K2ProbeString(arg,@[@"param2",@"messageID",@"messageId"]));
    }
}
static void K2OpWrap(id self, SEL _cmd, id arg){
    NSString *key=[NSString stringWithFormat:@"%@|%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    NSValue *v=K2OrigIMPs()[key];
    IMP orig=v? (IMP)[v pointerValue] : NULL;
    BOOL isDestroy=NO;
    @try{ K2AnalyzeOperation(arg,&isDestroy); }@catch(__unused id e){}
    if(isDestroy && K2B(@"blockUnsend", YES)){
        K2Hit(@"unsend.opblock");
        K2Log(@"unsend blocked at %@ (destroy op skipped)", key);
        return;
    }
    K2Hit(@"op.pass");
    if(orig) ((void(*)(id,SEL,id))orig)(self,_cmd,arg);
}
static void K2HookOperationObserver(void){
    if(!K2B(@"blockUnsend", YES) && !K2B(@"recordReadUsers", YES) && !K2B(@"localNotify", NO)){ K2Log(@"op observer OFF, skip"); return; }
    if(K2B(@"localNotify", NO)){
        // Authorization is requested here (stage 2, feature ON), never at launch.
        [[UNUserNotificationCenter currentNotificationCenter] requestAuthorizationWithOptions:(UNAuthorizationOptionAlert|UNAuthorizationOptionSound) completionHandler:^(BOOL granted, NSError *err){
            K2Log(@"local notify authorization granted=%d err=%@", granted, err);
        }];
    }
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int wrapped=0;
    for(int i=0;i<n && wrapped<12;i++){
        NSString *cn=NSStringFromClass(classes[i]);
        if(![cn containsString:@"FetchOperation"] && ![cn containsString:@"SyncOperation"]) continue;
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc && wrapped<12;j++){
            Method m=methods[j];
            NSString *sn=NSStringFromSelector(method_getName(m));
            NSString *low=[sn lowercaseString];
            if(![low containsString:@"operation"] && ![low containsString:@"sync"] && ![low containsString:@"handle"]) continue;
            char *rt=method_copyReturnType(m); BOOL voidRet=(rt&&rt[0]=='v'); if(rt) free(rt);
            if(!voidRet || method_getNumberOfArguments(m)!=3) continue;
            char *at=method_copyArgumentType(m,2); BOOL objArg=(at&&(at[0]=='@'||at[0]=='#')); if(at) free(at);
            if(!objArg) continue;
            NSString *key=[NSString stringWithFormat:@"%@|%@", cn, sn];
            if(K2OrigIMPs()[key]) continue;
            K2OrigIMPs()[key]=[NSValue valueWithPointer:(void*)method_getImplementation(m)];
            method_setImplementation(m,(IMP)K2OpWrap);
            wrapped++; K2Log(@"op observer wrap %@.%@", cn, sn);
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"op observer wraps: %d", wrapped);
}

// ================= Pattern hooks (v1.0 fallback paths) =================
static void K2Noop0(id self, SEL _cmd){ K2Hit(@"pattern.block"); K2Log(@"blocked %@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)); }
static void K2Noop1(id self, SEL _cmd, id a){ (void)a; K2Noop0(self,_cmd); }
static void K2HookByPattern(NSArray<NSString*> *selSubs, NSArray<NSString*> *clsSubs, NSString *label, NSString *gateKey){
    if(!K2B(gateKey, YES)) return;
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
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
            if(method_getNumberOfArguments(methods[j])==2){ method_setImplementation(methods[j],(IMP)K2Noop0); hooked++; K2Log(@"%@ hook %@.%@",label,cn,sn); }
            else if(method_getNumberOfArguments(methods[j])==3){
                char *at=method_copyArgumentType(methods[j],2); BOOL objArg=(at&&(at[0]=='@'||at[0]=='#')); if(at) free(at);
                if(objArg){ method_setImplementation(methods[j],(IMP)K2Noop1); hooked++; K2Log(@"%@ hook %@.%@",label,cn,sn); }
            }
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"%@ hooks: %d", label, hooked);
}

// ================= View-level features =================
static NSHashTable *K2SendButtons(void){
    static NSHashTable *t; static dispatch_once_t o;
    dispatch_once(&o,^{ t=[NSHashTable weakObjectsHashTable]; });
    return t;
}
static BOOL K2ConfirmPass=NO;
static void K2RegisterSendButton(UIView *chatInputBar){
    @try{
        id btn=[chatInputBar valueForKey:@"sendButton"];
        if([btn isKindOfClass:[UIControl class]] && ![K2SendButtons() containsObject:btn]){
            [K2SendButtons() addObject:btn];
            K2Log(@"send button registered: %@", NSStringFromClass([btn class]));
        }
    }@catch(__unused id e){}
}
static void K2AttachGIFButton(UIView *menu){
    if([menu viewWithTag:987655]) return;
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.tag=987655; b.frame=CGRectMake(MAX(0,menu.bounds.size.width-56),4,52,30);
    b.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;
    b.backgroundColor=[UIColor colorWithRed:0.02 green:0.72 blue:0.32 alpha:0.92];
    b.layer.cornerRadius=8; [b setTitle:@"GIF" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont boldSystemFontOfSize:13];
    [b addTarget:[K2Helper shared] action:@selector(k2_gifCopyTap) forControlEvents:UIControlEventTouchUpInside];
    [menu addSubview:b];
    K2Log(@"GIF button attached to %@", NSStringFromClass([menu class]));
}
// v1.3.0 menu buttons (each only when its default-OFF toggle is ON).
static void K2AttachMenuButton(UIView *menu, NSInteger tag, NSString *title, SEL action, CGFloat x, CGFloat w){
    if([menu viewWithTag:tag]) return;
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.tag=tag; b.frame=CGRectMake(x,4,w,30);
    b.backgroundColor=[UIColor colorWithRed:0.02 green:0.72 blue:0.32 alpha:0.92];
    b.layer.cornerRadius=8; [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont boldSystemFontOfSize:12];
    [b addTarget:[K2Helper shared] action:action forControlEvents:UIControlEventTouchUpInside];
    [menu addSubview:b];
    K2Log(@"menu button '%@' attached to %@", title, NSStringFromClass([menu class]));
}
static void K2AttachV130MenuButtons(UIView *menu){
    CGFloat x=4;
    if(K2B(@"readUpToHere", NO)){ K2AttachMenuButton(menu,987660,@"ここまで既読",@selector(k2_readUpToHereTap),x,96); x+=100; }
    if(K2B(@"flexJSONCopy", NO)){ K2AttachMenuButton(menu,987661,@"Flex JSON",@selector(k2_flexCopyTap),x,84); x+=88; }
    (void)x;
}
// v1.3.0 input cap: constrain UITextViews inside ChatInputBar to 3 lines.
static void K2CapInputBar(UIView *bar){
    if(!K2B(@"inputMax3Lines", NO)) return;
    NSMutableArray *stack=[NSMutableArray arrayWithObject:bar];
    while(stack.count){
        UIView *v=stack.lastObject; [stack removeLastObject];
        if([v isKindOfClass:[UITextView class]] && !objc_getAssociatedObject(v,@"k2cap3")){
            UITextView *tv=(UITextView*)v;
            CGFloat line=tv.font? tv.font.lineHeight : 20;
            CGFloat cap=line*3 + tv.textContainerInset.top + tv.textContainerInset.bottom;
            NSLayoutConstraint *c=[tv.heightAnchor constraintLessThanOrEqualToConstant:cap];
            c.priority=999; // below required: never fight LINE's own layout to a crash
            c.active=YES;
            objc_setAssociatedObject(v,@"k2cap3",@YES,OBJC_ASSOCIATION_RETAIN);
            K2Hit(@"input.cap3");
            K2Log(@"input cap: %@ height <= %.1f (3 lines)", NSStringFromClass([v class]), cap);
        }
        for(UIView *s in v.subviews) [stack addObject:s];
    }
}
@interface UIView (K2)
- (void)k2_didMoveToWindow;
@end
@implementation UIView (K2)
- (void)k2_didMoveToWindow{
    [self k2_didMoveToWindow];
    if(K2SafeMode) return;
    NSString *cn=NSStringFromClass([self class]);
    // ChatInputBar: register the native send button (RUIN: sendButton ivar)
    if([cn containsString:@"ChatInputBar"]){ K2RegisterSendButton(self); K2CapInputBar(self); }
    // Message context menu: attach GIF copy (RUIN: CalloutMenu integration)
    if([cn containsString:@"CalloutMenu"] || [cn containsString:@"MessageContextMenu"]){ K2AttachGIFButton(self); K2AttachV130MenuButtons(self); }
    // Ad / recommendation / voice-input hiding
    BOOL hide=NO; NSString *why=nil;
    if(K2B(@"removeAds", YES) && ([cn containsString:@"Advertise"]||[cn hasPrefix:@"LAD"]||[cn containsString:@"AdView"]||[cn containsString:@"AdsView"]||[cn containsString:@"AdBanner"]||[cn containsString:@"BannerAd"]||[cn containsString:@"HomeBannerContainer"])){
        hide=YES; why=@"ad";
    }
    if(K2B(@"hideRecommendations", YES) && ([cn containsString:@"ContentRecommendation"]||[cn containsString:@"RecommendAddFriend"]||[cn containsString:@"FriendRecommendation"]||[cn containsString:@"RecommendedFriend"])){
        hide=YES; why=@"recommend";
    }
    if(!hide && K2B(@"hideVoiceInput", NO) && [self isKindOfClass:[UIControl class]]){
        BOOL inBar=NO; UIView *p=self.superview;
        for(int i=0;i<6 && p;i++){ if([NSStringFromClass([p class]) containsString:@"ChatInputBar"]){ inBar=YES; break; } p=p.superview; }
        if(inBar && ([cn containsString:@"Voice"] || [self.accessibilityIdentifier.lowercaseString containsString:@"voice"])){
            hide=YES; why=@"voice";
        }
    }
    if(hide && !self.hidden){
        self.hidden=YES; K2Hit([@"hide." stringByAppendingString:why]);
        if([K2Hits()[[@"hide." stringByAppendingString:why]] integerValue]<=20) K2Log(@"view hidden (%@): %@", why, cn);
    }
}
@end

// Send confirmation (RUIN: observe UIControl send action of the send button)
@interface UIControl (K2)
- (void)k2_sendAction:(SEL)a to:(id)t forEvent:(UIEvent*)e;
@end
@implementation UIControl (K2)
- (void)k2_sendAction:(SEL)a to:(id)t forEvent:(UIEvent*)e{
    if(K2SafeMode || K2ConfirmPass || !K2B(@"confirmSend", NO) || ![K2SendButtons() containsObject:self]){
        [self k2_sendAction:a to:t forEvent:e]; return;
    }
    // member-count threshold (RUIN: minimum group members incl. self; 0 = all)
    NSInteger min=K2I(@"confirmMinMembers",0);
    if(min>0){
        NSInteger cnt=0;
        @try{
            UIViewController *top=[[K2Helper shared] topVC];
            NSMutableArray *stack=[NSMutableArray array]; if(top) [stack addObject:top];
            while(stack.count && cnt==0){
                UIViewController *vc=stack.lastObject; [stack removeLastObject];
                if([NSStringFromClass([vc class]) containsString:@"ChatViewController"]){
                    id chat=[vc valueForKey:@"chat"];
                    for(NSString *k in @[@"memberCount",@"membersCount"]){ @try{ id v=[chat valueForKey:k]; if([v respondsToSelector:@selector(integerValue)]) cnt=[v integerValue]; }@catch(__unused id ex){} if(cnt) break; }
                    if(!cnt){ @try{ id ms=[chat valueForKey:@"members"]; if([ms respondsToSelector:@selector(count)]) cnt=(NSInteger)[ms count]; }@catch(__unused id ex){} }
                }
                for(UIViewController *ch in vc.childViewControllers) [stack addObject:ch];
            }
        }@catch(__unused id ex){}
        if(cnt>0 && cnt<min){ [self k2_sendAction:a to:t forEvent:e]; return; }
    }
    K2Hit(@"confirm.send.shown");
    UIControl *btn=self;
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"送信確認" message:@"このメッセージを送信しますか？" preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *x){ K2Hit(@"confirm.send.cancel"); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"送信する" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        K2ConfirmPass=YES; K2Hit(@"confirm.send.ok");
        [btn sendActionsForControlEvents:UIControlEventTouchUpInside];
        K2ConfirmPass=NO;
    }]];
    [[[K2Helper shared] topVC] presentViewController:ac animated:YES completion:nil];
}
@end

// ================= GIF copy (RUIN方式) =================
static NSURL *K2ResolveFileURL(id v){
    if(!v) return nil;
    if([v isKindOfClass:[NSURL class]]) return v;
    if([v isKindOfClass:[NSString class]]) return [NSURL fileURLWithPath:v];
    if([v isKindOfClass:[NSDictionary class]]){
        for(NSString *k in @[@"animation",@"animated",@"gif",@"main"]){ NSURL *u=K2ResolveFileURL(((NSDictionary*)v)[k]); if(u) return u; }
        for(id x in [(NSDictionary*)v allValues]){ NSURL *u=K2ResolveFileURL(x); if(u) return u; }
    }
    if([v isKindOfClass:[NSArray class]]){ for(id x in (NSArray*)v){ NSURL *u=K2ResolveFileURL(x); if(u) return u; } }
    return nil;
}
static NSData *K2EncodeGIF(NSURL *src){
    CGImageSourceRef source=CGImageSourceCreateWithURL((CFURLRef)src, NULL);
    if(!source) return nil;
    size_t count=CGImageSourceGetCount(source);
    if(count==0){ CFRelease(source); return nil; }
    NSMutableData *data=[NSMutableData data];
    CGImageDestinationRef dest=CGImageDestinationCreateWithData((CFMutableDataRef)data, CFSTR("com.compuserve.gif"), count, NULL);
    if(!dest){ CFRelease(source); return nil; }
    NSDictionary *gifProps=@{(NSString*)kCGImagePropertyGIFDictionary:@{(NSString*)kCGImagePropertyGIFLoopCount:@0}};
    CGImageDestinationSetProperties(dest,(CFDictionaryRef)gifProps);
    for(size_t i=0;i<count;i++){
        CGImageRef img=CGImageSourceCreateImageAtIndex(source,i,NULL);
        if(!img) continue;
        CFDictionaryRef props=CGImageSourceCopyPropertiesAtIndex(source,i,NULL);
        double delay=0.1;
        if(props){
            NSDictionary *gif=(NSDictionary*)CFDictionaryGetValue(props,kCGImagePropertyGIFDictionary);
            NSNumber *d=gif[(NSString*)kCGImagePropertyGIFUnclampedDelayTime] ?: gif[(NSString*)kCGImagePropertyGIFDelayTime];
            if(d && [d doubleValue]>0.02) delay=[d doubleValue];
            CFRelease(props);
        }
        NSDictionary *frameProps=@{(NSString*)kCGImagePropertyGIFDictionary:@{(NSString*)kCGImagePropertyGIFDelayTime:@(delay)}};
        CGImageDestinationAddImage(dest,img,(CFDictionaryRef)frameProps);
        CGImageRelease(img);
    }
    BOOL ok=CGImageDestinationFinalize(dest);
    CFRelease(dest); CFRelease(source);
    K2Log(@"GIF encode frames=%zu ok=%d bytes=%lu", count, ok, (unsigned long)data.length);
    return ok? data : nil;
}
static void K2SearchSticker(UIView *v, NSMutableArray<NSURL*> *out){
    if(out.count>0) return;
    NSString *cn=NSStringFromClass([v class]);
    if([cn containsString:@"ChatAnimationSticker"]){
        NSMutableArray *targets=[NSMutableArray arrayWithObject:v];
        @try{ id vm=[v valueForKey:@"viewModel"]; if(vm) [targets addObject:vm]; }@catch(__unused id e){}
        for(id target in targets){
            @try{
                id urls=[target valueForKey:@"sourceFileURLs"];
                NSURL *u=K2ResolveFileURL(urls);
                if(u){ [out addObject:u]; return; }
            }@catch(__unused id e){}
        }
    }
    for(UIView *sub in v.subviews){ K2SearchSticker(sub,out); if(out.count>0) return; }
}
@implementation K2Helper (K2GIF)
- (void)k2_gifCopyTap{
    K2Hit(@"gif.tap");
    UIWindow *w=[self keyWindow];
    NSMutableArray<NSURL*> *found=[NSMutableArray array];
    if(w) K2SearchSticker(w, found);
    NSURL *src=found.firstObject;
    if(!src){ K2Log(@"gif copy: animated sticker source not found in hierarchy"); [self toast:@"アニメーションスタンプの元ファイルが見つかりませんでした"]; return; }
    K2Log(@"gif copy source: %@", src);
    NSData *gif=K2EncodeGIF(src);
    if(!gif){ [self toast:@"GIF変換に失敗しました"]; return; }
    [[UIPasteboard generalPasteboard] setData:gif forPasteboardType:@"com.compuserve.gif"];
    K2Hit(@"gif.copy"); [self toast:@"GIFをコピーしました"];
}
@end

// ================= v1.3.0 menu actions (exploratory) =================
// Shared probing helpers. Everything is verified before use: if the
// message / room / receiver (or Flex payload) cannot be identified with
// confidence, we log what was found and call nothing.
static UIViewController *K2FindChatVC(void){
    UIViewController *top=[[K2Helper shared] topVC];
    NSMutableArray *stack=[NSMutableArray array]; if(top) [stack addObject:top];
    while(stack.count){
        UIViewController *vc=stack.lastObject; [stack removeLastObject];
        if([NSStringFromClass([vc class]) containsString:@"ChatViewController"]) return vc;
        for(UIViewController *ch in vc.childViewControllers) [stack addObject:ch];
        if(vc.presentedViewController) [stack addObject:vc.presentedViewController];
    }
    return nil;
}
static id K2ProbeChain(id obj, NSArray<NSString*> *keys, int depth){
    if(!obj || depth<0) return nil;
    for(NSString *k in keys){
        @try{ id v=[obj valueForKey:k]; if(v) return v; }@catch(__unused id e){}
    }
    if(depth==0) return nil;
    for(NSString *k in @[@"viewModel",@"model",@"message",@"messageModel",@"cellModel",@"item"]){
        @try{ id v=[obj valueForKey:k]; if(v && v!=obj){ id r=K2ProbeChain(v,keys,depth-1); if(r) return r; } }@catch(__unused id e){}
    }
    return nil;
}
static BOOL K2LooksLikeMessage(id obj){
    if(!obj || [obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]]) return NO;
    NSString *cn=NSStringFromClass([obj class]);
    if(![cn containsString:@"Message"] || [cn containsString:@"ViewModel"] || [cn containsString:@"Cell"] || [cn containsString:@"View"]) return NO;
    id mid=K2ProbeChain(obj,@[@"messageID",@"messageId",@"id"],1);
    return [mid isKindOfClass:[NSString class]] || [mid isKindOfClass:[NSNumber class]];
}
static id K2FindSelectedMessage(UIView *root, int depth){
    if(!root || depth>24) return nil;
    NSString *cn=NSStringFromClass([root class]);
    BOOL cellLike=[root isKindOfClass:[UITableViewCell class]] || [root isKindOfClass:[UICollectionViewCell class]] || [cn containsString:@"MessageCell"];
    if(cellLike){
        id msg=K2ProbeChain(root,@[@"message",@"messageModel",@"model"],2);
        if(K2LooksLikeMessage(msg)) return msg;
        id vm=K2ProbeChain(root,@[@"viewModel"],1);
        if(vm){ id m2=K2ProbeChain(vm,@[@"message",@"messageModel",@"model"],2); if(K2LooksLikeMessage(m2)) return m2; }
    }
    for(UIView *s in root.subviews){ id r=K2FindSelectedMessage(s,depth+1); if(r) return r; }
    return nil;
}
static id K2FindReadReceiver(id seed, int depth){
    if(!seed || depth<0) return nil;
    SEL sel=NSSelectorFromString(@"readUpToMessage:inRoom:completion:");
    @try{
        if([seed respondsToSelector:sel]){
            Method m=class_getInstanceMethod([seed class], sel);
            char *rt=m? method_copyReturnType(m) : NULL;
            BOOL ok=m && rt && rt[0]=='v' && method_getNumberOfArguments(m)==5;
            if(rt) free(rt);
            if(ok) return seed;
            K2Log(@"read-up-to: %@ responds but signature mismatch", NSStringFromClass([seed class]));
        }
    }@catch(__unused id e){}
    if(depth==0) return nil;
    for(NSString *k in @[@"chatMarkAsReadController",@"markAsReadController",@"readController",@"chatViewModel",@"viewModel",@"interactor",@"presenter",@"service",@"chatService"]){
        @try{ id v=[seed valueForKey:k]; if(v && v!=seed){ id r=K2FindReadReceiver(v,depth-1); if(r) return r; } }@catch(__unused id e){}
    }
    return nil;
}
static NSString *K2FlexJSONString(id v, int depth){
    if(!v || depth<0) return nil;
    if([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]){
        if(![NSJSONSerialization isValidJSONObject:v]) return nil;
        NSData *d=[NSJSONSerialization dataWithJSONObject:v options:NSJSONWritingPrettyPrinted error:nil];
        return d? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    }
    if([v isKindOfClass:[NSData class]]){
        id parsed=[NSJSONSerialization JSONObjectWithData:v options:0 error:nil];
        return parsed? K2FlexJSONString(parsed,depth-1) : nil;
    }
    if([v isKindOfClass:[NSString class]]){
        NSString *s=[(NSString*)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if([s hasPrefix:@"{"] || [s hasPrefix:@"["]){
            id parsed=[NSJSONSerialization JSONObjectWithData:[s dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if(parsed) return K2FlexJSONString(parsed,depth-1);
        }
        return nil;
    }
    if(depth==0) return nil;
    for(NSString *k in @[@"flexMessage",@"flex",@"content",@"contents",@"json",@"jsonString",@"data",@"altText",@"model",@"viewModel",@"message",@"messageModel"]){
        @try{ id x=[v valueForKey:k]; if(x && x!=v){ NSString *r=K2FlexJSONString(x,depth-1); if(r) return r; } }@catch(__unused id e){}
    }
    return nil;
}
static NSString *K2FindFlexJSON(UIView *root, int depth){
    if(!root || depth>24) return nil;
    NSString *cn=NSStringFromClass([root class]);
    if([cn containsString:@"FlexMessage"]){
        NSString *r=K2FlexJSONString(root,3);
        if(r) return r;
        K2Log(@"flex: %@ found but no JSON payload probed", cn);
    }
    for(UIView *s in root.subviews){ NSString *r=K2FindFlexJSON(s,depth+1); if(r) return r; }
    return nil;
}
@implementation K2Helper (K2V130)
- (void)k2_readUpToHereTap{
    K2Hit(@"read.manual.tap");
    @try{
        UIViewController *chatVC=K2FindChatVC();
        id chat=chatVC? K2Probe(chatVC,@[@"chat",@"room",@"chatRoom"]) : nil;
        UIWindow *w=[self keyWindow];
        id msg=w? K2FindSelectedMessage(w,0) : nil;
        id receiver=chatVC? K2FindReadReceiver(chatVC,2) : nil;
        K2Log(@"read-up-to probe: chatVC=%@ chat=%@ msg=%@ receiver=%@",
            chatVC? NSStringFromClass([chatVC class]) : @"nil",
            chat? NSStringFromClass([chat class]) : @"nil",
            msg? NSStringFromClass([msg class]) : @"nil",
            receiver? NSStringFromClass([receiver class]) : @"nil");
        BOOL chatOK=chat && ([NSStringFromClass([chat class]) containsString:@"Chat"] || [NSStringFromClass([chat class]) containsString:@"Room"]);
        if(!chatOK || !K2LooksLikeMessage(msg) || !receiver){
            K2Log(@"read-up-to: not verified — nothing called");
            [self toast:@"対象メッセージを特定できませんでした (ログ参照)"];
            return;
        }
        SEL sel=NSSelectorFromString(@"readUpToMessage:inRoom:completion:");
        K2ManualReadPass=YES;
        @try{
            ((void(*)(id,SEL,id,id,id))objc_msgSend)(receiver,sel,msg,chat,^{});
            K2Hit(@"read.manual.called");
            K2Log(@"read-up-to: called %@.readUpToMessage:inRoom:completion:", NSStringFromClass([receiver class]));
            [self toast:@"このメッセージまで既読を送信しました (探索型)"];
        }@catch(__unused id e){
            K2Log(@"read-up-to: call threw");
            [self toast:@"既読送信でエラーになりました (ログ参照)"];
        }
        K2ManualReadPass=NO;
    }@catch(__unused id e){ K2ManualReadPass=NO; K2Log(@"read-up-to: probe threw"); }
}
- (void)k2_flexCopyTap{
    K2Hit(@"flex.tap");
    @try{
        UIWindow *w=[self keyWindow];
        NSString *json=w? K2FindFlexJSON(w,0) : nil;
        if(!json){ K2Log(@"flex: JSON not found in hierarchy"); [self toast:@"Flex JSONが見つかりませんでした (ログ参照)"]; return; }
        [UIPasteboard generalPasteboard].string=json;
        K2Hit(@"flex.copy");
        K2Log(@"flex: copied JSON (%lu chars, content not logged)", (unsigned long)json.length);
        [self toast:@"Flex JSONをコピーしました"];
    }@catch(__unused id e){ K2Log(@"flex: probe threw"); }
}
- (void)k2_saveProfileImageTap:(UIButton*)sender{
    K2Hit(@"profile.save.tap");
    UIImage *img=objc_getAssociatedObject(sender,@"k2image");
    if(![img isKindOfClass:[UIImage class]]){ K2Log(@"profile save: no image attached"); [self toast:@"保存できる画像がありませんでした"]; return; }
    UIImageWriteToSavedPhotosAlbum(img, self, @selector(k2_image:didFinishSavingWithError:contextInfo:), NULL);
}
- (void)k2_image:(UIImage*)image didFinishSavingWithError:(NSError*)error contextInfo:(void*)ctx{
    (void)image; (void)ctx;
    if(error){ K2Log(@"profile save failed: %@", error); [self toast:@"写真への保存に失敗しました (権限を確認してください)"]; }
    else { K2Hit(@"profile.save.ok"); K2Log(@"profile save: saved to photo library"); [self toast:@"写真に保存しました"]; }
}
@end

// ================= Tab filtering (UIKit) =================
@interface UIViewController (K2)
- (void)k2_viewDidAppear:(BOOL)a;
@end
@implementation UIViewController (K2)
- (void)k2_viewDidAppear:(BOOL)a{
    [self k2_viewDidAppear:a];
    if(K2SafeMode) return;
    K2OnVCAppeared(self);
    if([self isKindOfClass:[UITabBarController class]]){
        UITabBarController *tbc=(UITabBarController*)self;
        if(tbc.viewControllers.count>=3 && ![objc_getAssociatedObject(self,@"k2tabdone") boolValue]){
            NSMutableArray *keep=[NSMutableArray array];
            for(UIViewController *vc in tbc.viewControllers){
                NSString *cn=NSStringFromClass([vc class]);
                NSString *title=vc.tabBarItem.title ?: @"";
                NSString *key=nil;
                if([cn containsString:@"Home"]||[title containsString:@"ホーム"]) key=@"tabHome";
                else if([cn containsString:@"Chat"]||[title containsString:@"トーク"]) key=@"tabChats";
                else if([cn containsString:@"Timeline"]||[cn containsString:@"Voom"]||[title containsString:@"タイムライン"]) key=@"tabTimeline";
                else if([cn containsString:@"News"]||[title containsString:@"ニュース"]) key=@"tabNews";
                else if([cn containsString:@"Wallet"]||[title containsString:@"ウォレット"]) key=@"tabWallet";
                if(!key || K2B(key,YES)) [keep addObject:vc];
            }
            if(keep.count>=2 && keep.count<tbc.viewControllers.count){
                @try{ tbc.viewControllers=keep; objc_setAssociatedObject(self,@"k2tabdone",@YES,OBJC_ASSOCIATION_RETAIN); K2Log(@"tabs filtered -> %lu",(unsigned long)keep.count); }@catch(__unused id e){}
            }
        }
    }
}
@end

// ================= Display name + Markdown (UILabel) =================
@interface UILabel (K2)
- (void)k2_setText:(NSString*)t;
@end
@implementation UILabel (K2)
- (void)k2_setText:(NSString*)t{
    NSString *use=t;
    NSDictionary *ov=[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"K2_nameOverrides"];
    if(t && ov[t]) use=ov[t];
    [self k2_setText:use];
    if(use && !K2SafeMode && K2B(@"enableMarkdown", NO) && [use containsString:@"**"]){
        @try{
            NSMutableString *built=[NSMutableString string];
            NSMutableAttributedString *as=nil;
            BOOL bold=NO; NSUInteger i=0;
            UIFont *bf=[UIFont boldSystemFontOfSize:self.font.pointSize>0?self.font.pointSize:17];
            while(i<use.length){
                if(i+1<use.length && [[use substringWithRange:NSMakeRange(i,2)] isEqualToString:@"**"]){ bold=!bold; i+=2; continue; }
                NSString *ch=[use substringWithRange:NSMakeRange(i,1)];
                if(!as) as=[[NSMutableAttributedString alloc] initWithString:@""];
                NSAttributedString *piece=[[NSAttributedString alloc] initWithString:ch attributes:bold? @{NSFontAttributeName:bf} : @{}];
                [as appendAttributedString:piece];
                [built appendString:ch];
                i++;
            }
            if(as) self.attributedText=as;
        }@catch(__unused id e){}
    }
}
@end

// ================= Age verification bypass =================
static void K2HookAge(void){
    if(!K2B(@"bypassAge", NO)){ K2Log(@"bypassAge OFF, skip"); return; }
    SEL sel=NSSelectorFromString(@"ageVerificationIsNecessary");
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        Method m=class_getInstanceMethod(classes[i], sel);
        if(m && K2IsBoolGetter(m)){ method_setImplementation(m,(IMP)K2ReturnNO); hooked++; K2Log(@"age hook %@.ageVerificationIsNecessary -> NO", NSStringFromClass(classes[i])); }
        Method cm=class_getClassMethod(classes[i], sel);
        if(cm && K2IsBoolGetter(cm)){ method_setImplementation(cm,(IMP)K2ReturnNO); hooked++; K2Log(@"age hook +%@.ageVerificationIsNecessary -> NO", NSStringFromClass(classes[i])); }
    }
    free(classes); K2Log(@"age hooks: %d", hooked);
}

// ================= Custom font (RUIN: CoreText register + factory swap) =================
static NSString *K2FontPSName=nil;
@interface UIFont (K2)
+ (UIFont*)k2_systemFontOfSize:(CGFloat)s;
+ (UIFont*)k2_boldSystemFontOfSize:(CGFloat)s;
+ (UIFont*)k2_italicSystemFontOfSize:(CGFloat)s;
@end
@implementation UIFont (K2)
+ (UIFont*)k2_pick:(CGFloat)s{
    if(K2FontPSName){ UIFont *f=[UIFont fontWithName:K2FontPSName size:s]; if(f) return f; }
    return nil;
}
+ (UIFont*)k2_systemFontOfSize:(CGFloat)s{ UIFont *f=[self k2_pick:s]; return f?: [self k2_systemFontOfSize:s]; }
+ (UIFont*)k2_boldSystemFontOfSize:(CGFloat)s{ UIFont *f=[self k2_pick:s]; return f?: [self k2_boldSystemFontOfSize:s]; }
+ (UIFont*)k2_italicSystemFontOfSize:(CGFloat)s{ UIFont *f=[self k2_pick:s]; return f?: [self k2_italicSystemFontOfSize:s]; }
@end
static void K2InstallFont(void){
    if(!K2B(@"customFont", NO)){ K2Log(@"customFont OFF, skip"); return; }
    NSString *path=[[NSUserDefaults standardUserDefaults] stringForKey:@"K2_fontFile"];
    if(!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]){ K2Log(@"customFont: no font file selected"); return; }
    NSURL *url=[NSURL fileURLWithPath:path];
    CFErrorRef err=NULL;
    BOOL ok=CTFontManagerRegisterFontsForURL((CFURLRef)url, kCTFontManagerScopeProcess, &err);
    if(!ok){ K2Log(@"font register failed: %@", err?(__bridge NSError*)err:nil); if(err) CFRelease(err); return; }
    CGDataProviderRef prov=CGDataProviderCreateWithFilename(path.fileSystemRepresentation);
    CGFontRef cg=prov? CGFontCreateWithDataProvider(prov) : NULL;
    if(cg){ CFStringRef ps=CGFontCopyPostScriptName(cg); if(ps){ K2FontPSName=[(__bridge NSString*)ps copy]; } if(cg) CGFontRelease(cg); }
    if(prov) CGDataProviderRelease(prov);
    if(!K2FontPSName){ K2Log(@"font: PostScript name not found"); return; }
    K2SwizzleClass([UIFont class], @selector(systemFontOfSize:), @selector(k2_systemFontOfSize:));
    K2SwizzleClass([UIFont class], @selector(boldSystemFontOfSize:), @selector(k2_boldSystemFontOfSize:));
    K2SwizzleClass([UIFont class], @selector(italicSystemFontOfSize:), @selector(k2_italicSystemFontOfSize:));
    K2Log(@"custom font installed: %@", K2FontPSName);
}

// ================= iPad-login (secondary device) =================
// v1.2.0: the answer is no longer a hard YES — it follows the secondaryMode
// preference, which the user can flip from Settings or from the toggle
// button injected into the login screen (RUIN 0.5.23 does the same split:
// mode choice UI on the login screen, applied from the next launch).
static BOOL K2IsSecondaryImpl(id self, SEL _cmd){
    (void)self; (void)_cmd;
    K2Hit(@"secondary.query");
    return K2B(@"secondaryMode", YES);
}
static void K2HookSecondary(void){
    if(!K2B(@"ipadLogin", NO)){ K2Log(@"ipadLogin OFF, skip secondary hook"); return; }
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc;j++){
            if([NSStringFromSelector(method_getName(methods[j])) isEqualToString:@"isSecondaryDevice"] && K2IsBoolGetter(methods[j])){
                method_setImplementation(methods[j],(IMP)K2IsSecondaryImpl); hooked++;
                K2Log(@"secondary hook %@.isSecondaryDevice -> secondaryMode pref", NSStringFromClass(classes[i]));
            }
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"secondary hooks: %d", hooked);
}

// ================= Discovery (evidence for next phase) =================
static void K2DumpClassMethods(NSString *name){
    Class c=NSClassFromString(name);
    if(!c){ K2Log(@"discovery: class %@ NOT FOUND", name); return; }
    unsigned int mc=0; Method *methods=class_copyMethodList(c,&mc);
    NSMutableArray *names=[NSMutableArray array];
    for(unsigned int j=0;j<mc && j<60;j++) [names addObject:NSStringFromSelector(method_getName(methods[j]))];
    if(methods) free(methods);
    K2Log(@"discovery %@ methods(%u): %@", name, mc, [names componentsJoinedByString:@", "]);
}
static void K2DiscoveryLog(void){
    K2DumpClassMethods(@"FetchOperationService");
    K2DumpClassMethods(@"ChatMarkAsReadController");
    NSArray *keys=@[@"theme",@"sticker",@"applyTheme",@"downloadTheme"];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int found=0;
    for(int i=0;i<n && found<40;i++){
        unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
        for(unsigned int j=0;j<mc && found<40;j++){
            NSString *sn=NSStringFromSelector(method_getName(methods[j]));
            for(NSString *k in keys){ if([sn localizedCaseInsensitiveContainsString:k]){ K2Log(@"discovery %@.%@", NSStringFromClass(classes[i]), sn); found++; break; } }
        }
        if(methods) free(methods);
    }
    free(classes); K2Log(@"discovery candidates logged: %d", found);
}

// ================= v1.2.0: RUIN 0.5.23/0.5.4-derived features =================
// All hook points below were cross-checked against the LINE 26.19.0 binary
// strings (selector/class names present) and are additionally verified at
// runtime (class-name filter + type-encoding check) before any IMP is
// replaced; every install and hit is logged. See docs/RUIN.md (0.5.x
// addendum) for the analysis these are based on.

// Replace a method on one specific class only: if the method is inherited,
// class_addMethod installs an override on this class so the superclass (and
// every other subclass) keeps the original implementation.
static IMP K2ReplaceMethod(Class cls, SEL sel, IMP newIMP){
    Method m=class_getInstanceMethod(cls, sel);
    if(!m) return NULL;
    IMP orig=method_getImplementation(m);
    if(class_addMethod(cls, sel, newIMP, method_getTypeEncoding(m))) return orig;
    method_setImplementation(m, newIMP);
    return orig;
}

// ---------- (1) Confirmation alerts: call start / camera on / call end ----------
// RUIN's design: the intercepted call is stored in a generic pending record
// (target / selector / arguments / original IMP); an alert is shown and, on
// approval, the original selector is re-dispatched with the saved arguments.
// NCXGroupCall close: is deliberately NOT hooked (RUIN leaves it alone too:
// its sender semantics are unverified).
static NSString *K2ConfirmCat(SEL sel){
    NSString *s=NSStringFromSelector(sel);
    if([s isEqualToString:@"turnOnCamera:"]) return @"camera";
    if([s isEqualToString:@"disconnect:"] || [s isEqualToString:@"disconnect:forEvent:"]) return @"end";
    return @"call";
}
static BOOL K2ConfirmCatEnabled(NSString *cat){
    if([cat isEqualToString:@"camera"]) return K2B(@"confirmCamera", NO);
    if([cat isEqualToString:@"end"]) return K2B(@"confirmEndCall", NO);
    return K2B(@"confirmCall", NO);
}
static id K2PendTarget=nil, K2PendA0=nil, K2PendA1=nil;
static SEL K2PendSel=NULL;
static IMP K2PendOrig=NULL;
static NSInteger K2PendArity=0;
static BOOL K2PendBoolArg=NO, K2PendBoolVal=NO, K2ConfirmBusy=NO;
static void K2ConfirmClear(void){
    // Pending refs live in strong statics (ARC); clearing drops them.
    K2PendTarget=nil; K2PendA0=nil; K2PendA1=nil; K2PendSel=NULL; K2PendOrig=NULL; K2ConfirmBusy=NO;
}
static void K2ConfirmDispatch(void){
    id t=K2PendTarget; SEL s=K2PendSel; IMP o=K2PendOrig;
    id a0=K2PendA0, a1=K2PendA1; NSInteger ar=K2PendArity; BOOL ba=K2PendBoolArg, bv=K2PendBoolVal;
    K2ConfirmClear();
    if(t && o){
        @try{
            if(ar==0) ((void(*)(id,SEL))o)(t,s);
            else if(ar==1){ if(ba) ((void(*)(id,SEL,BOOL))o)(t,s,bv); else ((void(*)(id,SEL,id))o)(t,s,a0); }
            else ((void(*)(id,SEL,id,id))o)(t,s,a0,a1);
        }@catch(__unused id e){ K2Log(@"confirm: re-dispatch threw"); }
    }
}
static void K2ConfirmCallOrig(IMP orig, id self, SEL _cmd, NSInteger arity, id a0, id a1, BOOL boolArg, BOOL boolVal){
    if(!orig) return;
    if(arity==0) ((void(*)(id,SEL))orig)(self,_cmd);
    else if(arity==1){ if(boolArg) ((void(*)(id,SEL,BOOL))orig)(self,_cmd,boolVal); else ((void(*)(id,SEL,id))orig)(self,_cmd,a0); }
    else ((void(*)(id,SEL,id,id))orig)(self,_cmd,a0,a1);
}
static void K2ConfirmHandle(id self, SEL _cmd, NSInteger arity, id a0, id a1, BOOL boolArg, BOOL boolVal){
    NSString *key=[NSString stringWithFormat:@"%@|%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    NSValue *v=K2OrigIMPs()[key];
    IMP orig=v? (IMP)[v pointerValue] : NULL;
    NSString *cat=K2ConfirmCat(_cmd);
    BOOL gate=!K2SafeMode && K2ConfirmCatEnabled(cat);
    if([cat isEqualToString:@"camera"] && boolArg && !boolVal) gate=NO; // turning OFF never asks
    if(!gate || !orig){ K2ConfirmCallOrig(orig, self, _cmd, arity, a0, a1, boolArg, boolVal); return; }
    @synchronized([K2Helper class]){
        if(K2ConfirmBusy){ K2Log(@"confirm %@: dropped (another confirmation pending) %@", cat, key); K2Hit(@"confirm.drop"); return; }
        K2ConfirmBusy=YES; K2PendTarget=self; K2PendSel=_cmd; K2PendA0=a0; K2PendA1=a1;
        K2PendOrig=orig; K2PendArity=arity; K2PendBoolArg=boolArg; K2PendBoolVal=boolVal;
    }
    K2Hit([NSString stringWithFormat:@"confirm.%@.shown", cat]);
    K2Log(@"confirm %@: holding %@ for approval", cat, key);
    NSString *title, *msg, *okTitle;
    if([cat isEqualToString:@"camera"]){ title=@"カメラ確認"; msg=@"カメラをオンにしますか？"; okTitle=@"オンにする"; }
    else if([cat isEqualToString:@"end"]){ title=@"通話終了の確認"; msg=@"通話を終了しますか？"; okTitle=@"終了する"; }
    else { title=@"通話確認"; msg=@"通話を開始しますか？"; okTitle=@"開始する"; }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top=[[K2Helper shared] topVC];
        if(!top){ K2Log(@"confirm: no presenter available; dispatching original"); K2ConfirmDispatch(); return; }
        UIAlertController *ac=[UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *x){
            K2Hit([NSString stringWithFormat:@"confirm.%@.cancel", cat]);
            @synchronized([K2Helper class]){ K2ConfirmClear(); }
            K2Log(@"confirm %@: cancelled by user", cat);
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:okTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
            K2Hit([NSString stringWithFormat:@"confirm.%@.ok", cat]);
            K2Log(@"confirm %@: approved; re-dispatching original", cat);
            K2ConfirmDispatch();
        }]];
        [top presentViewController:ac animated:YES completion:nil];
    });
}
static void K2ConfirmWrap0(id self, SEL _cmd){ K2ConfirmHandle(self,_cmd,0,nil,nil,NO,NO); }
static void K2ConfirmWrap1o(id self, SEL _cmd, id a){ K2ConfirmHandle(self,_cmd,1,a,nil,NO,NO); }
static void K2ConfirmWrap1b(id self, SEL _cmd, BOOL a){ K2ConfirmHandle(self,_cmd,1,nil,nil,YES,a); }
static void K2ConfirmWrap2oo(id self, SEL _cmd, id a, id b){ K2ConfirmHandle(self,_cmd,2,a,b,NO,NO); }
static void K2HookConfirmations(void){
    if(!K2B(@"confirmCall",NO) && !K2B(@"confirmCamera",NO) && !K2B(@"confirmEndCall",NO)){ K2Log(@"confirm call/camera/end: all OFF, skip"); return; }
    NSArray<NSString*> *cands=@[@"didTapStartFreeCall:",@"didTapStartVideoCall:",@"startAudioCall:",@"startVideoCall:",@"turnOnCamera:",@"disconnect:",@"disconnect:forEvent:"];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int installed=0;
    for(int i=0;i<n;i++){
        NSString *cn=NSStringFromClass(classes[i]); NSString *low=[cn lowercaseString];
        // Class-name filter keeps unrelated disconnect:/turnOnCamera: owners
        // (AVFoundation etc.) out; call features live in *Call* / NCX* classes.
        if(![low containsString:@"call"] && ![low containsString:@"voip"] && ![low containsString:@"ncx"]) continue;
        for(NSString *ss in cands){
            SEL sel=NSSelectorFromString(ss);
            Method m=class_getInstanceMethod(classes[i], sel);
            if(!m) continue;
            NSString *key=[NSString stringWithFormat:@"%@|%@", cn, ss];
            if(K2OrigIMPs()[key]) continue;
            char *rt=method_copyReturnType(m); BOOL voidRet=(rt&&rt[0]=='v'); if(rt) free(rt);
            if(!voidRet){ K2Log(@"confirm: %@.%@ non-void return (skip)", cn, ss); continue; }
            unsigned nargs=method_getNumberOfArguments(m);
            IMP wrap=NULL;
            if(nargs==2){ wrap=(IMP)K2ConfirmWrap0; }
            else if(nargs==3){
                char *at=method_copyArgumentType(m,2); char c=at?at[0]:0; if(at) free(at);
                if(c=='@'||c=='#') wrap=(IMP)K2ConfirmWrap1o;
                else if(c=='B'||c=='c') wrap=(IMP)K2ConfirmWrap1b;
            } else if(nargs==4){
                char *a2=method_copyArgumentType(m,2); char *a3=method_copyArgumentType(m,3);
                BOOL ok=(a2&&(a2[0]=='@'||a2[0]=='#')&&a3&&(a3[0]=='@'||a3[0]=='#'));
                if(a2) free(a2); if(a3) free(a3);
                if(ok) wrap=(IMP)K2ConfirmWrap2oo;
            }
            if(!wrap){ K2Log(@"confirm: %@.%@ unsupported signature (skip)", cn, ss); continue; }
            IMP orig=K2ReplaceMethod(classes[i], sel, wrap);
            if(!orig) continue;
            K2OrigIMPs()[key]=[NSValue valueWithPointer:(void*)orig];
            installed++; K2Log(@"confirm hook %@.%@ (cat=%@)", cn, ss, K2ConfirmCat(sel));
        }
    }
    free(classes); K2Log(@"confirm hooks installed: %d", installed);
}

// ---------- (3) Mute send (native long-press menu) ----------
// RUIN enables LINE's own long-press menu: the gate is the
// SendButtonLongPress view model's isMuteSupported (backed by the policy /
// labs + premium flags). We force that bool getter (ABI-verified) and set
// the same defaults RUIN sets; the keypath is probed at runtime in chat
// screens and the outcome logged. If the getter is not a plain ObjC bool
// getter in this build, we install nothing (RUIN's ABI-mismatch rule).
static BOOL K2MuteEnabled(void){ return K2B(@"lypMuteMessage", YES) || K2B(@"silentMessage", YES); }
static BOOL K2MuteSupportedWrap(id self, SEL _cmd){
    if(!K2SafeMode && K2MuteEnabled()){ K2Hit(@"mute.supported"); return YES; }
    NSString *key=[NSString stringWithFormat:@"%@|%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    NSValue *v=K2OrigIMPs()[key]; IMP orig=v? (IMP)[v pointerValue] : NULL;
    return orig? ((BOOL(*)(id,SEL))orig)(self,_cmd) : NO;
}
static void K2HookMuteSend(void){
    if(!K2MuteEnabled()){ K2Log(@"mute send OFF, skip"); return; }
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"RawPremiumMuteMessageEnabledKey"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    SEL sel=NSSelectorFromString(@"isMuteSupported");
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        Method m=class_getInstanceMethod(classes[i], sel);
        if(!m) continue;
        if(!K2IsBoolGetter(m)){ K2Log(@"mute: %@.isMuteSupported ABI mismatch (skip)", NSStringFromClass(classes[i])); continue; }
        NSString *key=[NSString stringWithFormat:@"%@|isMuteSupported", NSStringFromClass(classes[i])];
        if(K2OrigIMPs()[key]) continue;
        IMP orig=K2ReplaceMethod(classes[i], sel, (IMP)K2MuteSupportedWrap);
        if(orig){ K2OrigIMPs()[key]=[NSValue valueWithPointer:(void*)orig]; hooked++; K2Log(@"mute hook %@.isMuteSupported (ABI ok)", NSStringFromClass(classes[i])); }
    }
    free(classes);
    K2Log(@"mute hooks: %d", hooked);
    if(hooked==0) K2Log(@"mute: no ObjC bool getter isMuteSupported found — native long-press menu may stay hidden this build; keypath probe runs when a chat opens");
}
static int K2MuteProbes=0;
static void K2ProbeMuteKeypath(UIViewController *vc){
    if(K2MuteProbes>=5 || !K2MuteEnabled()) return;
    K2MuteProbes++;
    @try{
        id vm=[vc valueForKeyPath:@"chatViewModel.sendButtonLongPressViewModel"];
        K2Log(@"mute probe: chatViewModel.sendButtonLongPressViewModel -> %@", vm? NSStringFromClass([vm class]) : @"nil");
        if(vm){
            @try{ id sup=[vm valueForKey:@"isMuteSupported"]; K2Log(@"mute probe: isMuteSupported via KVC -> %@", sup); }@catch(__unused id e){ K2Log(@"mute probe: isMuteSupported KVC threw"); }
            @try{ id pol=[vm valueForKey:@"policy"]; K2Log(@"mute probe: policy -> %@", pol? NSStringFromClass([pol class]) : @"nil"); }@catch(__unused id e){}
        }
    }@catch(__unused id e){ K2Log(@"mute probe: keypath threw (chat VC shape differs in this build)"); }
}

// ---------- (2) My Themes registration (OwnedThemeProduct) ----------
// RUIN registers into LINE's own CoreData store ("Theme 2" schema,
// OwnedThemeProduct) using a context captured while LINE's theme
// management UI is on screen; the package is then applied by the user in
// LINE's My Themes screen — automatic applying is unimplemented even in
// RUIN (no callable DynamicThemeApplier ABI), so we do not attempt it.
static NSManagedObjectContext *K2ThemeCtx=nil;
static void K2CaptureThemeContext(id obj, NSString *src, int depth){
    if(!obj || depth>2 || K2ThemeCtx) return;
    if([obj isKindOfClass:[NSManagedObjectContext class]]){
        K2ThemeCtx=(NSManagedObjectContext*)obj;
        K2Log(@"theme: captured NSManagedObjectContext via %@", src);
        K2Hit(@"theme.ctxcapture");
        return;
    }
    for(NSString *k in @[@"managedObjectContext",@"context",@"moc",@"viewContext",@"coreDataContext"]){
        @try{ id v=[obj valueForKey:k]; if(v) K2CaptureThemeContext(v, [NSString stringWithFormat:@"%@.%@", src, k], depth+1); if(K2ThemeCtx) return; }@catch(__unused id e){}
    }
    if(depth<2){
        for(NSString *k in @[@"viewModel",@"repository",@"themeRepository",@"store",@"interactor",@"presenter",@"model"]){
            @try{ id v=[obj valueForKey:k]; if(v) K2CaptureThemeContext(v, [NSString stringWithFormat:@"%@.%@", src, k], depth+1); if(K2ThemeCtx) return; }@catch(__unused id e){}
        }
    }
}
static void K2ThemeRegisterDownloaded(NSArray<NSDictionary*> *jobs, void (^done)(NSString *summary)){
    NSManagedObjectContext *ctx=K2ThemeCtx;
    if(!ctx){
        NSString *s=@"登録できません: 純正のテーマ管理画面がまだ開かれていないため、登録先 (CoreData) を捕捉できていません。先に「LINEのテーマ設定を開く」からテーマ管理画面を一度表示してから、もう一度お試しください。";
        K2Log(@"theme register: no captured context (jobs=%lu)", (unsigned long)jobs.count);
        if(done) done(s);
        return;
    }
    [ctx performBlock:^{
        NSManagedObjectModel *model=ctx.persistentStoreCoordinator.managedObjectModel;
        NSEntityDescription *entity=model.entitiesByName[@"OwnedThemeProduct"] ?: model.entitiesByName[@"ManagedOwnedThemeProduct"];
        if(!entity){
            NSString *s=@"登録できません: OwnedThemeProduct エンティティが見つかりませんでした (スキーマ不一致のため中止しました)。";
            K2Log(@"theme register: entity not found (model entities=%lu)", (unsigned long)model.entitiesByName.count);
            dispatch_async(dispatch_get_main_queue(), ^{ if(done) done(s); });
            return;
        }
        NSDictionary *attrs=entity.attributesByName;
        if(!attrs[@"productID"]){
            NSString *s=@"登録できません: OwnedThemeProduct に productID 属性がありません (スキーマ不一致のため中止しました)。";
            K2Log(@"theme register: productID attribute missing; attrs=%@", attrs.allKeys);
            dispatch_async(dispatch_get_main_queue(), ^{ if(done) done(s); });
            return;
        }
        K2Log(@"theme register: entity=%@ attrs=%@", entity.name, attrs.allKeys);
        NSMutableArray<NSString*> *lines=[NSMutableArray array];
        NSInteger okCount=0, skipCount=0, failCount=0;
        for(NSDictionary *job in jobs){
            NSString *pid=job[@"pid"];
            @try{
                NSFetchRequest *fr=[NSFetchRequest fetchRequestWithEntityName:entity.name];
                fr.predicate=[NSPredicate predicateWithFormat:@"productID == %@", pid];
                NSUInteger cnt=[ctx countForFetchRequest:fr error:nil];
                if(cnt!=NSNotFound && cnt>0){ skipCount++; [lines addObject:[NSString stringWithFormat:@"%@: 登録済みのためスキップ", pid]]; K2Log(@"theme register: %@ already present (%lu) — skip", pid, (unsigned long)cnt); continue; }
                NSManagedObject *obj=[NSEntityDescription insertNewObjectForEntityForName:entity.name inManagedObjectContext:ctx];
                [obj setValue:pid forKey:@"productID"];
                if(attrs[@"productAvailability"]) [obj setValue:@1 forKey:@"productAvailability"];
                NSAttributeDescription *it=attrs[@"installedTime"];
                if(it){
                    switch(it.attributeType){
                        case NSDateAttributeType: [obj setValue:[NSDate date] forKey:@"installedTime"]; break;
                        case NSDoubleAttributeType: case NSFloatAttributeType: case NSDecimalAttributeType:
                            [obj setValue:@([[NSDate date] timeIntervalSince1970]) forKey:@"installedTime"]; break;
                        case NSInteger16AttributeType: case NSInteger32AttributeType: case NSInteger64AttributeType:
                            [obj setValue:@((long long)[[NSDate date] timeIntervalSince1970]) forKey:@"installedTime"]; break;
                        default: K2Log(@"theme register: installedTime attribute type %lu not set", (unsigned long)it.attributeType); break;
                    }
                }
                okCount++; [lines addObject:[NSString stringWithFormat:@"%@: 登録しました", pid]];
                K2Log(@"theme register: inserted %@ productID=%@", entity.name, pid);
            }@catch(__unused id e){ failCount++; [lines addObject:[NSString stringWithFormat:@"%@: 登録に失敗", pid]]; K2Log(@"theme register: insert threw for %@", pid); }
        }
        NSError *err=nil;
        BOOL saved=[ctx save:&err];
        if(!saved) K2Log(@"theme register: context save failed: %@", err);
        // Our own registry (independent of LINE's store) for the UI/log.
        @try{
            NSString *rp=[[K2DataDir() stringByAppendingPathComponent:@"themes"] stringByAppendingPathComponent:@"registered.plist"];
            [[NSFileManager defaultManager] createDirectoryAtPath:[rp stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
            NSMutableDictionary *reg=[[NSDictionary dictionaryWithContentsOfFile:rp] mutableCopy] ?: [NSMutableDictionary dictionary];
            for(NSDictionary *job in jobs) reg[job[@"pid"]]=[NSDate date];
            [reg writeToFile:rp atomically:YES];
        }@catch(__unused id e){}
        K2Hit(@"theme.register");
        NSString *summary=[NSString stringWithFormat:@"登録結果 (保存=%@): 登録 %ld / スキップ %ld / 失敗 %ld\n%@\n適用は純正のマイテーマ画面で選んでください。", saved?@"成功":@"失敗", (long)okCount, (long)skipCount, (long)failCount, [lines componentsJoinedByString:@"\n"]];
        K2Log(@"theme register done: %@", summary);
        dispatch_async(dispatch_get_main_queue(), ^{ if(done) done(summary); });
    }];
}
// Observation only: RUIN gates its "applied" marker on these callbacks.
static void K2ThemeApplyWrap(id self, SEL _cmd, id arg){
    NSString *key=[NSString stringWithFormat:@"%@|%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    K2Hit([NSString stringWithFormat:@"theme.observe.%@", NSStringFromSelector(_cmd)]);
    K2Log(@"theme observe: %@ arg=%@", key, arg);
    NSValue *v=K2OrigIMPs()[key]; IMP orig=v? (IMP)[v pointerValue] : NULL;
    if(orig) ((void(*)(id,SEL,id))orig)(self,_cmd,arg);
}
static void K2HookThemeObserve(void){
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(NSString *ss in @[@"didApplyPackage:",@"didFailToApplyPackage:"]){
        SEL sel=NSSelectorFromString(ss);
        for(int i=0;i<n;i++){
            NSString *cn=NSStringFromClass(classes[i]);
            if(![cn containsString:@"Theme"]) continue;
            Method m=class_getInstanceMethod(classes[i], sel);
            if(!m) continue;
            char *rt=method_copyReturnType(m); BOOL voidRet=(rt&&rt[0]=='v'); if(rt) free(rt);
            char *at=method_copyArgumentType(m,2); BOOL objArg=(at&&(at[0]=='@'||at[0]=='#')); if(at) free(at);
            if(!voidRet || method_getNumberOfArguments(m)!=3 || !objArg) continue;
            NSString *key=[NSString stringWithFormat:@"%@|%@", cn, ss];
            if(K2OrigIMPs()[key]) continue;
            IMP orig=K2ReplaceMethod(classes[i], sel, (IMP)K2ThemeApplyWrap);
            if(orig){ K2OrigIMPs()[key]=[NSValue valueWithPointer:(void*)orig]; hooked++; K2Log(@"theme observe hook %@.%@", cn, ss); }
        }
    }
    free(classes); K2Log(@"theme observe hooks: %d", hooked);
}

// ---------- (4) Secondary-login mode toggle ----------
// Observation wrappers for the login screen's own mode buttons (RUIN hooks
// the same selectors): log-only, the original action always runs.
static void K2LoginObserveHit(id self, SEL _cmd){
    K2Hit(@"login.button");
    K2Log(@"login observe: %@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd));
}
static void K2LoginWrap0(id self, SEL _cmd){
    K2LoginObserveHit(self,_cmd);
    NSString *key=[NSString stringWithFormat:@"%@|%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    NSValue *v=K2OrigIMPs()[key]; IMP orig=v? (IMP)[v pointerValue] : NULL;
    if(orig) ((void(*)(id,SEL))orig)(self,_cmd);
}
static void K2LoginWrap1(id self, SEL _cmd, id a){
    K2LoginObserveHit(self,_cmd);
    NSString *key=[NSString stringWithFormat:@"%@|%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    NSValue *v=K2OrigIMPs()[key]; IMP orig=v? (IMP)[v pointerValue] : NULL;
    if(orig) ((void(*)(id,SEL,id))orig)(self,_cmd,a);
}
static void K2HookLoginObserve(void){
    if(!K2B(@"ipadLogin", NO)){ K2Log(@"login observe: ipadLogin OFF, skip"); return; }
    NSArray<NSString*> *names=@[@"showPrimaryDeviceLoginButtonPressed",@"showQRCodeLoginButtonPressed",@"showPrimaryDeviceLoginButtonPressed:",@"showQRCodeLoginButtonPressed:"];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        NSString *cn=NSStringFromClass(classes[i]);
        if(![cn containsString:@"Login"]) continue;
        for(NSString *ss in names){
            SEL sel=NSSelectorFromString(ss);
            Method m=class_getInstanceMethod(classes[i], sel);
            if(!m) continue;
            char *rt=method_copyReturnType(m); BOOL voidRet=(rt&&rt[0]=='v'); if(rt) free(rt);
            if(!voidRet) continue;
            unsigned nargs=method_getNumberOfArguments(m);
            IMP wrap=NULL;
            if(nargs==2) wrap=(IMP)K2LoginWrap0;
            else if(nargs==3){ char *at=method_copyArgumentType(m,2); if(at&&(at[0]=='@'||at[0]=='#')) wrap=(IMP)K2LoginWrap1; if(at) free(at); }
            if(!wrap) continue;
            NSString *key=[NSString stringWithFormat:@"%@|%@", cn, ss];
            if(K2OrigIMPs()[key]) continue;
            IMP orig=K2ReplaceMethod(classes[i], sel, wrap);
            if(orig){ K2OrigIMPs()[key]=[NSValue valueWithPointer:(void*)orig]; hooked++; K2Log(@"login observe hook %@.%@", cn, ss); }
        }
    }
    free(classes); K2Log(@"login observe hooks: %d", hooked);
}
@implementation K2Helper (K2Login)
- (void)k2_toggleLoginMode{
    BOOL cur=K2B(@"secondaryMode", YES);
    K2S(@"secondaryMode", !cur); [[NSUserDefaults standardUserDefaults] synchronize];
    K2Hit(@"login.modeToggle");
    K2Log(@"secondaryMode -> %d (applies from next launch)", !cur);
    NSString *msg=[NSString stringWithFormat:@"ログイン方式を「%@」に切り替えました。LINEを完全終了して再起動すると、次回起動から適用されます。ログイン済みの状態では変更されません。", !cur? @"サブ端末モード" : @"通常モード"];
    UIViewController *top=[self topVC]; if(!top) return;
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"ログイン方式" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [top presentViewController:ac animated:YES completion:nil];
}
@end

// Per-VC-appear work for the v1.2.0 features (called from the
// UIViewController viewDidAppear hook installed at stage 1).
static void K2OnVCAppeared(UIViewController *vc){
    NSString *cn=NSStringFromClass([vc class]);
    @try{ [[K2Helper shared] tryInstallSettingsEntry:vc]; }@catch(__unused id e){ K2Log(@"settings entry install threw in %@", cn); }
    if([cn containsString:@"Theme"]){ @try{ K2CaptureThemeContext(vc, cn, 0); }@catch(__unused id e){} }
    if([cn containsString:@"ChatViewController"]) K2ProbeMuteKeypath(vc);
    // v1.3.0 profile-image save (default OFF): in profile / image-viewer
    // screens, attach a save button for the largest image view on screen.
    if(K2B(@"profileImageSave", NO) && ([cn containsString:@"Profile"] || [cn containsString:@"PhotoViewer"] || [cn containsString:@"ImageViewer"])){
        @try{
            UIView *view=vc.view;
            if(view && ![view viewWithTag:987662]){
                UIImageView *best=nil; CGFloat bestArea=0;
                NSMutableArray *stack=[NSMutableArray arrayWithObject:view];
                while(stack.count){
                    UIView *v=stack.lastObject; [stack removeLastObject];
                    if([v isKindOfClass:[UIImageView class]]){
                        UIImageView *iv=(UIImageView*)v;
                        CGFloat area=iv.bounds.size.width*iv.bounds.size.height;
                        if(iv.image && iv.bounds.size.width>=150 && iv.bounds.size.height>=150 && area>bestArea){ best=iv; bestArea=area; }
                    }
                    for(UIView *s in v.subviews) [stack addObject:s];
                }
                if(best){
                    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
                    b.tag=987662;
                    b.translatesAutoresizingMaskIntoConstraints=NO;
                    b.backgroundColor=[UIColor colorWithRed:0.02 green:0.72 blue:0.32 alpha:0.92];
                    b.layer.cornerRadius=8;
                    [b setTitle:@"画像を保存" forState:UIControlStateNormal];
                    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
                    b.titleLabel.font=[UIFont boldSystemFontOfSize:14];
                    objc_setAssociatedObject(b,@"k2image",best.image,OBJC_ASSOCIATION_RETAIN);
                    [b addTarget:[K2Helper shared] action:@selector(k2_saveProfileImageTap:) forControlEvents:UIControlEventTouchUpInside];
                    [view addSubview:b];
                    [NSLayoutConstraint activateConstraints:@[
                        [b.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
                        [b.bottomAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.bottomAnchor constant:-16],
                        [b.widthAnchor constraintEqualToConstant:200],
                        [b.heightAnchor constraintEqualToConstant:44],
                    ]];
                    K2Hit(@"profile.save.button");
                    K2Log(@"profile save button injected into %@ (image %.0fx%.0f)", cn, best.image.size.width, best.image.size.height);
                } else {
                    K2Log(@"profile save: no large image view in %@", cn);
                }
            }
        }@catch(__unused id e){ K2Log(@"profile save: probe threw in %@", cn); }
    }
    if(K2B(@"ipadLogin", NO) && [cn containsString:@"SecondaryLogin"]){
        UIView *view=vc.view;
        if(view && ![view viewWithTag:987657]){
            UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
            b.tag=987657;
            b.translatesAutoresizingMaskIntoConstraints=NO;
            b.backgroundColor=[UIColor colorWithRed:0.02 green:0.72 blue:0.32 alpha:0.92];
            b.layer.cornerRadius=8;
            [b setTitle:@"K2: ログイン方式を切り替え" forState:UIControlStateNormal];
            [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            b.titleLabel.font=[UIFont boldSystemFontOfSize:14];
            [b addTarget:[K2Helper shared] action:@selector(k2_toggleLoginMode) forControlEvents:UIControlEventTouchUpInside];
            [view addSubview:b];
            [NSLayoutConstraint activateConstraints:@[
                [b.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
                [b.bottomAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.bottomAnchor constant:-16],
                [b.widthAnchor constraintEqualToConstant:280],
                [b.heightAnchor constraintEqualToConstant:44],
            ]];
            K2Log(@"secondary login toggle button injected into %@", cn);
        }
    }
}

// ---------- (5) Seasonal chat effects: discovery only this version ----------
// RUIN rewrites the period windows in the server-provided effect metadata
// (fetched via getChatEffectMetaList using a request context captured from
// read tracking). We cannot capture that Thrift context safely yet, so
// v1.2.0 only dumps the relevant classes/methods to the log; no behaviour
// is changed. Implementing the rewrite is future work once a device log
// shows the concrete fetch path.
static void K2DiscoveryLog120(void){
    NSArray<NSString*> *subs=@[@"ChatEffect",@"SendButtonLongPress",@"NCXFreeCall",@"NCXGroupCall"];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    for(NSString *sub in subs){
        int logged=0;
        for(int i=0;i<n && logged<12;i++){
            NSString *cn=NSStringFromClass(classes[i]);
            if(![cn containsString:sub]) continue;
            unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
            NSMutableArray *names=[NSMutableArray array];
            for(unsigned int j=0;j<mc && j<40;j++) [names addObject:NSStringFromSelector(method_getName(methods[j]))];
            if(methods) free(methods);
            K2Log(@"discovery120 %@ (%u methods): %@", cn, mc, [names componentsJoinedByString:@", "]);
            logged++;
        }
        K2Log(@"discovery120 %@ classes logged: %d", sub, logged);
    }
    free(classes);
}

// v1.3.0 seasonal effects: discovery only (default OFF). The period-window
// rewrite needs the Thrift request context from getChatEffectMetaList,
// which we still cannot capture safely, so no behaviour is changed; this
// dumps the concrete ChatEffect classes/methods present in this build so
// a device log can show the real fetch path for a future attempt.
static void K2DiscoverySeasonal(void){
    if(!K2B(@"seasonalDiscovery", NO)){ K2Log(@"seasonal discovery OFF, skip"); return; }
    NSArray<NSString*> *subs=@[@"ChatEffect",@"AnimationBackgroundEffect",@"EventEffect"];
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=(Class*)malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    for(NSString *sub in subs){
        int logged=0;
        for(int i=0;i<n && logged<12;i++){
            NSString *cn=NSStringFromClass(classes[i]);
            if(![cn containsString:sub]) continue;
            unsigned int mc=0; Method *methods=class_copyMethodList(classes[i],&mc);
            NSMutableArray *names=[NSMutableArray array];
            for(unsigned int j=0;j<mc && j<40;j++) [names addObject:NSStringFromSelector(method_getName(methods[j]))];
            if(methods) free(methods);
            K2Log(@"seasonal discovery %@ (%u methods): %@", cn, mc, [names componentsJoinedByString:@", "]);
            logged++;
        }
        K2Log(@"seasonal discovery %@ classes logged: %d", sub, logged);
    }
    // Selector-level evidence for the meta fetch path.
    for(NSString *ss in @[@"getChatEffectMetaList",@"getChatEffectMetaListWithCompletion:",@"chatEffectMetaList"]){
        SEL sel=NSSelectorFromString(ss);
        int found=0;
        for(int i=0;i<n && found<8;i++){
            if(class_getInstanceMethod(classes[i],sel) || class_getClassMethod(classes[i],sel)){
                K2Log(@"seasonal discovery selector %@ on %@", ss, NSStringFromClass(classes[i]));
                found++;
            }
        }
        K2Log(@"seasonal discovery selector %@ owners: %d", ss, found);
    }
    free(classes);
    K2Log(@"seasonal: discovery only — period-limit removal NOT implemented (Thrift context capture unverified)");
}

// ================= init =================
// v1.1.1 staging (crash isolation):
//  stage 0 (constructor): create the log folder/file and decide safe mode.
//     Nothing else runs inside the constructor — v1.1.0 installed global
//     swizzles there, before UIKit/app state was ready.
//  stage 1 (first DidBecomeActive = main UI reached): floating button +
//     infrastructure swizzles (skipped entirely in safe mode).
//  stage 2 (+2 s): per-feature hook installs, each individually @try-guarded
//     and reach-logged, so the log shows exactly how far startup got.
//     v1.2.1: installs are dispersed 0.25 s apart and each writes its name
//     to Documents/LINEMod/last_hook.txt (fsync) before running.
//  stage 3 (+15 s, and only if a root VC exists): clear the launch marker.
//     If the process dies before stage 3, the marker survives; 2 unstable
//     launches in a row put the next launch into safe mode (settings UI
//     only, all hooks OFF), and a stable safe-mode launch resets the count.
static BOOL K2StepDisabled(NSString *name){
    id dis=K2State()[@"disabledSteps"];
    return [dis isKindOfClass:[NSArray class]] && [dis containsObject:name];
}
static void K2InstallInfra(void){
    K2Log(@"stage1: installing infrastructure swizzles");
    if(K2LYPOn() && !K2StepDisabled(@"stage1-boolForKey")){
        K2Checkpoint(@"stage1-boolForKey");
        @try{ K2Swizzle([NSUserDefaults class], @selector(boolForKey:), @selector(k2_boolForKey:)); K2Log(@"stage1: boolForKey swizzle installed (allowlist, cached master)"); }@catch(__unused id e){ K2Log(@"stage1: boolForKey swizzle failed"); }
    } else {
        K2Log(@"stage1: boolForKey swizzle skipped (LYP %@)", K2LYPOn()? @"auto-disabled" : @"OFF");
    }
    @try{ K2Swizzle([UIViewController class], @selector(viewDidAppear:), @selector(k2_viewDidAppear:)); }@catch(__unused id e){ K2Log(@"stage1: viewDidAppear swizzle failed"); }
    @try{ K2Swizzle([UIView class], @selector(didMoveToWindow), @selector(k2_didMoveToWindow)); }@catch(__unused id e){ K2Log(@"stage1: didMoveToWindow swizzle failed"); }
    @try{ K2Swizzle([UILabel class], @selector(setText:), @selector(k2_setText:)); }@catch(__unused id e){ K2Log(@"stage1: setText swizzle failed"); }
    if(K2B(@"confirmSend", NO)){ @try{ K2Swizzle([UIControl class], @selector(sendAction:to:forEvent:), @selector(k2_sendAction:to:forEvent:)); }@catch(__unused id e){ K2Log(@"stage1: sendAction swizzle failed"); } }
    K2Log(@"stage1: infrastructure swizzles done");
}
static void K2InstallFeatureHooks(void){
    // v1.2.1: dispersed installs (0.25 s apart on the main queue) with a
    // synchronous checkpoint (Documents/LINEMod/last_hook.txt) written
    // before each hook, so a crash during stage 2 names the exact hook.
    static NSArray *steps=nil;
    if(!steps) steps=@[
        @[@"premium getters", ^{ K2HookPremiumGetters(); }],
        @[@"lyp flag defaults", ^{ K2ApplyPremiumFlagDefaults(); }],
        @[@"readUpTo gate", ^{ K2HookReadUpTo(); }],
        @[@"read-hide pattern", ^{ K2HookByPattern(@[@"markAsRead"], @[@"messaging",@"chat"], @"read-hide", @"hideReadReceipt"); }],
        @[@"operation observer", ^{ K2HookOperationObserver(); }],
        @[@"unsend-block pattern", ^{ K2HookByPattern(@[@"unsendMessage",@"destroyMessage"], @[@"messaging",@"operation",@"service"], @"unsend-block", @"blockUnsend"); }],
        @[@"secondary device", ^{ K2HookSecondary(); }],
        @[@"age verification", ^{ K2HookAge(); }],
        @[@"custom font", ^{ K2InstallFont(); }],
        @[@"confirmations (call/camera/end)", ^{ K2HookConfirmations(); }],
        @[@"mute send", ^{ K2HookMuteSend(); }],
        @[@"theme apply observe", ^{ K2HookThemeObserve(); }],
        @[@"login observe", ^{ K2HookLoginObserve(); }],
        @[@"discovery log", ^{ K2DiscoveryLog(); }],
        @[@"discovery log (v1.2.0 targets)", ^{ K2DiscoveryLog120(); }],
        @[@"seasonal discovery (v1.3.0, opt-in)", ^{ K2DiscoverySeasonal(); }],
    ];
    K2Log(@"stage2: installing %lu feature hooks (dispersed 0.25s apart, checkpointed)", (unsigned long)steps.count);
    for(NSUInteger i=0;i<steps.count;i++){
        NSString *name=steps[i][0];
        void (^body)(void)=steps[i][1];
        BOOL last=(i==steps.count-1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(i*0.25*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if(K2StepDisabled(name)){ K2Log(@"stage2: step auto-disabled after previous crash, skipped: %@", name); if(last){ K2Checkpoint(@"ALL_DONE"); } return; }
            K2Checkpoint(name);
            @try{ K2Log(@"stage2: installing hook: %@", name); body(); }
            @catch(__unused id e){ K2Log(@"stage2: %@ hook error", name); }
            if(last){
                K2Checkpoint(@"ALL_DONE");
                K2Log(@"stage2: deferred hooks done; hits: %@", K2HitSummary());
            }
        });
    }
}
__attribute__((constructor)) static void K2Init(void){
    @autoreleasepool{
        // --- stage 0: files first, before any hook or swizzle ---
        K2BootstrapFiles();
        K2RefreshLYPCache(); // plain BOOL for the boolForKey hook; no defaults reads inside it
        // --- launch guard / safe mode ---
        NSMutableDictionary *st=K2State();
        BOOL prevInProgress=[st[@"inProgress"] boolValue];
        NSInteger streak=[st[@"streak"] integerValue];
        if(prevInProgress) streak+=1;
        BOOL forceSafe=K2B(@"forceSafeNext", NO);
        if(forceSafe){ K2S(@"forceSafeNext", NO); [[NSUserDefaults standardUserDefaults] synchronize]; }
        K2SafeMode=(streak>=2) || forceSafe;
        st[@"inProgress"]=@YES; st[@"streak"]=@(streak); K2StateSave(st);
        K2Log(@"==== LINE Mod (K2ge3Air-Repro) v%@ launch (LINE %@) safeMode=%d unstableStreak=%ld ====", K2_VERSION, [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"], K2SafeMode, (long)streak);
        // v1.2.1: report where the previous launch got to, then reset the
        // checkpoint so this launch's progress is tracked from stage 0.
        NSString *prevHook=K2ReadCheckpoint();
        K2Log(@"previous launch last_hook checkpoint: %@", prevHook.length? prevHook : @"(none)");
        // v1.4.0 crash-loop breaker: if the previous launch died during a
        // named step, auto-disable just that step (LYP: persist master
        // OFF) so this launch recovers with saved settings intact. The
        // user can re-enable from settings.
        if(prevInProgress && prevHook.length &&
           ![prevHook isEqualToString:@"ALL_DONE"] && ![prevHook isEqualToString:@"SAFE_MODE"] &&
           ![prevHook isEqualToString:@"stage0"] && ![prevHook isEqualToString:@"stage1-done"]){
            NSMutableDictionary *st2=K2State();
            NSMutableArray *dis=[st2[@"disabledSteps"] mutableCopy] ?: [NSMutableArray array];
            if(![dis containsObject:prevHook]) [dis addObject:prevHook];
            st2[@"disabledSteps"]=dis; K2StateSave(st2);
            K2Log(@"crash-loop breaker: previous launch died during '%@' — step auto-disabled", prevHook);
            if([prevHook isEqualToString:@"premium getters"] || [prevHook isEqualToString:@"lyp flag defaults"] || [prevHook isEqualToString:@"stage1-boolForKey"]){
                K2S(@"lypMaster", NO); [[NSUserDefaults standardUserDefaults] synchronize];
                K2RefreshLYPCache();
                K2Log(@"crash-loop breaker: LYP master persisted OFF for recovery (re-enable in settings)");
            }
        }
        K2Checkpoint(K2SafeMode? @"SAFE_MODE" : @"stage0");
        if(K2SafeMode) K2Log(@"SAFE MODE: all hooks will be skipped this launch (settings UI only). A stable launch resets this.");
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note){
            [[K2Helper shared] installButton];
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                K2Log(@"stage1: main UI reached (DidBecomeActive)");
                if(!K2SafeMode){
                    K2Checkpoint(@"stage1-infra");
                    K2InstallInfra();
                    K2Checkpoint(@"stage1-done");
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ K2InstallFeatureHooks(); });
                } else {
                    K2Log(@"stage1: safe mode — infra and feature hooks skipped");
                }
                // --- stage 3: stability marker ---
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(15*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    BOOL mainUI=([K2Helper shared].keyWindow.rootViewController!=nil);
                    if(mainUI){
                        NSMutableDictionary *s2=K2State(); s2[@"inProgress"]=@NO; s2[@"streak"]=@0; K2StateSave(s2);
                        K2Log(@"stage3: launch marked stable (15s + main UI); hits so far: %@", K2HitSummary());
                    } else {
                        K2Log(@"stage3: root VC not present yet — marker kept (launch not counted as stable)");
                    }
                });
            });
        }];
    }
}
