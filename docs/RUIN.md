# RUIN 0.5.16 解析と LINE 26.19.0 照合 (v1.1.0)

対象資料: AUTOCAT配布の LINE_非公式mod.deb = RUIN 0.5.16 rootless
(com.tqmane.ruin, tqmane作, iOS18+, Filter = jp.naver.line)。
方式の再実装のみを行い、バイナリの複写はしていない。

## RUIN の構造 (dylib strings / ObjC メタデータ / Swift 型名から抽出)

RUIN は Swift 製 (モジュール RUINRuntime) で、自前クラス群を持つ:
RUINAutomaticReadGateState, RUINReadersSheetController, RUINHistoryStore,
RUINUnsendMarkerRecord, RUINThemeInstallOperation, RUINNativeThemeImportJob,
RUINThemeStoreFetch, RUINThemeAssetTransfer, RUINNativeThemeRegistrationInstaller,
RUINThemeStoreWebBridge, RUINMIDLookupController, RUINRetainedMediaStore,
RUINConfirmationPending, RUINLocalFontViewController, RUINLoginGestureDelegate 等。

設定キーは NSUserDefaults の `RUIN*` プレフィックス (RUINReadControlEnabled,
RUINKeepUnsentMessages, RUINCopyMIDEnabled, RUINCopyStickerGIFEnabled,
RUINSearchMIDEnabled, RUINSecondaryLoginEnabled, RUINLocalLYPEnabled,
RUINMessageMarkdownEnabled, RUINBypassAgeVerificationEnabled,
RUINInterfaceHideAds / HideRecommendations / HideVoiceInput / Hide*Tab,
RUINConfirmSendEnabled + RUINConfirmSendMinimumGroupMemberCount,
RUINConfirmCallEnabled / CameraOn / Disconnect, RUINMarkReadOnReply,
RUINLocalNames (表示名), RUINLocalFontSelection 等)。

### 機能別の方式

- **既読抑制**: 中核は ObjC セレクタ `readUpToMessage:inRoom:completion:` の
  ゲート (AutomaticReadGate)。例外チャット (通常送信する相手) を
  RUINReadExceptions で管理し、返信時既読 (RUINMarkReadOnReply) も切替。
  開いたチャットの未読バッジだけ端末内で消す処理も併設。
- **既読ユーザー表示**: 2 系統で記録する。
  (a) 受信オペレーションの観測: LineOperation type 55 = read-up-to
      (param1=テーブル, param2=reader MID, param3=既読到達 MESSAGEID) を
      RUIN/history.sqlite の events / observed_ranges に記録。
  (b) サーバー取得: `getMessageReadRange` (Thrift モデル
      LineTMessageReadRange / LineTMessageReadRangeEntry) を
      RUINReadRangeFetch で取得し read_ranges に保存。
  表示は RUINReadersSheetController (名前+既読時刻)。
- **送信取消の保持**: FetchOperationService をフックし、サーバー
  destroy オペレーション (現行パーサ: type 64=自分, 65=他人;
  param1=chat, param2=messageID, param3=1 で silent) に対して
  「元の fetch を 1 回だけ実行し、destroy 対象の検索結果だけ空を返す」
  ことでローカル削除/墓石化の前に止める。加えてメッセージ受信時に
  snapshots テーブル (body/sender/ts) へ控えを取り、取消時に
  unsent=1 を立てて [取消済] 相当のバッジ (media.unsent_badge) を出す。
  メディアは削除処理の前に独立アーカイブへコピー (RUINRetainedMedia)。
  別系統として、メッセージのメタデータキー UNSENT を除去して通常表示に
  寄せる処理も持つ (SILENTLY_UNSENT は対象外)。
