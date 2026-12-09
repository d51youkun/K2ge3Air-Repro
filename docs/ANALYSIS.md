# LINE 26.19.0 バイナリ解析レポート (K2ge3Air-Repro)

対象: 復号済み LINE 26.19.0 IPA (armconverter 経由で取得)
- Bundle ID: `jp.naver.line` / 実行ファイル: `LINE` / Version 26.19.0 (Build 2026.1123.1648)
- MinimumOSVersion: 18.0 / UIDeviceFamily: [1,2]
- 実行ファイル: Mach-O 64-bit arm64 単体, 236MB, load commands 176個, ヘッダ余白 14,392 バイト (注入に十分)
- Frameworks: AMPKit, Apollo, ElsaAssets, GoogleInteractiveMediaAds, LCNotice, LineExtensionSupport, LineUtilLDSColor, WebRTC 等
- 解析方法: `strings` 全量抽出 (27MB) からのキーワード照合。以下は全て実在を確認した文字列が根拠。

## 証拠付きフック候補

### 既読 / 送信取消
- `MarkAsReadChatProtocol`, `ChatMarkAsReadController`, `markAsRead:messageID:chatMID:completion:` 系, Square向け `LineSquareMarkAsReadRequest`, `notifiedMarkAsRead`
- 手動既読 (ManualReadReceipts) 一式: `ManualReadReceiptsState`, `isManualReadReceiptsActive`, `IsLabsManualReadReceiptsEnabledKey` — 26.x では既読制御が Labs/手動既読機構に寄っている
- 取消: `MessageUnsendUseCase`, `unsendMessage`, `MessageUnsendAgreement*`, Square向け `DestroyMessage` / `notifiedDestroyMessage` / `SquareNotifiedDestroyMessageSyncOperation`
- 注意: 中核は Swift 実装で ObjC セレクタとして直接叩けるメソッドは限定的。再現版は ObjC 側に露出している同名パターンを動的探索してフックするヒューリスティック方式を採用し、全ヒット/ミスを `Documents/k2ge3air.log` に記録する。

### LYPプレミアム会員判定 (中核の証拠)
ObjC プロパティ属性 (`TB,N,Gis...`) と文字列として以下を実在確認:
- BOOL getter 名: `isPremium`, `isPremiumUser`, `isPremiumActive`, `isPremiumAvailable`, `isPremiumEnabled`, `isPremiumFeatureEnabled`, `isPremiumBenefitEligible`, `isPremiumBackupEnabled`, `isPremiumBackupActive`, `isPremiumBackupBenefitIncluded`, `isPremiumBackupESCEnabled`, `isPremiumAlbumFeatureEnabled`, `isPremiumMuteMessage`, `isPremiumMuteMessageEnabled`, `isPremiumBlockEnabled`, `isPremiumBlockFeatureEnabled`, `isPremiumFontEligible`, `isPremiumFontEnabled`, `isPremiumSupported`, `isLYPPremiumSubscribed`, `isLYPMembershipActive`, `isLYPPremiumFeatureEnabled`, `isLYPSubProfileEnabled`, `isLYPPremiumAppIconEnabled`, `isLYPAgreementEnabled`, `supportsPremiumUnsend`, `supportsMessageEdit`, `isMuteMessageAvailable`, `isSilentMessageAvailable`, `isSilentMessageEnabled`, `isValidPremiumUser`
- 否定形 (NO に寄せる): `isPremiumBadgeHidden`, `isPremiumStatusExpired`, `isPremiumSubscriptionCancelled`, `isPremiumBlocked`
- 機能フラグキー: `IsPremiumUnsendEnabledKey`, `IsPremiumMuteMessageEnabledKey`, `IsPremiumMessageEditEnabledKey`, `IsPremiumMessageEditMarkEntryEnabledKey`, `IsPremiumBackupEnabledKey`, `IsPremiumMessageSchedulingEnabledKey`, `IsLYPPremiumAppIconEnabledKey`, `IsLYPAgreementEnabledKey`, `IsLYPLiteEnjoyEntryEnabledKey`
- 関連モジュール: `LinePremiumSubscription` (`LYPPremiumServiceProtocol`, `LYPPremiumRepositoryProtocol`), `LinePremiumFont`, `LineMultiProfile`, `LineScrollPreview` (`ScrollPreviewService`, `scrollPreviewPolicy`), `LineAlbum` (`AlbumPremium*`, `isAlbumPremiumEnabled`), `LineAppIcon`, `NCXVoIP` (着信音), `MuteMessage*`, `MessageEdit*` (`LineEditMessageRequest`)
- 再現版の実装: (1) 上記 getter 名と完全一致し BOOL を返す引数なしメソッドを全クラスから動的探索して YES/NO に差し替え、(2) フラグキーを NSUserDefaults に YES で事前設定、(3) `-[NSUserDefaults boolForKey:]` を swizzle し Premium/LYP を含むキー (Disabled/Hidden/Expired を除く) は YES を返す一元フック。将来のプレミアム機能も (3) で自動的に拾う設計。

