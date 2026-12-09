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