- **着せ替えDL**: URL を組み立てて theme.zip を直接取得する:
  `https://shop.line-scdn.net/themeshop/v1/products/{id[0:2]}/{id[2:2]}/{id[4:2]}/{id}/{latestVersion}/IOS/theme.zip`
  (productID は UUID 形式)。ストアページは
  `https://store.line.me/themeshop/product/<id>/ja`、
  ショップ導線は `line://shop/theme`, `line://shop/theme/detail?id=<id>`,
  テーマ設定は `line://nv/themeSettingsMenu`。
  マイテーマへの登録は LINE の CoreData (OwnedThemeProduct /
  OwnedThemeProduct.sqlite, Theme.momd のエンティティ) へ
  レコードを書く方式。価格表示ゲートは LineShopProductDetail の
  `priceTier` に対する表示ゲートを別途設置と明記されている。
  ランダム適用は DynamicThemeApplier の ObjC ABI が未検証のため
  RUIN 自身も「設定は記録するが適用はしない」と正直に制限している。
- **MIDコピー**: 表示中チャットの `ChatViewController.chat` から
  `Chat.mid` を取得 (RUIN は chat:<mid> 形式でも保持)。
- **MID検索**: `line://nv/profilePopup/mid=<mid>` を LINE に開かせる方式
  (nativeMIDSearch)。入力検証は u + 32 桁 hex。
- **スタンプGIFコピー**: アニメーションスタンプのセル
  (ChatAnimationStickerMessageCell) と ViewModel
  (ChatAnimationStickerMessageViewModel) を厳密に特定し、
  `sourceFileURLs.animation` のローカルファイルから ImageIO で
  GIF を再エンコードして `com.compuserve.gif` でクリップボードへ。
  検証 (フレーム数/タイミング/ループ) を通らない場合は失敗扱い。
- **操作確認**: 送信は ChatInputBar の `sendButton` ivar で送信ボタンを
  特定し UIControl の送信アクションを観測する方式 (RUIN 自身の診断文:
  composerSendButtonIdentity)。通話は開始ボタンの sender 意味論を
  検証できた導線のみ (プロフィール通話ボタン/グループ通話開始)。
  NCXGroupCall の close: は意味論未検証としてフックしていない。
- **サイレントメッセージ**: Labs の `LabsSilentMessageEnabledKey` と
  汎用設定サービス `chat.silentmessage` の読み取りを有効化し、
  送信ボタン長押し (SendButtonLongPressMenuPolicy /
  muteMessageAvailabilityPolicy) のネイティブ導線を使う。
- **年齢確認スキップ**: NLAgeVerificationManager の
  `ageVerificationIsNecessary` を対象にする。
- **カスタムフォント**: OTF/TTF を CoreText に登録し、LINE の
  システムテキストフォント生成を差し替える (RUINLocalFontSelection)。
- **iPad (セカンダリ) ログイン**: ログイン画面の「ログイン」ボタン
  長押しジェスチャで切替 (RUINLoginGestureDelegate)、
  RUINSecondaryLoginEnabled を永続化し次回起動から適用。
  導線は SecondaryLoginViewController (QR 承認)。
- **広告/おすすめ/タブ**: 対象 View クラスを直接参照している:
  LADHomeBannerContainer (ホームバナー広告), ContentRecommendationView,
  RecommendAddFriendPanelView, FriendRecommendationTableViewCell,
  LineAdFeatureSupport の Ad*View 群, RootTabBarController /
  StyledTabBarController (タブ)。タブは Apps/News/Call/Shopping/
  VOOM/Wallet/Settings を個別に隠せる。
- **互換性**: RUIN 内部に検証済みビルド一覧があり、少なくとも
  2025.926.1805 / 2026.1006.1718 / 2026.1103.1841 (26.16.0 / 26.17.0 表記)
  を含む。= RUIN 0.5.16 は LINE 26.x 世代向けに作られている。
  ただし各フックは実行時に ABI を検証し、合わない機能は無効化する設計。

## LINE 26.19.0 (Build 2026.1123.1648) との照合結果

RUIN が参照する LINE 側シンボル 114 件のうち主要なものを
26.19.0 バイナリの strings 全量と照合し、以下は全て実在を確認した:

