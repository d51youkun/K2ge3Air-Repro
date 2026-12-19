# 変更履歴

## RUIN 0.5.4.10 (2026-12-19) — ログ書き出し追加

0.5.4.9実機報告「変わってない」（絵文字／編集／サブプロフィール／
痕跡なし取消の変化が見えない）の切り分け用に、スタブへログ書き出し
を追加。RUIN dylib無改変、ゲート自体は0.5.4.9から変更なし。

- スタブのゲートヒットをメモリ上で記録：YES/NOゲッターは
  セレクタ×クラス別、isSilentUnsend、boolForKey:/integerForKey:
  allowlistキーのヒット回数（integerは最終の元値→返却値も）。
  フック設置結果（スキャン回数、累計フック数、セレクタごとの
  フック先クラス）も記録。直近イベント（初回ヒット・設置・
  書き出し）のリングバッファ付き。ヒット記録はmutex＋辞書のみで
  ファイルI/O・NSUserDefaults・NSLogを踏まない。
- Documents/LINE-log-export.txt へ自動書き出し（起動+2秒/+10秒、
  以後30秒ごと、resign active / became active時）。内容：日時、
  スタブ版、ディスク上Info.plistの実バージョン（申告差し替えを
  迂回して読むので入っている版が証明できる）、端末/iOS、スタブ
  状態（LYP/サイレント取消/ログのキルスイッチ状態、フック設置
  有無、bool/integer総呼び出し数）、ゲートヒット全件（0回も明記）、
  直近イベント、RUIN*/Stub*のNSUserDefaults値（token/password/
  secret/auth等を含むキーは値マスク）、Documents再帰一覧
  （上限2000件、超過は明記）、小さいテキスト/ログ系ファイルの
  内容添付（1件64KB・合計512KB上限、秘密行マスク、sqlite等
  バイナリは一覧のみ）。
- シェイクで書き出し＋共有シート表示（UIWindow motionEnded:
  ラップ、元の実装を先に呼ぶ、iPad用ポップオーバーアンカー付き）。
- NSLog全捕捉は入れていない（不安定化回避）。記録はスタブの
  イベントのみ。
- キルスイッチ：StubLogExportDisabled=YES。
- IPA: LINE-RUIN-0.5.4.10-unsigned.ipa（184,846,123バイト、
  https://d.kuku.lu/r3tzvtexf、SHA256 3ff86909…f94）。Bundle ID
  純正 jp.naver.line、拡張8個も純正ID、内部バージョン0.5.4.10
  （プロセス内申告26.19.0）、RUIN無改変、注入2件、
  verify_ruin_ipa.py全項目OK。アプリソースも0.5.4.10へ差し替え、
  apps.json実取得確認済み。実機未確認。

## RUIN 0.5.4.9 (2026-12-19) — 絵文字／編集／サブプロフィール／痕跡なし取消のゲート追加

RUIN入りLINE（公式RUIN-0.5.4 dylib無改変＋SiriVocabularyStub）の
0.5.4.8→0.5.4.9。スタブのLYPゲート解放を拡張。追加したセレクタ／
キーは全てLINE 26.19.0バイナリのstringsで実在を裏取りした exact
allowlist のみ（substringマッチなし、boolForKey:/integerForKey:
ラッパーは自前状態をNSUserDefaultsで読まない）。

- **絵文字プレミアム**: 独立した isEmojiPremium 系ゲートは存在せず、
  絵文字はスタンププレミアムの一部（category.premiumsticker.
  emojicount 等）。hasActiveStickerPremiumSubscription /
  isStickersPremiumEnabled / hasValidPremiumSubscription /
  isUserProfilePremiumBenefitEnabled を追加。ダウンロード所有判定
  （MyPremiumStickers）はサーバー側で止まる可能性あり。
- **メッセージ編集**: isLabsMessageEditEnabled(+Settings)、
  RawPremiumMessageEditEnabledKey(+MarkEntry)、
  IsLabsMessageEditEnabledKey、PremiumFeatureEnabledKey を追加。
  時間制限キー MessageEditTimeLimitChatKey /
  MessageEditTimeLimitKeepMemoKey（＋MessageUnsendPremiumTimeLimitKey）
  は integerForKey: で max(元の値, 86400) を返す（単位が秒なら24h、
  ms等でも元の値を縮めない）。
