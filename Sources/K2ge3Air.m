// K2ge3Air-Repro v1.1.1 — clean-room reimplementation (no original code).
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
#import <objc/runtime.h>
#include <string.h>
#include <stdlib.h>

#define K2_VERSION @"1.1.1"

// ================= prefs / log / hits =================
static BOOL K2B(NSString *key, BOOL def){
    NSString *k=[@"K2_" stringByAppendingString:key];
    if([[NSUserDefaults standardUserDefaults] objectForKey:k]==nil) return def;
    return [[NSUserDefaults standardUserDefaults] boolForKey:k];
}
static void K2S(NSString *key, BOOL v){ [[NSUserDefaults standardUserDefaults] setBool:v forKey:[@"K2_" stringByAppendingString:key]]; }
static NSInteger K2I(NSString *key, NSInteger def){
    NSString *k=[@"K2_" stringByAppendingString:key];
    if([[NSUserDefaults standardUserDefaults] objectForKey:k]==nil) return def;
    return [[NSUserDefaults standardUserDefaults] integerForKey:k];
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
static NSMutableDictionary<NSString*,NSNumber*> *K2Hits(void){
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o,^{ d=[NSMutableDictionary dictionary]; });
    return d;
}
static void K2Hit(NSString *name){
    @synchronized(K2Hits()){ K2Hits()[name]=@([K2Hits()[name] integerValue]+1); }
}
static NSString *K2HitSummary(void){
    @synchronized(K2Hits()){
        if(K2Hits().count==0) return @"(no hits yet)";
        NSMutableArray *parts=[NSMutableArray array];
        for(NSString *k in [K2Hits().allKeys sortedArrayUsingSelector:@selector(compare:)])
            [parts addObject:[NSString stringWithFormat:@"%@=%@",k,K2Hits()[k]]];
        return [parts componentsJoinedByString:@", "];
    }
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
- (void)toast:(NSString*)msg;
- (UIViewController*)topVC;
@end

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
    self.status=[[UILabel alloc] initWithFrame:CGRectMake(20,400,w-40,180)];
    self.status.numberOfLines=0; self.status.font=[UIFont systemFontOfSize:12]; self.status.textColor=[UIColor secondaryLabelColor];
    self.status.text=@"RUIN方式: shop.line-scdn.net の theme.zip URLを組み立てて直接取得します。\nマイテーマへの登録は LINE の CoreData (OwnedThemeProduct) への書き込みが必要で、ABI未検証のためこの版では行いません (ダウンロードまで)。適用はLINEのテーマ設定から行ってください。サーバーが応答しない場合は取得できません。";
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

@interface K2SettingsVC: UIViewController <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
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
self.titles=@[@"K2ge3Air 機能",@"LYPプレミアム (クライアント側)",@"タブ管理"];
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
@{@"t":@"年齢確認をスキップ",@"k":@"bypassAge",@"d":@NO},
@{@"t":@"カスタムフォント (OTF/TTF)",@"k":@"customFont",@"d":@NO},
@{@"t":@"フォントファイルを選択",@"act":@"font"},
@{@"t":@"Markdown有効化 (実験的)",@"k":@"enableMarkdown",@"d":@NO},
@{@"t":@"iPadとしてログイン (再ログイン必要)",@"k":@"ipadLogin",@"d":@NO},
@{@"t":@"テーマDL・管理 (RUIN方式)",@"act":@"themes"},
@{@"t":@"MID検索・コピー",@"act":@"mid"},
@{@"t":@"次回起動をセーフモードにする",@"k":@"forceSafeNext",@"d":@NO},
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
UILabel *foot=[[UILabel alloc] initWithFrame:CGRectMake(16,8,UIScreen.mainScreen.bounds.size.width-32,190)];
foot.numberOfLines=0; foot.font=[UIFont systemFontOfSize:12]; foot.textColor=[UIColor secondaryLabelColor];
foot.text=[NSString stringWithFormat:@"K2ge3Air 再現版 v%@ / 無料・ライセンス不要\n%@LYP: クライアント側の会員判定を解放します。ダウンロード/バックアップ/アップロード等はサーバー側で検証される場合があり、その場合は動作しません (実機未確認)。\nフック ヒット数: %@\nログ: ファイル App → LINE → LINEMod/k2ge3air.log\n一部設定はアプリ再起動後に反映されます。", K2_VERSION, K2SafeMode?@"【セーフモード中: 全フックOFFで起動しています】\n":@"", K2HitSummary()];
UIView *fv=[[UIView alloc] initWithFrame:CGRectMake(0,0,UIScreen.mainScreen.bounds.size.width,210)];
[fv addSubview:foot]; self.table.tableFooterView=fv;
}
- (void)k2_close{ [self dismissViewControllerAnimated:YES completion:nil];}
- (NSInteger)numberOfSectionsInTableView:(UITableView*)tv{ return (NSInteger)self.sections.count;}
- (NSString*)tableView:(UITableView*)tv titleForHeaderInSection:(NSInteger)s{ return self.titles[(NSUInteger)s];}
- (NSInteger)tableView:(UITableView*)tv numberOfRowsInSection:(NSInteger)s{ return (NSInteger)self.sections[(NSUInteger)s].count;}
- (UITableViewCell*)tableView:(UITableView*)tv cellForRowAtIndexPath:(NSIndexPath*)ip{
K2Cell *c=[tv dequeueReusableCellWithIdentifier:@"c" forIndexPath:ip];
NSDictionary *r=self.sections[(NSUInteger)ip.section][(NSUInteger)ip.row];
// Full configuration in every branch (prepareForReuse already cleared all
// of these; nothing is left at whatever a previous row set).
c.textLabel.text=r[@"t"]; c.textLabel.numberOfLines=0;
c.detailTextLabel.text=nil;
c.accessoryView=nil; c.accessoryType=UITableViewCellAccessoryNone;
if(r[@"k"]){
c.selectionStyle=UITableViewCellSelectionStyleNone;
UISwitch *sw=[UISwitch new]; sw.tag=ip.section*100+ip.row; sw.on=K2B(r[@"k"],[r[@"d"] boolValue]);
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
NSDictionary *r=self.sections[(NSUInteger)(sw.tag/100)][(NSUInteger)(sw.tag%100)];
K2S(r[@"k"], sw.on); [[NSUserDefaults standardUserDefaults] synchronize];
K2Log(@"setting %@ = %d", r[@"k"], sw.on);
}
- (void)tableView:(UITableView*)tv didSelectRowAtIndexPath:(NSIndexPath*)ip{
[tv deselectRowAtIndexPath:ip animated:YES];
NSDictionary *r=self.sections[(NSUInteger)ip.section][(NSUInteger)ip.row];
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
- (void)installButton{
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
@end

// ================= LYP Premium central hook =================
// Evidence (LINE 26.19.0 binary strings): isPremium, isPremiumUser, isPremiumActive,
// isPremiumBackupEnabled, isPremiumAlbumFeatureEnabled, isPremiumMuteMessage(Enabled),
// isLYPPremiumSubscribed, isLYPMembershipActive, isLYPSubProfileEnabled,
// isPremiumFontEligible/Enabled, supportsPremiumUnsend, supportsMessageEdit,
// isMuteMessageAvailable, isSilentMessageAvailable/Enabled, IsPremium*EnabledKey /
// IsLYP*Key feature-flag keys (see docs/ANALYSIS.md).
static BOOL K2LYPOn(void){ return K2B(@"lypMaster", YES);}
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
static BOOL K2IsBoolGetter(Method m){
char *t=method_copyReturnType(m); BOOL ok=(t && (t[0]=='B'||t[0]=='c')); if(t) free(t);
return ok && method_getNumberOfArguments(m)==2;
}
static void K2HookPremiumGetters(void){
if(!K2LYPOn()){ K2Log(@"LYP master OFF, skip premium hooks"); return;}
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
if(!isY &&!isN) continue;
if(!K2IsBoolGetter(methods[j])) continue;
method_setImplementation(methods[j], (IMP)(isY?K2ReturnYES:K2ReturnNO));
if(isY) hookedY++; else hookedN++;
K2Log(@"LYP hook %@.%@ -> %@", NSStringFromClass(classes[i]), sn, isY?@"YES":@"NO");
}
if(methods) free(methods);
}
free(classes);
K2Log(@"LYP premium getter hooks: YES=%d NO=%d", hookedY, hookedN);
NSArray *flagKeys=@[@"IsPremiumUnsendEnabledKey",@"IsPremiumMuteMessageEnabledKey",@"IsPremiumMessageEditEnabledKey",
@"IsPremiumMessageEditMarkEntryEnabledKey",@"IsPremiumBackupEnabledKey",@"IsPremiumMessageSchedulingEnabledKey",
@"IsLYPPremiumAppIconEnabledKey",@"IsLYPAgreementEnabledKey",@"IsLYPLiteEnjoyEntryEnabledKey"];
for(NSString *k in flagKeys){ [[NSUserDefaults standardUserDefaults] setBool:YES forKey:k];}
// RUIN: silent message goes through the Labs flag + chat.silentmessage setting.
if(K2B(@"silentMessage", YES)) [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"LabsSilentMessageEnabledKey"];
[[NSUserDefaults standardUserDefaults] synchronize];
K2Log(@"LYP feature-flag defaults set: %lu (+silent labs=%d)", (unsigned long)flagKeys.count, K2B(@"silentMessage", YES));
}

// NSUserDefaults hook: any key containing Premium/LYP returns YES while master is ON.
@interface NSUserDefaults (K2)
- (BOOL)k2_boolForKey:(NSString*)k;
@end
@implementation NSUserDefaults (K2)
- (BOOL)k2_boolForKey:(NSString*)k{
if(!K2SafeMode && K2LYPOn() && k && ([k containsString:@"Premium"]||[k containsString:@"LYP"])){
if(![k containsString:@"Disabled"] && ![k containsString:@"Hidden"] && ![k containsString:@"Expired"]){
return YES;
}
}
return [self k2_boolForKey:k];
}
@end

// ================= Read gate (RUIN core selector) =================
// RUIN gates read receipts at -readUpToMessage:inRoom:completion:
// (evidenced in both RUIN and the LINE 26.19.0 binary).
static void K2ReadUpToBlocked(id self, SEL _cmd, id msg, id room, id completion){
    (void)msg;(void)room;(void)completion;
    K2Hit(@"read.block");
    if([K2Hits()[@"read.block"] integerValue]<=20) K2Log(@"read blocked %@.readUpToMessage (hit %@)", NSStringFromClass([self class]), K2Hits()[@"read.block"]);
}
static void K2HookReadUpTo(void){
    if(!K2B(@"hideReadReceipt", YES)){ K2Log(@"hideRead OFF, skip readUpTo hook"); return; }
    SEL sel=NSSelectorFromString(@"readUpToMessage:inRoom:completion:");
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
    int hooked=0;
    for(int i=0;i<n;i++){
        Method m=class_getInstanceMethod(classes[i], sel);
        if(!m) continue;
        char *rt=method_copyReturnType(m); BOOL voidRet=(rt&&rt[0]=='v'); if(rt) free(rt);
        if(!voidRet || method_getNumberOfArguments(m)!=5) { K2Log(@"readUpTo found on %@ but signature mismatch (skip)", NSStringFromClass(classes[i])); continue; }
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
    dispatch_once(&o,^{ d=[NSMutableDictionary dictionary]; });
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
    if(!K2B(@"blockUnsend", YES) && !K2B(@"recordReadUsers", YES)){ K2Log(@"op observer OFF, skip"); return; }
    int n=objc_getClassList(NULL,0); if(n<=0) return;
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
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
@interface UIView (K2)
- (void)k2_didMoveToWindow;
@end
@implementation UIView (K2)
- (void)k2_didMoveToWindow{
    [self k2_didMoveToWindow];
    if(K2SafeMode) return;
    NSString *cn=NSStringFromClass([self class]);
    // ChatInputBar: register the native send button (RUIN: sendButton ivar)
    if([cn containsString:@"ChatInputBar"]) K2RegisterSendButton(self);
    // Message context menu: attach GIF copy (RUIN: CalloutMenu integration)
    if([cn containsString:@"CalloutMenu"] || [cn containsString:@"MessageContextMenu"]) K2AttachGIFButton(self);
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

// ================= Tab filtering (UIKit) =================
@interface UIViewController (K2)
- (void)k2_viewDidAppear:(BOOL)a;
@end
@implementation UIViewController (K2)
- (void)k2_viewDidAppear:(BOOL)a{
    [self k2_viewDidAppear:a];
    if(K2SafeMode) return;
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
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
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
    Class *classes=malloc(sizeof(Class)*(unsigned)n); objc_getClassList(classes,n);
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

// ================= init =================
// v1.1.1 staging (crash isolation):
//  stage 0 (constructor): create the log folder/file and decide safe mode.
//     Nothing else runs inside the constructor — v1.1.0 installed global
//     swizzles there, before UIKit/app state was ready.
//  stage 1 (first DidBecomeActive = main UI reached): floating button +
//     infrastructure swizzles (skipped entirely in safe mode).
//  stage 2 (+2 s): per-feature hook installs, each individually @try-guarded
//     and reach-logged, so the log shows exactly how far startup got.
//  stage 3 (+15 s, and only if a root VC exists): clear the launch marker.
//     If the process dies before stage 3, the marker survives; 2 unstable
//     launches in a row put the next launch into safe mode (settings UI
//     only, all hooks OFF), and a stable safe-mode launch resets the count.
static void K2InstallInfra(void){
    K2Log(@"stage1: installing infrastructure swizzles");
    @try{ K2Swizzle([NSUserDefaults class], @selector(boolForKey:), @selector(k2_boolForKey:)); }@catch(__unused id e){ K2Log(@"stage1: boolForKey swizzle failed"); }
    @try{ K2Swizzle([UIViewController class], @selector(viewDidAppear:), @selector(k2_viewDidAppear:)); }@catch(__unused id e){ K2Log(@"stage1: viewDidAppear swizzle failed"); }
    @try{ K2Swizzle([UIView class], @selector(didMoveToWindow), @selector(k2_didMoveToWindow)); }@catch(__unused id e){ K2Log(@"stage1: didMoveToWindow swizzle failed"); }
    @try{ K2Swizzle([UILabel class], @selector(setText:), @selector(k2_setText:)); }@catch(__unused id e){ K2Log(@"stage1: setText swizzle failed"); }
    if(K2B(@"confirmSend", NO)){ @try{ K2Swizzle([UIControl class], @selector(sendAction:to:forEvent:), @selector(k2_sendAction:to:forEvent:)); }@catch(__unused id e){ K2Log(@"stage1: sendAction swizzle failed"); } }
    K2Log(@"stage1: infrastructure swizzles done");
}
static void K2InstallFeatureHooks(void){
    @try{ K2Log(@"stage2: installing hook: premium getters"); K2HookPremiumGetters(); }@catch(__unused id e){ K2Log(@"stage2: premium hook error"); }
    @try{ K2Log(@"stage2: installing hook: readUpTo gate"); K2HookReadUpTo(); }@catch(__unused id e){ K2Log(@"stage2: readUpTo hook error"); }
    @try{ K2Log(@"stage2: installing hook: read-hide pattern"); K2HookByPattern(@[@"markAsRead"], @[@"messaging",@"chat"], @"read-hide", @"hideReadReceipt"); }@catch(__unused id e){ K2Log(@"stage2: read hook error"); }
    @try{ K2Log(@"stage2: installing hook: operation observer"); K2HookOperationObserver(); }@catch(__unused id e){ K2Log(@"stage2: op observer error"); }
    @try{ K2Log(@"stage2: installing hook: unsend-block pattern"); K2HookByPattern(@[@"unsendMessage",@"destroyMessage"], @[@"messaging",@"operation",@"service"], @"unsend-block", @"blockUnsend"); }@catch(__unused id e){ K2Log(@"stage2: unsend hook error"); }
    @try{ K2Log(@"stage2: installing hook: secondary device"); K2HookSecondary(); }@catch(__unused id e){ K2Log(@"stage2: secondary hook error"); }
    @try{ K2Log(@"stage2: installing hook: age verification"); K2HookAge(); }@catch(__unused id e){ K2Log(@"stage2: age hook error"); }
    @try{ K2Log(@"stage2: installing hook: custom font"); K2InstallFont(); }@catch(__unused id e){ K2Log(@"stage2: font install error"); }
    @try{ K2Log(@"stage2: discovery log"); K2DiscoveryLog(); }@catch(__unused id e){ K2Log(@"stage2: discovery error"); }
    K2Log(@"stage2: deferred hooks done; hits: %@", K2HitSummary());
}
__attribute__((constructor)) static void K2Init(void){
    @autoreleasepool{
        // --- stage 0: files first, before any hook or swizzle ---
        K2BootstrapFiles();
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
        if(K2SafeMode) K2Log(@"SAFE MODE: all hooks will be skipped this launch (settings UI only). A stable launch resets this.");
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note){
            [[K2Helper shared] installButton];
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                K2Log(@"stage1: main UI reached (DidBecomeActive)");
                if(!K2SafeMode){
                    K2InstallInfra();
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