| RUINのフック対象 | 26.19.0 | 根拠 |
|---|---|---|
| FetchOperationService (_TtC4LINE21...) | ○ | strings 18件 |
| LineOperation / destroy 系 (notifiedDestroyMessage 等) | ○ | DestroyMessage 33件 |
| readUpToMessage:inRoom:completion: | ○ | セレクタ文字列 1件 |
| getMessageReadRange / LineTMessageReadRange(Entry) | ○ | 2件 / 8件 |
| ChatMarkAsReadController | ○ | 4件 |
| LabsSilentMessageEnabledKey / chat.silentmessage | ○ | 4件 / 1件 |
| NLAgeVerificationManager / ageVerificationIsNecessary | ○ | 1件 / 1件 |
| LineThemePackageDownloader | ○ | 4件 |
| ManagedOwnedThemeProduct / OwnedThemeProduct | ○ | 6件 / 9件 |
| DynamicThemeApplier | ○ | 2件 (ただし ObjC ABI は RUIN も未検証) |
| ChatAnimationStickerMessageViewModel / sourceFileURLs | ○ | 5件 / 3件 |
| SecondaryLoginViewController | ○ | 3件 |
| priceTier (LineShopProductDetail) | ○ | 14件 |
| RootTabBarController | ○ | 6件 |
| LADHomeBannerContainer | ○ | 10件 |
| ContentRecommendationView / RecommendAddFriendPanelView | ○ | 11件 / 12件 |
| MessageMenuController / CalloutMenuView | ○ | 5件 / 7件 |
| sendButtonLongPressViewModel | ○ | 2件 |
| StylesheetManager | ○ | 21件 |
| line://nv/profilePopup/mid (MID検索導線) | ○ | profilePopup 31件 |
| line://nv/themeSettingsMenu, line://shop/theme | ○ | RUIN 側導線と同世代 |
| UNSENT / SILENTLY_UNSENT メタデータキー | ○ | 10件 / 5件 |
| isSecondaryDevice | ○ | 7件 |

注意: strings の実在は「その名前がバイナリに含まれる」ことの証拠であり、
ObjC メソッドとして実行時に叩けるかは別問題 (中核は Swift)。
v1.1.0 では RUIN と同様に、実行時にクラス/セレクタの存在と型を検証し、
合致したものだけにフックを掛け、全てを k2ge3air.log に記録する。

---

# RUIN 0.5.x 最新版の追加解析 (0.5.23 / 0.5.4)

対象資料: tqmane/ruin-release の公式 Release から取得した
`RUIN-0.5.4-LiveContainer.dylib` (6,927,456 bytes) と
`RUIN-0.5.4-jailed.deb` (4,666,060 bytes)。
SHA256SUMS と実ファイルのハッシュ一致を確認済み。
保存先: ~/workspace/cheat-dev-resources/files/ (RUIN-0.5.4-* / RUIN-0.5.23-*)。
方式の解析のみで、バイナリの複写はしていない。

## バージョン系統の判断: 最新は v0.5.4

タグ v0.5.23 (2026-11-28 公開) と v0.5.4 (2026-12-04 公開) が併存するが、
以下により **v0.5.4 を最新系統**と判断した:

- GitHub の `/releases/latest` は v0.5.4 へリダイレクトする (GitHub 自身の最新判定)。
- 公開日時が v0.5.4 の方が新しい (12-04 > 11-28)。
- バイナリ差分が完全に単調: クラス一覧は両版とも 58 クラスで同一、
  セレクタ集合は v0.5.4 が v0.5.23 の上位互換 (削除は既読シート内部の
  3 メソッドの置き換えのみ)、診断文の削除は 0 件。
- Localizable.strings (en) は 345 → 348 キーで、追加は既読シートの
  セグメント表示用 3 キーのみ (readers.read_segment / unread_segment /
  unread_status)。変更された既存キーも 0 件。