- **サブプロフィール**: canUseSubProfile /
  isAllowedToManageSubProfiles / isSubProfileEnabled /
  isSubProfileEntryPointEnabled / isSubProfileGroupChatCreateEnabled /
  isSubProfileMenuVisible / isShowCreateSubProfileButton を追加。
  IsLYPSubProfileEnabledKey というフラグキーはバイナリに存在しない
  ため入れていない。作成自体はサーバー依存の可能性あり。
- **痕跡なし送信取消**: LineSilentlyUnsendMessageRequest と ObjC
  プロパティ isSilentUnsend（TB,N,GisSilentUnsend）、
  silentlyUnsendable、RawPremiumUnsendEnabledKey を確認。
  isSilentUnsend は専用IMPでYESを返し全ての送信取消で silent 経路を
  試みる（silentUnsendFellBackToNormalUnsend があり、サーバー拒否時は
  通常取消へフォールバックする想定）。相手側に痕跡が残らないかは
  サーバー挙動次第で未確認。専用キルスイッチ
  StubSilentUnsendDisabled=YES でこの機能だけ無効化できる。
- サブ端末モード無効化（iPadメインログイン保護）は維持。
- IPA: LINE-RUIN-0.5.4.9-unsigned.ipa（184,829,538バイト、
  https://d.kuku.lu/yewyyt7tm）。Bundle ID純正 jp.naver.line、
  拡張8個も純正ID、内部バージョン0.5.4.9（プロセス内申告は
  26.19.0）、RUIN dylib無改変（sha256一致）、注入はRUIN＋スタブの
  2件。検証は tools/verify_ruin_ipa.py で全項目OK。
- 洋平のアプリソース（appnext-mods-source）も0.5.4.9に差し替え、
  apps.json実取得で確認済み。
- 実機未確認（絵文字DL、編集、サブプロフィール作成、取消時の
  相手側表示）。

## v1.4.0 (2026-12-12) — LYP設定クラッシュループ修正 + 設定入口変更

実機報告「LYP系の設定を触ると次からクラッシュ」の修正。

- **真因**: `NSUserDefaults boolForKey:` の swizzle が内部で
  `K2LYPOn()` を呼び、保存済みの `K2_lypMaster` を swizzle 済み
  `boolForKey:` で読み直して無限再帰 (スタックオーバーフロー) していた。
  スイッチ未操作時はキーが無くデフォルト返却で `boolForKey:` を呼ばない
  ため起動でき、触って値が保存された次回起動から落ちる、という報告の
  再現条件と一致する。
- **修正**: 自前設定は `objectForKey:` 経由でのみ読む。LYPマスター状態は
  stage 0 / トグル時にキャッシュした素の BOOL を使う。`boolForKey:` は
  既知のプレミアムフラグキー完全一致リストにだけ YES を返し、自前
  `K2_` キーは除外、型チェックと再入ガード付き。swizzle は LYP ON の
  ときだけ導入。getter 差し替えは戻り値型が正確に BOOL のものだけに
  絞り、システム系/K2 クラスを除外。getter 差し替えとフラグ書き込みは
  別々のチェックポイント付きステップに分離し、ステップ実行中に落ちたら
  次回起動でそのステップだけ自動無効化 (LYP はマスターを OFF で永続化)
  して復旧できる。セーフモード判定は従来どおりコンストラクタで同期実行。
- **ARC 化**: `-fobjc-arc` を有効化し、手書き retain/release を除去。
- **設定入口**: LINE 設定画面を検出したら最下部に「LINE Mod」入口を置き、
  設置に成功した場合のみ緑の K2 フローティングアイコンを隠す。設置
  できない場合はアイコンが残る (探索型、ログ記録付き)。