### その他
- iPad/サブ端末: `isSecondaryDevice`, `ipadLogin`, `ipadLoginButton*`, `QRCode.secondarydeviceLogin` を実在確認
- 着せ替え: `LineThemePackageDownloader`, `ThemeDownloadObserver`, `themeManagerDidApplyPackage`, `LineShopThemeDownloadScheme` を実在確認 (中核は Swift)
- 広告: `LineAdvertiseSDK2` / `LAD*` クラス群, `AdvertiseServiceProvidable` を実在確認
- 表示名: `displayName`, `customName` (CoreData述語), `DisplayNameViewController` を実在確認
- mid: `mid` プロパティ, `getMid` 系を実在確認

## テストマトリクス (全項目を最低1回試行済み)

分類: A=証拠ありで実装 / B=ヒューリスティック実装 (ログ付き) / C=試したがこの版では成立せず (理由明記)。全項目「実機確認待ち」(ユーザーの iPad Pro M5 での確認が必要)。

| 項目 | 結果 | 根拠・備考 |
|---|---|---|
| 設定UI (日本語・LINE内提示) | A | 独自VC+フローティングボタン。LINE内部に依存しない |
| タブ管理 | A | UITabBarController (UIKit) を swizzle。5タブ時のみフィルタ |
| LYP一元フック (会員判定) | A | 上記 getter/フラグキーの実在が根拠。適用件数をログ記録 |
| LYP スタンプ/絵文字/着せかえ使い放題 | B | クライアント判定は解放。ダウンロード可否はサーバー検証の可能性大 |
| LYP アルバム動画/原画 | B | `isAlbumPremiumEnabled` 等。アップロードはサーバー検証の可能性大 |
| LYP プレミアムバックアップ | B | `isPremiumBackup*` 群を解放。有効化後の実バックアップはサーバー依存 |
| LYP 痕跡なし取消 | B | `supportsPremiumUnsend`, `IsPremiumUnsendEnabledKey` を解放 |
| LYP メッセージ編集 | B | `supportsMessageEdit`, `IsPremiumMessageEditEnabledKey` を解放。送信自体はサーバー処理 |
| LYP スクロールプレビュー | B | LineScrollPreview モジュール実在。判定はクライアント寄りと推定 |
| LYP ミュートメッセージ | B | `isMuteMessageAvailable`, `IsPremiumMuteMessageEnabledKey` を解放 |
| LYP サブプロフィール | B | `isLYPSubProfileEnabled`, LineMultiProfile 実在。作成はサーバー依存の可能性 |
| LYP 限定フォント | B | LinePremiumFont 実在。フォントDLはサーバー依存の可能性 |
| LYP 着信音・呼出音 | B | NCXVoIP 実在。判定フック経由 |
| LYP アプリアイコン | B | `IsLYPPremiumAppIconEnabledKey`, LineAppIcon 実在 |
| LYP 将来機能 (プレミアムブロック等) | B | `isPremiumBlock*` を解放済み + UserDefaults一元フックで自動追随 |
| 既読を隠す | B | markAsRead系パターンを動的フック。26.x中核はSwiftのため完全遮断は未保証 |
| 既読ユーザー表示 | C | 記録基盤は実装したが、26.xの既読イベント取得点がSwift内部でObjCから確実に拾えず、表示UIまで成立せず。理由: 既読イベントの ObjC 露出なし |
| 送信取消の無効化 | B | unsendMessage/destroyMessage パターンを動的フック (引数・戻り値型を検証してから差替) |
| iPad版ログイン | B | `isSecondaryDevice` getter を設定ON時のみ YES 化。ログイン成否はサーバー応答依存 |
| 着せ替え管理/ランダム適用 | C | テーマDL/適用の中核が Swift (LineShopProduct) で ObjC フック点がなく、ダウンロード自体もサーバー処理のため v1.0.0 では成立せず。discovery ログで候補を実機収集する仕組みは入れた |
| 広告削除 | B | LAD/Advertise 系 View を didMoveToWindow で非表示化 |
| ホームおすすめ欄削除 | C | 該当Viewのクラス名が特定できず (候補が汎用的すぎる)。誤爆回避のため未実装、discovery対象 |
| 音声入力ボタン削除 | C | ボタンのクラス/セレクタが特定できず。誤爆回避のため未実装 |
| 表示名変更 | B | 上書き辞書 (K2_nameOverrides) + UILabel setText: フックを実装。設定UIからの編集画面は未提供 (defaults直書き用) |
| 操作確認 (送信/通話/カメラ/切断) | C | 汎用送信パイプラインへの非同期確認挿入はクラッシュ/二重送信リスクが高く、専用フック点も特定できないため見送り。discovery ログ対象 |
| スタンプgifコピー | C | スタンプ長押しメニューの実装点が特定できず。discovery ログ対象 |
| Markdown有効化 | B | UILabel setText: で **太字** を解釈する簡易実装 (設定ON時) |
| midコピー / mid検索 | C | mid自体は実在確認したが、プロフィール画面へのメニュー追加点が特定できず。discovery ログ対象 |
| 注入IPA生成・検証 | A | ローカルで注入実証済み (load command追加を確認)。CIで dylib ビルド+注入+展開検証まで自動化 |