- なお release リポジトリ側の全タグは同一コミットを指しており、
  リポジトリのコミット履歴からは系統を判断できない (バイナリが正)。

つまり v0.5.4 = v0.5.23 + 既読シートの既読/未読セグメント改修のみ。
0.5.16 → 0.5.23 の間で入った大型追加 (季節エフェクト、テーマパッケージ
ブラウザ、起動プロファイラ等) が本解析の主対象。

## 1. 操作確認アラート (通話 / カメラ / 切断)

0.5.16 時点で既に存在した確認モジュールが最新版でも維持されている。
中核は汎用レコード `RUINConfirmationPending` (プロパティ 25 件) で、
フックした元の呼び出しを丸ごと保存し、UIAlertController で承認されたら
元のセレクタを保存済み引数で再ディスパッチする設計:

- 保存項目: hook (RUINConfirmationHook 構造体ポインタ), target,
  selector, argument0, argument1, original (元 IMP), dispatchedAction,
  sendComposer, window, anchorController / presenter / alert,
  threadController, threadMID, contextOwner / contextIdentity /
  contextClassName / contextIvarName / contextGetter, message,
  approveTitle, cameraToggleMustTurnOn, ownerTicket, dismissalDeadline,
  memberCount
- つまり「クラス名・ivar 名・getter セレクタ」で対象コントローラの
  文脈 (チャット MID、メンバー数、カメラ状態) を解決する汎用基盤で、
  個別機能はこの基盤に乗る。送信確認はこの基盤の上で
  「foreground send approval は確認モジュールの担当。Features 側は
  モデル送信フックを入れない」という診断文が明示されている。

フック対象セレクタ候補 (__objc_methname の参照セレクタから特定。
いずれも RUIN 自身のメソッドではなく LINE 側アクション):

| 用途 | セレクタ候補 | 備考 |
|---|---|---|
| 音声通話開始 | `didTapStartFreeCall:` / `startAudioCall:` | プロフィールの通話ボタンとチャット内グループ通話開始導線が対象という診断文あり |
| ビデオ通話開始 | `didTapStartVideoCall:` / `startVideoCall:` | 同上 |
| カメラオン | `turnOnCamera:` | 文脈に cameraToggleMustTurnOn (「オンへの切替時のみ確認」) を保持 |
| 通話終了 | `disconnect:` / `disconnect:forEvent:` | NCX 系。ただし `NCXGroupCall` の `close:` は sender 意味論が未検証のため RUIN 自身も意図的にフックしていない (診断文明記) |
| 送信 | `send:` (UIControl の sendAction 経路) + ChatInputBar の `sendButton` ivar 特定 | 0.5.16 解析どおり。`composerSendButtonIdentity` 診断あり |

関連する LINE 側クラス参照 (Swift mangled 名で実在):
`_TtC11NCXFreeCall22NCFAudioViewController`,
`_TtC11NCXFreeCall22NCFVideoViewController`,
`_TtC12NCXGroupCall22NCGAudioViewController`,
`_TtC12NCXGroupCall22NCGVideoViewController`,
`_TtC15LineMessagingUI23GroupCallLayerStartView`,
`_TtC11NCXVoIPCore28NCXContactInfoViewController`。

確認文言 (Localizable): confirm.call_title="Confirm call" /
call_message="Start call?"、 camera_title / "Turn on camera?"、
disconnect_message="End call?"、group_send_message="Send to a group of
%ld members?"。設定キーは RUINConfirmSendEnabled /
RUINConfirmCallEnabled / RUINConfirmCameraOnEnabled /
RUINConfirmDisconnectEnabled / RUINConfirmSendMinimumGroupMemberCount。
注意書き (settings.confirmations_footer): 「通話と送信の一部の
入口はまだ検証中」— RUIN 自身も全導線カバーを主張していない。
また CallTabRecentsTableViewCell の startCall は「受信者の安定した
識別が取れない」ためフック対象外という診断文がある。