- **Bundle ID**: ユーザー指定により正規の `jp.naver.line` に変更
  (末尾 2 なし、拡張 ID も正規のまま)。旧 line2 版とは別アプリ扱いで
  データは引き継がれない。ファイル共有 2 キーは従来どおり。
- 実機未確認。

## v1.3.0 (2026-12-11) — RUIN未移植機能の追加 (機能追加)

RUINにあって本実装に無かった機能を追加。設定検索以外はすべて既定OFF・
探索型で、機能ON時のみ遅延導入し、実行時にクラス/セレクタ/型を検証して
合致したものだけに触る。結果とヒット数は `LINEMod/k2ge3air.log` に記録。
実機未確認。

- **設定画面の検索**: 自前UI内で全カテゴリ横断検索 (常時有効)。
- **このメッセージまで既読**: 長押しメニューにボタンを追加。対象
  メッセージ/ルーム/受信側オブジェクトを実行時に検証できた場合のみ
  `readUpToMessage:inRoom:completion:` を明示タップで呼ぶ (既読抑制
  ゲートはその1回だけ通過)。検証できなければ何も呼ばずログに残す。
- **プロフィール画像の保存**: プロフィール/画像ビューア画面で最大の
  画像ビューに保存ボタンを追加し、写真ライブラリへ保存。
- **Flex JSONコピー (開発者向け)**: 長押しメニューから、表示中の
  FlexメッセージのJSONペイロードを検証できた場合のみコピー。
- **入力欄の拡張は最大3行まで**: ChatInputBar配下のUITextViewに
  高さ上限 (優先度999) を付ける。
- **新着メッセージのローカル通知**: 受信オペレーション観測で本文・
  送信者MID・メッセージIDが揃ったものだけ、汎用文面で通知
  (本文は通知にもログにも出さない)。重複排除+5秒レート制限、
  自分送信マーカーがあるものは除外。アプリ起動中のみ。
- **季節・トークエフェクトは調査ログのみ**: 期間制限解除は
  `getChatEffectMetaList` のThriftリクエスト文脈捕捉が前提で未確定の
  ため実装せず、ChatEffect系クラス/セレクタのdiscoveryログを
  既定OFFトグルで追加 (docs/RUIN.md §5)。
- パッケージ仕様は不変 (Bundle ID jp.naver.line2、ファイル共有2キー)。

## v1.2.1 (2026-12-10) — クラッシュ真因の修正 + 切り分け計装 (パッチ)

2026-12-09 の実機クラッシュログ (.ips 5件) は全て自前コードの
`K2HitSummary` が起点だった (doesNotRecognizeSelector で SIGABRT 4件、
objc_msgSend の EXC_BAD_ACCESS 1件。呼び出し元は設定画面 viewDidLoad と
初期化ブロック)。2026-12-10 の v1.2.0「ログイン画面直後に落ちる」も
初期化経路から同じ関数を呼ぶため同一真因の可能性が高い。

- **真因**: 本ソースは ARC 無効でビルドされるのに、
  `K2Hits()` / `K2LogDir()` / `K2OrigIMPs()` / `K2SendButtons()` が
  autorelease されたオブジェクトを retain なしで static に保持していた。
  autorelease プールが解放されるとダングリングポインタになり、
  解放済み/再利用されたメモリへのメッセージ送信が
  doesNotRecognizeSelector 例外や不正アクセスになっていた。
- **修正**: 上記4か所を +1 所有 (alloc/init・copy・retain) に変更。
  操作確認の保留参照 (target/引数) と捕捉した CoreData コンテキストも
  retain/release で所有を明確化。`K2Hit` / `K2HitSummary` は型チェック
  (isKindOfClass) と全体の @try/@catch で「絶対に落とさない」形にした。
- **計装**: stage2 のフック導入を 0.25 秒間隔に分散し、各フックの直前に
  フック名を `Documents/LINEMod/last_hook.txt` へ同期書き込み
  (fflush+fsync、全完了で `ALL_DONE`)。次回起動時に前回のチェック
  ポイントをログへ記録する。セーフモード起動時は `SAFE_MODE` を
  記録するので、そこで落ちればフック無関係と切り分けられる。
  セーフモードの可視化は設定画面フッターとログに既存。
