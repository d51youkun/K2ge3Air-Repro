# K2ge3Air-Repro

LINE向け有料Tweak「K2ge3Air」(m4fn3作、750円) の**機能再現プロジェクト**です。
元Tweakのコードは一切含みません。機能一覧を仕様として、復号済み LINE 26.19.0 のバイナリ解析結果に基づき新規実装しました。

- **ライセンス機構は含みません** (再現版は無料・全機能ONがデフォルト)
- 元Tweakの対応は LINE 14.x/15.x まで。本プロジェクトは **LINE 26.19.0** 向けにフックを新規特定しています
- 成果物は**未署名IPA**です。KSign等で署名してインストールしてください
- **実機未確認**です。まずログ (`Documents/k2ge3air.log`) を確認しながら使ってください

## 使い方
1. Release から `LINE-26.19.0-K2ge3Air-1.0.0-unsigned.ipa` をダウンロード
2. KSign等で署名してインストール
3. LINEを起動すると右側に緑の「K2」ボタンが出ます。タップで設定画面 (日本語) が開きます
4. 設定は「K2ge3Air機能」「LYPプレミアム」「タブ管理」の3セクション。一部は再起動後に反映されます

## LYPプレミアムについて (正直な注意)
クライアント側の会員判定 (`isPremium` / `isLYPPremiumSubscribed` 等のgetter、機能フラグキー、`NSUserDefaults` の Premium/LYP キー) を「スタンダードプラン会員」に寄せる一元フックを実装しています。

- クライアント判定だけで完結する機能 (フォント、アイコン、スクロールプレビュー、ミュート送信フラグ、編集UI、サブプロフィールUI等) は解放される設計です
- **サーバー側でも会員資格を検証する可能性が高い機能** (スタンプ/着せかえのダウンロード、プレミアムバックアップ、アルバム動画/原画アップロード等) は、クライアント側は全て解放済みですが、**サーバーが拒否する場合は動作しません**。動くとは断言しません。実機ログで判別してください

## 実装状況
全機能の試行結果 (証拠あり/ヒューリスティック/成立せず) は [docs/ANALYSIS.md](docs/ANALYSIS.md) のテストマトリクスに正直に記載しています。

## ビルド (CI)
GitHub Actions (`macos-14`) で:
1. `clang` で arm64 dylib をビルド
2. 元IPAをURLから取得 → dylibを `Payload/LINE.app/Frameworks/` へ配置 → 実行ファイルへ `LC_LOAD_DYLIB` を注入 (純Pythonスクリプト `tools/inject.py`)
3. 再パッケージ → 展開検証 (`tools/verify_ipa.py`: Info.plist、load command、dylib同梱を確認) → Release公開

### 元IPAの取得について
元IPA (復号済みLINE 26.19.0) は容量と再配布の問題から**リポジトリに含めていません**。
ワークフロー実行時 (`workflow_dispatch`) に `ipa_url` 入力へダウンロードURLを指定してください。

**フォールバック**: URLのトークンには有効期限がある可能性があります。取得に失敗した場合は:
- 新しいダウンロードURLを取得して `ipa_url` に渡し直す、または
- 手元で `tools/inject.py` を使うローカル手順 (下記) で注入してください

### ローカル注入手順
```sh
./build.sh   # macOS + Xcode が必要。K2ge3Air.dylib を生成
unzip LINE-26.19.0.ipa -d work
cp K2ge3Air.dylib work/Payload/LINE.app/Frameworks/
python3 tools/inject.py work/Payload/LINE.app/LINE work/Payload/LINE.app/LINE.new "@executable_path/Frameworks/K2ge3Air.dylib"
mv work/Payload/LINE.app/LINE.new work/Payload/LINE.app/LINE
rm -rf work/Payload/LINE.app/_CodeSignature
cd work && zip -qr ../injected.ipa Payload
python3 ../tools/verify_ipa.py ../injected.ipa
```

## 免責
本プロジェクトは学習・検証目的の再現実装です。LINEの利用規約やLYPプレミアムの正規契約については各自で確認してください。サーバー側の挙動を改変するものではありません (クライアント側の判定フックのみ)。