26.19.0 での見込み: **B**。セレクタ名レベルでは 26.19.0 世代と
同世代設計だが、今回の照合では個別セレクタの 26.19.0 実在を
新規に裏取りできていないため候補扱い。実装するなら RUIN と同様に
実行時のクラス/セレクタ存在と型検証 + ログ記録が前提。
切断確認は RUIN でも `close:` を避けて `disconnect:` 系に寄せており、
この線引きはそのまま踏襲すべき。

## 2. 着せ替えのマイテーマ登録と自動適用

0.5.16 で存在した登録基盤 (RUINNativeThemeRegistrationInstaller、
RUINNativeThemeImportJob、RUINThemeInstallOperation) は最新版でも
同一構成で維持され、加えてテーマパッケージの閲覧 UI
(RUINThemePackageViewController / RUINThemePreviewViewerController、
メソッド `downloadFromViewerButton:` / `openShopPage` / `shareArchive`)
が新設された。登録方式の要点:

- 登録先は LINE ネイティブの CoreData ストア。対象エンティティは
  「Theme 2」スキーマの `OwnedThemeProduct`
  (LineShopThemeRepository.ManagedOwnedThemeProduct)。
  バンドル内 `Theme.momd` を読み、検証済みエンティティであることと
  スキーマ一致を事前確認してから書く (不一致時は登録を中止する
  診断文が多数ある)。
- 書き込みフィールドの手がかり: `productID`, `productAvailability`
  (Int16 範囲必須という検証文あり), `installedTime` (正の値 =
  インストール済み扱いの条件), 有効期限系 (themes.within_expiry /
  themes.expired_record の表示分岐あり)。
- 書き込み条件: 「書き込み可能なネイティブ OwnedThemeProduct
  コンテキストが現在のアカウントで存在すること」「同一 productID の
  ネイティブレコードが複数ある場合は登録をスキップ」
  「登録は caller が local theme と宣言したものだけ新規作成可」。
  つまり LINE 自身のテーマ管理画面を開いてコンテキストを捕捉する
  前提の設計 (install.native_theme_registration_capture)。
- パッケージファイルはネイティブのパッケージ配置先へ原子的に
  昇格配置し、レシート (.ruin-theme-receipt-*) を別途保存する。
  配置先の UUID 一致や既存パッケージのバックアップ可否も検証する。
- **自動適用は最新版でも未成立**。診断文が明示:
  「%@ requires LINE's DynamicThemeApplier, which has no verified
  callable Objective-C method ABI in this build. No active-theme state
  is changed.」「Random selection requires LINE's DynamicThemeApplier…
  The preference is reported, but no theme is selected or applied.」
  ランダム適用の設定キー (enableRandomTheme / randomThemeKey) は
  記録のみで適用しない、という 0.5.16 時点の制限がそのまま残っている。
- 代替の適用導線は「ネイティブ画面への委譲」:
  themes.add_to_native = "Add to My Themes"、hint = "Add to LINE My
  Themes to select and apply."、downloaded_files_footer = "Downloaded
  themes will appear in the list when you open My Themes. Select a
  theme to apply it." すなわち登録までが RUIN の仕事で、適用は
  ユーザーが LINE 純正のマイテーマ画面で選ぶ。
- 適用結果の観測: `didApplyPackage:` / `didFailToApplyPackage:`
  コールバックを観測し、適用マーカー (app.ruin.theme.appliedProductID)
  は「ネイティブ成功後のコールバックでのみ立てる。ダウンロードや
  設定トグルでは立てない」と明記されている。
- 例外的に呼べるネイティブアクションとして、テーマ管理画面表示中に
  限る `ThemePackageManagementViewController -didTapResetButton`
  (ABI `v16@0:8` を検証) があり、デフォルトテーマへのリセットは
  この経路でディスパッチし、didApplyPackage: の到着 (120 秒以内) で
  成否を判定する。