- 機能・設定・Bundle ID (jp.naver.line2)・ファイル共有キーは v1.2.0
  のまま。実機未確認。

## v1.2.0 (2026-12-10) — RUIN 0.5.23/0.5.4 解析の反映 (機能追加)

RUIN 公式リリース (tqmane/ruin-release) の最新版 0.5.4 の解析
(docs/RUIN.md 追記分) を反映。いずれも 26.19.0 バイナリの strings で
セレクタ/クラス名の実在を照合した上で、実行時にもクラス名フィルタと
型エンコーディング検証を通ったものだけにフックする。実機未確認。

- **操作確認アラート (通話/カメラ/切断)**: RUIN 方式の汎用保留レコード
  (元の呼び出しを保存し、UIAlertController 承認後に元セレクタを再
  ディスパッチ) で実装。対象は通話開始 (didTapStartFreeCall: /
  didTapStartVideoCall: / startAudioCall: / startVideoCall:)、カメラ
  (turnOnCamera:、OFF 時は確認しない)、切断 (disconnect: /
  disconnect:forEvent:)。クラス名に call/voip/ncx を含むものだけに限定。
  NCXGroupCall の close: は RUIN 自身も未フックのため触らない。
  設定トグルは通話/カメラ/切断で分離 (既定 OFF)。静的根拠 B。
- **着せ替えマイテーマ登録 (実験的)**: 純正テーマ管理画面の表示時に
  CoreData コンテキストを捕捉し、「Theme 2」スキーマの
  OwnedThemeProduct へ書き込み (productID / productAvailability /
  installedTime、同一 productID はスキップ、スキーマ不一致なら中止)。
  テーマ画面に「ダウンロード済みをマイテーマに登録」導線を追加。
  **自動適用は実装しない** (RUIN 最新版でも未成立)。適用は純正の
  マイテーマ画面から。didApplyPackage:/didFailToApplyPackage: は
  観測のみ追加。静的根拠 B。
- **ミュート送信**: ネイティブ長押しメニューのゲート
  isMuteSupported (SendButtonLongPress 系) を ABI 検証付きで解放し、
  RawPremiumMuteMessageEnabledKey 等のフラグも併用。チャット画面では
  キーパス (chatViewModel.sendButtonLongPressViewModel) を実行時
  プローブして結果をログに残す。静的根拠 B。
- **サブ端末ログイン切替**: isSecondaryDevice の回答を設定
  (secondaryMode) 連動に変更し、ログイン画面
  (SecondaryLoginViewController) に切替ボタンを注入。純正のモード
  ボタン (showPrimaryDeviceLoginButtonPressed /
  showQRCodeLoginButtonPressed) は観測のみ。切替は再起動後に適用。
  静的根拠 B。
- **季節・トークエフェクト期間制限解除は見送り**: getChatEffectMetaList
  自体は 26.19.0 に実在するが、RUIN 方式は既読トラッキングで捕捉した
  Thrift リクエスト文脈が前提で、安全に捕捉する手段が未確定。
  v1.2.0 では ChatEffect 系クラスの discovery ログ出力のみ追加。
- パッケージ仕様は v1.1.2 から不変 (Bundle ID jp.naver.line2、
  ファイル共有 2 キー)。

## v1.1.2 (2026-12-10) — 複数インストール対応 (App ID 変更)

E-Sign でのインストール失敗 (純正 LINE と同一 ID が原因の可能性) を受け、
ユーザーの新ルール「改造 IPA は App ID の末尾に 2 を付ける」を適用。
dylib 本体は v1.1.1 と同一で、変更はパッケージ側のみ。実機未確認。

- 本体 Bundle ID: `jp.naver.line` → `jp.naver.line2`
  (純正 LINE と並べてインストール可能。データは純正とは別になる)
- 拡張機能 (appex 7 個) の ID も接頭辞を `jp.naver.line2` に統一。
  本体 ID を参照するキー (WKCompanionAppBundleIdentifier 等、
  NSExtension 配下を含む) も同規則で追随
