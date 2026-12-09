# K2ge3Air-Repro

LINE 26.19.0 (iOS) 向けのクライアント拡張 dylib を、静的解析に基づいて
新規実装した個人研究プロジェクトです。他の実装のコードやバイナリは
含みません。動作はすべて端末内のクライアント側処理のみを対象とし、
サーバー側の挙動を変えるものではありません。

- 成果物は**未署名IPA**です。署名ツールで署名してインストールしてください
- **実機未確認**です。まずログ (`Documents/k2ge3air.log`) を確認しながら使ってください
- 本プロジェクトは LINE ヤフー株式会社および元実装の作者とは無関係です

## 使い方
1. 配布先から注入済みIPA (未署名) を入手
2. 署名してインストール
3. アプリを起動すると右側に緑の「K2」ボタンが出ます。タップで設定画面 (日本語) が開きます
4. 設定は機能ごとにON/OFFできます。一部は再起動後に反映されます
5. 繰り返し不安定な起動が続くとセーフモード (フック全OFF) で起動します

## 実装方針
- フックは機能ON時のみ遅延インストールし、適用結果とヒット数を
  `Documents/k2ge3air.log` に記録します
- 実行時にクラス/セレクタの存在と型を検証し、合致したものだけに掛けます
- 会員ステータス系の判定はクライアント側のみを対象とします。
  ダウンロード/バックアップ/アップロード等のサーバー処理は対象外で、
  サーバーが応答しない場合は動作しません

## 実装状況
全機能の試行結果は [docs/ANALYSIS.md](docs/ANALYSIS.md) のテストマトリクス、
追加の解析根拠は [docs/RUIN.md](docs/RUIN.md) に記載しています。

## ビルド (CI)
GitHub Actions (`macos-15`) で:
1. `clang` で arm64 dylib をビルド
2. 元IPAをURLから取得 → dylibを `Payload/LINE.app/Frameworks/` へ配置 → 実行ファイルへ `LC_LOAD_DYLIB` を注入 (純Pythonスクリプト `tools/inject.py`)
3. 再パッケージ → 展開検証 (`tools/verify_ipa.py`: Info.plist、load command、dylib同梱を確認) → 成果物は Actions artifact として回収します (Release への添付は行いません)

### 元IPAの取得について
元IPAは容量と再配布の問題から**リポジトリに含めていません**。
ワークフロー実行時 (`workflow_dispatch`) に `ipa_url` 入力へダウンロードURLを指定してください。URLのトークンには有効期限がある可能性があります。取得に失敗した場合は新しいURLを渡し直すか、下記のローカル手順を使ってください。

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
本プロジェクトは学習・検証目的の個人研究です。対象アプリの利用規約は各自で確認してください。