- 価格表示ゲートは従来どおり LineShopProductDetail の `priceTier`
  (theme.install_price_tier_hook)。ストア Web 画面への JS 注入
  (RUINThemeStoreWebBridge、themeshop.line.me 限定) も維持。

26.19.0 での見込み: マイテーマ登録 = **B** (OwnedThemeProduct /
ManagedOwnedThemeProduct / DynamicThemeApplier は 0.5.16 照合時に
26.19.0 実在を確認済み。ただし Theme 2 スキーマのフィールド型まで
26.19.0 で同一かは未検証で、RUIN 自身もスキーマ不一致なら中止する
設計)。自動適用 = **C** (RUIN 最新版でも未成立。成立させるなら
DynamicThemeApplier の Swift ABI を別途解析する必要がある)。
現実的な落とし所は RUIN と同じ「登録 + 純正マイテーマ画面で適用」。

## 3. ミュート送信 (サイレントメッセージ)

方式は 0.5.16 から不変で、最新版では診断カウンタが増えたのみ。
LINE ネイティブの長押しメニューを有効化する方式で、自前 UI は作らない:

- 有効化する読み取り経路 (キーパス文字列で特定):
  `ChatViewController.chatViewModel.sendButtonLongPressViewModel`
  → `.isMuteSupported`
  → `.policy` (SendButtonLongPressMenuPolicy)
  → `.policy.muteMessageAvailabilityPolicy`
  → `.policy.generalSettingsService[chat.silentmessage]`
  → `.policy.configurationService`
- フラグキー: `LabsSilentMessageEnabledKey`、
  `RawPremiumMuteMessageEnabledKey`、汎用設定サービス
  `chat.silentmessage`、機能キー `function.lab.silent_message` /
  `function.premium.common.mute_message`。
  取得値と実効値を分けて保持する (fetchedLabsSilentMessage /
  effectiveLabsSilentMessage、fetchedPremiumCommonMuteMessage /
  effectivePremiumCommonMuteMessage)。
- ABI 検証付き: muteGateABIConfirmed / muteGateFunctionABIProven /
  nativeLongPressABIConfirmed、実行時型エンコーディングの照合
  (nativeLongPressExpectedEncoding / RuntimeEncoding、
  unsupportedSendLongPressSelectorMissing /
  unsupportedSendLongPressEncodingMismatch で不一致時は無効化)。
- 長押しの実体は Combine の Subject 経由という手がかり
  (sendButtonLongPressSubject / usesCombineLongPressSubject /
  longPressSubjectPresent、0.5.23 で追加)。
  プレゼンターは sendButtonLongPressMenuUIPresenter。
- 使い方の公式説明 (settings.line_features_footer): 「24h 取消と
  サイレントメッセージは別スイッチ (settings.legacy_messaging =
  "24h Unsend & Silent Messages")。サイレント送信はテキスト入力を
  確定してから送信ボタンを約 2 秒長押し」。一部変更は LINE 再起動が
  必要と明記。

26.19.0 での見込み: **B** (LabsSilentMessageEnabledKey /
chat.silentmessage / sendButtonLongPressViewModel は 0.5.16 照合時に
26.19.0 実在を確認済み)。ただしキーパス先の Swift プロパティ型が
26.19.0 で同一かは未検証で、RUIN 流の ABI 照合 + 不一致時無効化が前提。

## 4. サブ端末ログイン切替 (追加手がかり)

0.5.23 で切替 UI がジェスチャ方式から拡張された:

- 新規セレクタ (RUIN 側): `ruin_secondaryLoginTapped`,
  `ruin_backToPrimaryLogin`, `ruin_chooseLoginMode:`, `ruin_loginTap:`。
  プロパティ `allowsSecondaryLoginToggle` と初期化子
  `initWithSecondaryLoginAllowed:` が追加され、ログイン画面に
  モード切替 UI を差し込む構成になった。