- アプリグループ ID (group.*) とキーチェーン関連の値は変更していない
  (本体/拡張間の不整合を避けるため。署名ツール側の扱いに委ねる)
- 実装: `tools/patch_plist.py` を拡張し注入工程に恒常組み込み。
  `tools/verify_ipa.py` に ID チェック (本体 = jp.naver.line2、
  全 appex が同接頭辞で旧 ID 残り 0 個) を追加し恒常化

## v1.1.1 (2026-12-09) — 実機報告を受けたバグ修正

iPad Pro M5 実機 (v1.1.0) の報告: (1) アプリが落ちる、(2) 設定画面を
スクロールすると行が二重・オフセットして重なる、(3) ログ回収用フォルダが
端末で確認できない。静的解析だけでは (1) の真因は確定できていない
(候補と対策は下記)。実機未確認。

### (2) 設定画面の表示崩れ — 原因の見立てと修正
v1.1.0 は dequeue したセルをその場で設定していたが、switch 行で
`accessoryType` を None に戻しておらず、開示行→switch 行 (および逆) の
再利用で accessory 状態が残る作りだった。加えて行高は固定前提だった。
修正: 専用セル `K2Cell` を新設し、`prepareForReuse` で text/detail/
accessoryView/accessoryType/selectionStyle を全てクリア。設定側も全分岐で
全プロパティを明示設定。テーブルにクラス登録＋自動行高 (estimated 56) を
導入し、背景色を不透明に固定。設定シートの二重表示ガードも強化した。

### (3) フォルダが作れない/見えない — 確定原因と修正
確定原因 (ぷにぷに側でも同症状を実測し解決済み): 注入工程が Info.plist を
一切編集しておらず `UIFileSharingEnabled` が無いため、「ファイル」App に
アプリのフォルダ自体が表示されなかった。dylib 側のフォルダ生成の有無以前に
回収経路が存在しなかった、が真因。
修正: (a) コンストラクタ冒頭 (フックより前) で `Documents/LINEMod/` を作成し
起動ログ `k2ge3air.log` と README.txt を即時作成。状態ファイル等も
`LINEMod/state/` に集約。(b) 注入工程で Info.plist に
`UIFileSharingEnabled=true` / `LSSupportsOpeningDocumentsInPlace=true` を
追加 (`tools/patch_plist.py`)。verify でも必須項目として検査する。

### (1) クラッシュ — 切り分け可能な形に再構成
真因は静的に確定していない。v1.1.0 はコンストラクタ内で全 swizzle を
入れており、起動直後の不安定な状態で大きな処理 (全クラス走査等) が
走っていた。v1.1.1 では段階化した:
- stage 0 (コンストラクタ): フォルダ/ログ作成とセーフモード判定のみ
- stage 1 (初回アクティブ化=メインUI到達): ボタン設置＋基盤 swizzle
- stage 2 (+2 秒): 機能フックを個別に @try ガード＋到達ログ付きで順次導入
- stage 3 (+15 秒 かつ ルートVC存在): 起動マーカー解除
マーカーが残った起動が 2 回続くと次回はセーフモード (フック全OFF・
設定UIのみ) で起動し、安定すれば自動で通常に戻る。ログには stage の
到達点と各フックの成否・ヒット数が残るため、次回は
`LINEMod/k2ge3air.log` の最終到達点で落点を特定できる。
あわせてクラッシュレポート (設定 → プライバシーとセキュリティ → 解析と
改善 → 解析データ の `LINE-日時.ips`) があれば真因を直接特定できる。

## v1.1.0 (2026-12-09)
RUIN 0.5.16 の方式解析を反映 (docs/RUIN.md)。C→B へ: 既読ユーザー表示、
着せ替えDL、おすすめ欄/音声ボタン削除、送信確認、GIFコピー、MID系。
セーフモード (簡易版) と遅延インストール、ヒット数ログを導入。

## v1.0.0 (2026-12-07)
初版。LINE 26.19.0 バイナリ解析ベースの再実装 (docs/ANALYSIS.md)。