## 正直な注意
- LYP のサーバー検証が絡む機能 (スタンプ/着せかえDL、バックアップ、アルバムアップロード等) は「クライアント側は全て解放済み。サーバーが拒否する場合は実機ログで判明する」もので、動くと断言しない。
- 全機能とも実機 (iPad Pro M5) 未確認。

---

# v1.1.0 追記 (RUIN 0.5.16 の方式解析を反映)

詳細は [docs/RUIN.md](RUIN.md)。要点:
- RUIN 0.5.16 (LINE非公式mod) の静的解析から、フック対象のクラス名・
  セレクタ名・設定キー・URL生成方式を機能別に特定し、26.19.0 バイナリの
  strings 全量と照合した結果、主要な対象は**全て 26.19.0 に実在**した。
- RUIN 自身の検証済みビルド一覧に 26.x 世代 (〜2026.1103.1841) が含まれ、
  対象世代が一致することも確認した。ただし ObjC から実行時に叩けるかは
  別問題のため、v1.1.0 でも実行時検証+ログ方式を維持する。
- 注入Tweakの作法として追加: 機能ON時のみ遅延インストール、
  フック適用結果とヒット数のログ記録、繰り返し不安定起動時の
  セーフモード (フック全OFFで起動、起動が12秒安定したら自動解除カウント)。

## v1.1.0 テストマトリクス (変更分のみ)

| 項目 | v1.0.0 | v1.1.0 | 根拠・備考 |
|---|---|---|---|
| 既読を隠す | B | B (強化) | RUINの中核セレクタ `readUpToMessage:inRoom:completion:` (両バイナリで実在) を型検証付きで直接遮断する経路を追加 |
| 既読ユーザー表示 | C | B | RUIN方式の記録基盤 (type55: param2=reader MID, param3=messageID) を FetchOperation 系メソッドのラップ+KVC抽出で実装。記録ストアと表示UI (設定内) を実装。Swift内部で完結する経路は観測できない場合がある |
| 送信取消の無効化 | B | B (強化) | destroy オペレーション (type 64/65) を観測ラップで検出してスキップする経路を追加。従来のパターン遮断も併用 |
| 着せ替え管理 | C | B | RUIN方式の theme.zip URL生成 (shop.line-scdn.net) でダウンロードまで実装。マイテーマ登録は CoreData (OwnedThemeProduct) への書き込みが必要でABI未検証のため未実施。ランダム適用は RUIN 自身も未実施 (DynamicThemeApplier のABI未検証) |
| ホームおすすめ欄削除 | C | B | RUINが参照する実在クラス (ContentRecommendationView, RecommendAddFriendPanelView 等) を非表示化 |
| 音声入力ボタン削除 | C | B | ChatInputBar 内の Voice 系コントロールを限定して非表示化 (誤爆回避のためクラス/識別子+親階層で判定) |
| 操作確認 (送信) | C | B | RUIN方式: ChatInputBar の `sendButton` ivar で送信ボタンを特定し、UIControl の送信アクションで確認ダイアログを挟む。人数しきい値 (RUINConfirmSendMinimumGroupMemberCount 相当) も実装 |
| 操作確認 (通話/カメラ/切断) | C | C のまま | RUIN は開始ボタンの sender 意味論を検証できた導線のみフックし、NCXGroupCall の close: は未検証として避けている。ObjC から対象ボタンを安全に特定できず見送り |
| スタンプgifコピー | C | B | RUIN方式: メニュー (CalloutMenu系) にボタンを追加し、表示中セルの ChatAnimationStickerMessageViewModel.sourceFileURLs から元ファイルを取得、ImageIOでGIF再エンコードして `com.compuserve.gif` でコピー |
| midコピー | C | B | RUIN方式: 表示中 ChatViewController の chat.mid を KVC で取得してコピー |
| mid検索 | C | B | RUIN方式: `line://nv/profilePopup/mid=<mid>` (26.19.0に導線実在) を開く。入力検証 (u+32桁hex) つき |
| 年齢確認スキップ | (新規) | B | RUIN対象 `ageVerificationIsNecessary` (NLAgeVerificationManager、26.19.0に実在) をNO化。デフォルトOFF |
| カスタムフォント | (新規) | B | RUIN方式: OTF/TTFをCoreText登録し UIFont ファクトリを差し替え。デフォルトOFF、ファイル選択UIつき |
| サイレントメッセージ | B (LYP内) | B (強化) | RUIN確認: LabsSilentMessageEnabledKey + chat.silentmessage のネイティブ導線を使う方式のため、ラボフラグ設定を明示 |
| セーフモード/ヒット数ログ | (新規) | A | LINE内部に依存しない自前実装 |