- LINE 側の対象セレクタ: `showPrimaryDeviceLoginButtonPressed`,
  `showQRCodeLoginButtonPressed` (ログイン画面のボタンアクション)。
  対象 VC は従来どおり SecondaryLoginViewController
  (_TtC20LineSecondaryLoginUI28SecondaryLoginViewController)。
- ローカライズが示す運用: login.method_title="Login Method"、
  primary_mode="Standard iPhone mode" / secondary_mode="Secondary
  Device Mode"、切替後は「LINE を完全終了して再起動。選択した方式は
  次回起動から適用」(login.restart_message)。設定キー
  RUINSecondaryLoginEnabled は従来どおり。
- 安全弁: キーチェイン名前空間のバインドリセット
  (login.reset_keychain_action) と、データ保護のため進めない条件
  (login.data_protection_*) が用意されている。ログイン済み後は
  変更不可 (setup.secondary_locked = "Cannot be changed after login")。
- フック設置点の診断キー: secondaryScreenHookInstalled /
  secondaryRegistrationReturnHookInstalled。

26.19.0 での見込み: **B** (SecondaryLoginViewController /
isSecondaryDevice は 26.19.0 実在を確認済み)。切替の実体は
再起動後のログイン画面分岐であり、サーバー側のサブ端末登録可否は
別問題という従来の注意は変わらない。

## 5. 季節・トークエフェクトの期間制限解除 (0.5.23 の大型新機能)

0.5.16 には無かった新サブシステム。設定説明文
(settings.seasonal_chat_effects_footer) が方式をそのまま説明している:
「季節・キーワードエフェクトに対する LINE の期間制限を取り除き、
トリガーフレーズが青リンク化して LINE ネイティブの ChatEffect
パイプラインで年中再生されるようにする。背景モードでは雪 (下部への
積雪つき)・桜・紅葉・流れ星・雨・ハロウィンをいつでもプレビューできる」

- 設定キー: RUINSeasonalChatEffectsEnabled、
  RUINSeasonalChatEffectsMode (値: auto = LINE 条件 /
  messages_only / sakura / snow / halloween / autumn / rain / star)、
  RUINSnowAccumulationEnabled。
  設定メソッド `editSeasonalEffectsMode` (RUINSettingsViewController)。
- サーバー側メタの取得: Thrift API `getChatEffectMetaList` を
  「既読トラッキングで捕捉した LINE のリクエスト文脈を使って 1 回だけ」
  実行する (RUINChatEffectMetaConnection / RUINChatEffectMetaFetch、
  開発者機能 developer.chat_effect_meta_fetch)。メタのフィールドは
  category / contentId / defaultContent / keywords / name /
  optionalContents / tag / time (期間ウィンドウ) で、Thrift compact
  プロトコルのデコード検証文が多数ある。
- 期間制限の外し方: サーバーから来た期間ウィンドウを書き換える前に
  元を退避する `RUINServerEffectTimeWindowsBackup` が存在する。
  ローカルメタの保存先は `PrivateStore/%@/ChatEffect` パターン。
  キーワード判定は LINE ネイティブ側 (トリガー語が青くなる =
  containsClientEffect / function.client.effect /
  com.linecorp.line.animationEffect) に委ね、RUIN はメタ側の
  期間と availability (effectiveAvailability / effectiveFlags) を
  効かせる側。
- 公式アセットのリダイレクト: `RUINOfficialEffectRedirectGuard`
  は NSURLSession のリダイレクト検証デリゲートのみを持つ小型クラス。
  アセット CDN は talk-chateffect.line-scdn.net
  (例: .../ANDROID/<id>/sakura-android.zip、
  halloween_Android.zip、汎用に effect-%lld.zip)。
  自前アセットの差し込み口として RUIN/OfficialChatEffects 配置と
  キーワード効果 JSON (ruin_kw_effect.json) もある。
- 背景エフェクトの描画対象クラス (LINE 側参照):
  AnimationBackgroundEffectView / EventEffectBackgroundView /
  EventEffectDarkModeSupportImageView /
  LineMessagingUIV2.AnimationLottieEffectView、レイヤ名 EffectLayer /
  EffectAssets。雪の積雪は RUINCustomSnow* / RUINSeasonalAssetCache
  系の自前オーバーレイ (開発者機能扱い)。
- トリガー語リストは LINE ネイティブのキーワードそのもの
  (さくら / お花見 / 雪だるま / ハロウィン / あけおめ /
  謹賀新年 / 流れ星 / 星に願いを 等、日中英)。

26.19.0 での見込み: **B** (候補)。getChatEffectMetaList や
ChatEffect 関連クラス名の 26.19.0 実在は今回新規に裏取りできて
いない。ただし RUIN の対象世代 (26.17.0) と 26.19.0 は近く、
「サーバーメタの期間フィールドをローカルで書き換える」方式は
ObjC/データ層で完結するため、フック点の特定は比較的容易な部類。
前提として既読トラッキング側のリクエスト文脈捕捉が必要。

## 6. 既読者一覧の専用シート (改修の積み重ね)

- 0.5.23: 専用セル `RUINReaderCell` (avatarView / nameLabel /
  dateLabel) が新設され、プロフィール解決が非同期化
  (beginProfileResolutionForIDs:staleIDs:countDiagnostics: /
  mergeResolvedProfiles: / loadAvatar:forReaderID: /
  refreshRowForReaderID:)。シート本体 RUINReadersSheetController は
  33 → 44 メソッドに拡張。
- 0.5.4 (最新): 既読/未読のセグメント切替が追加された唯一の差分。
  プロパティ memberIDs / unreadMemberIDs / selectedTab /
  segmentedControl (UISegmentedControl)、メソッド
  segmentChanged: / updateSegmentedControlTitles /
  configureCell:forReaderID:subtitle: /
  loadAvatarCandidates:forReaderID: (候補複数化) /
  mergeResolvedProfiles:finishedResolving:。
  未読側は「メンバー全員 − 既読範囲」を集合演算 (minusSet:) で
  求める構成。
- データ取得の二系統は不変: (a) 受信オペレーション type 55 の観測
  (param1=chat, param2=reader, param3=read-up-to) を history.sqlite の
  observed_ranges に記録、(b) サーバー getMessageReadRange
  (LineTMessageReadRange) を RUINReadRangeConnection で取得し
  read_ranges に保存。シート表示は「ユーザーが既読者一覧を選んだ
  ときだけ」実行 (RUINReadUsersForMessage の診断文)。
  既読範囲の SQL スキーマは store/kind/chat/reader/start_id/end_id/
  start_ms/end_ms/read_at_ms/observed_ms/range_at_ms/time_source を
  持つ版に拡張されている。

26.19.0 での見込み: **B** (getMessageReadRange /
LineTMessageReadRange は 26.19.0 実在を確認済み)。シート UI 自体は
自前実装なので移植性が高く、0.5.4 の未読セグメントは
「グループメンバー全員の ID 取得」が新たに必要になる点だけ注意。

## その他の新規手がかり (参考)

- 起動プロファイラ: RUINSetupViewController とは別に、起動後 20 秒の
  フックコスト計測 (exportStartupProfileLog /
  showStartupProfileLog / confirmDeleteStartupProfileLog) が追加。
  診断用の UI 抽出・共有 (runUIExtractionAndShare /
  runEffectSurveyAndShare) も開発者機能として追加されている。
- タブ管理: 専用 RUINTabManagerViewController が新設 (従来は設定内包)。
- プロフィール写真保存: RUINProfilePhotoSaver (ruin_savedImage:
  didFinishSavingWithError:contextInfo:) が新設。
- テーマ背景 (iPhone サイズ) の適用設定 RUINInterfaceThemeBackgroundPhone
  が追加。
- 互換性検証の対象ビルド表記は 0.5.16 時点のものから基本不変で、
  RUIN 自身の対象は引き続き LINE 26.17.0 世代。
