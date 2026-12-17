<p align="center">
  <a href="README.md">English</a> · <a href="README.zh.md">简体中文</a> · <b>日本語</b> · <a href="README.ru.md">Русский</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-en-dark.webp">
    <img src="docs/assets/hero-en-light.webp" alt="DSH Go：AIエージェントを、ポケットの中に" width="100%">
  </picture>
</p>

<p align="center">
  DeepSeek Harness や各種コーディングエージェントをまとめて使えるコミュニティ製クライアント。<b>Android · iOS · HarmonyOS · Windows</b> 対応（<a href="docs/guide/README.md">ユーザーガイド</a> · <a href="docs/architecture.md">アーキテクチャ</a>）。
</p>

<p align="center">
  <a href="https://github.com/ccch1mneyyy/dsh-go/releases/latest"><img alt="Android 8+" src="https://img.shields.io/badge/Android-8%2B-4B67B4?style=flat-square&logo=android&logoColor=white&labelColor=2B3245"></a>
  <a href="app/ios/README.md"><img alt="iOS 15+" src="https://img.shields.io/badge/iOS-15%2B-4B67B4?style=flat-square&logo=apple&logoColor=white&labelColor=2B3245"></a>
  <a href="app/ohos/README.md"><img alt="HarmonyOS 7+" src="https://img.shields.io/badge/HarmonyOS-7%2B-4B67B4?style=flat-square&labelColor=2B3245"></a>
  <a href="docs/design/desktop.md"><img alt="Windows x64" src="https://img.shields.io/badge/Windows-x64-4B67B4?style=flat-square&logo=windows&logoColor=white&labelColor=2B3245"></a>
  <a href="LICENSE"><img alt="ライセンス AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-4B67B4?style=flat-square&labelColor=2B3245"></a>
  <a href="https://forum.chimneys.ai"><img alt="フォーラム" src="https://img.shields.io/badge/forum-forum.chimneys.ai-4B67B4?style=flat-square&labelColor=2B3245"></a>
  <a href="https://qm.qq.com/q/OEy2RqZnqY"><img alt="QQグループ 1132118290" src="https://img.shields.io/badge/QQ%20group-1132118290-4B67B4?style=flat-square&logo=tencentqq&logoColor=white&labelColor=2B3245"></a>
</p>

<p align="center">
  <a href="https://trendshift.io/repositories/319451"><img src="https://trendshift.io/api/badge/trendshift/repositories/319451/daily" alt="DSH Go：Trendshift 全言語デイリー1位（2026-10-30）" width="240" height="53"></a>
</p>

<a id="download"></a>
<p align="center">
  <a href="https://github.com/ccch1mneyyy/dsh-go/releases/latest"><img alt="GitHub Releases からダウンロード" src="https://img.shields.io/badge/GitHub%20Releases-Download-4B67B4?style=for-the-badge&logo=github&logoColor=white&labelColor=2B3245"></a>&emsp;<a href="https://go.chimneys.ai/download"><img alt="go.chimneys.ai からダウンロード" src="https://img.shields.io/badge/go.chimneys.ai-Download%20page-4B67B4?style=for-the-badge&labelColor=2B3245"></a>&emsp;<a href="https://github.com/ccch1mneyyy/dsh-go/stargazers"><img alt="GitHub Star 数" src="https://img.shields.io/github/stars/ccch1mneyyy/dsh-go?style=for-the-badge&logo=github&label=Star&color=4B67B4&labelColor=2B3245"></a>
</p>

<p align="center">
  <sub>Android arm64 APK（アプリ内更新対応） · iOS 未署名 IPA · HarmonyOS 未署名 HAP · Windows ポータブル x64 zip。</sub>
</p>

<br>

<h3 align="center">DSH も他のエージェントも、ひとつのアプリで</h3>

<p align="center">
  スマホで DSH とネイティブに会話できるのはもちろん、PC 側の Claude Code、Codex、Antigravity、Gemini CLI、OpenCode、Qwen Code、Goose、Pi、カスタム ACP にも同じ画面のまま切り替えられます。<br>
  <b>モデルチャネル</b>に API キーを一度入れておけば対応エージェント間で共有でき、DSH 未導入のマシンでも SSH だけで独立エージェントホストを立てられます。
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/f-agents-en-dark.webp">
    <img src="docs/assets/f-agents-en-light.webp" width="100%" alt="5台の端末で並んだネイティブ画面：Pi、Codex、DSH チャット、Claude Code、Antigravity">
  </picture>
</p>

<br>

<h3 align="center">ハイブ</h3>

<p align="center">
  スマホ、Windows、Mac、Linux サーバー上のエージェントを 1 枚のマップにまとめます。親ノードはなく、どのエージェントも対等にやり取りします。<br>
  ルームを開けばタスクボードで<b>分担して進める</b>ことも、各自で<b>個別に考える</b>こともでき、シートごとの権限設定や承認待ちコマンドの一括確認にも対応しています。
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/f-hive-en-dark.webp">
    <img src="docs/assets/f-hive-en-light.webp" width="100%" alt="クロスデバイスのハイブマップ、タスクボード付きマルチルーム、承認キュー">
  </picture>
</p>

<br>

<h3 align="center">コンパニオンルーム・ポーチ・クジラ島</h3>

<p align="center">
  端末ローカルに記憶を残せるフルスクリーン Live2D 空間です。普段のおしゃべりはもちろん、そのまま PC 側のハイブに作業を投げて終わったら呼んでもらうこともできます。<br>
  <b>ポーチ</b>で友達のコンパニオンと絵はがきを交わしたり、3D の<b>クジラ島</b>を集めたり。使わない機能は<b>シンプルモード</b>からいつでも隠せます。
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/f-companion-en-dark.webp">
    <img src="docs/assets/f-companion-en-light.webp" width="100%" alt="ポーチの絵はがき、Live2D コンパニオンルーム、3D クジラ島ジオラマ">
  </picture>
</p>

<br>

<h3 align="center">テーマとデスクトップペット</h3>

<p align="center">
  6 色のアクセント、壁紙カラー抽出、4 種のアプリアイコン、3 種のアイコンスタイルを用意。Deepy とクジラ娘が作業に合わせてコードを書いたり、宙返りしたり、うたた寝したりします。
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/f-theme-en-dark.webp">
    <img src="docs/assets/f-theme-en-light.webp" width="100%" alt="テーマ設定、カラーパレット、アイコンスタイル">
  </picture>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/pet-deepy-typing-en-dark.gif"><img src="docs/assets/pet-deepy-typing-en-light.gif" width="144" alt="Deepy 作業中"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/pet-deepy-happy-en-dark.gif"><img src="docs/assets/pet-deepy-happy-en-light.gif" width="144" alt="Deepy 完了"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/pet-girl-typing-en-dark.gif"><img src="docs/assets/pet-girl-typing-en-light.gif" width="144" alt="クジラ娘 作業中"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/pet-girl-happy-en-dark.gif"><img src="docs/assets/pet-girl-happy-en-light.gif" width="144" alt="クジラ娘 完了"></picture>
  <br><sub>アニメーション：<a href="https://github.com/wp3171216237">淡定吃糖</a></sub>
</p>

<br>

## そのほかの機能

- **ローカル実行もリモート接続も**：DSH `0.3.0-rc.2` エンジンを Android（Ubuntu）、iOS（NodeMobile + 任意 Alpine Linux）、HarmonyOS（Node + 任意 Linux）、暗号化 LAN ゲートウェイ付き Windows ポータブル版に同梱。SSH や [DSHarness Remote](https://github.com/liguobao/ds-harness-remote) への切り替えもすぐできます。
- **ネイティブチャット**：実行中の割り込みやキュー送信、同じセッションのままネイティブ UI と公式 Web UI の行き来、インタラクティブカードや HTML ミニアプリ、音声入力・リアルタイム通話に対応。
- **プラグインと MCP**：アプリ内プラグインマーケット、Feishu / WeCom / DingTalk / Notion / Linear などのコネクタ、カスタム MCP サーバー設定（Codex / Claude Code からのインポート対応）。
- **端末操作**：必要に応じてスマホ操作を有効化できます（Android ユーザー補助 / Shizuku、iOS CoreDevice / XCTest、HarmonyOS システム操作）。パスワードや決済まわりは既定でガードされます。
- **共有・酒場・6 言語対応**：共有カード、エンドツーエンド暗号化リプレイ、SillyTavern 互換の**酒場**に加え、English・简体中文・日本語・Русский・한국어・Español をネイティブ搭載。

## インストール

- **Android（8.0+）**：[GitHub Releases](https://github.com/ccch1mneyyy/dsh-go/releases/latest) または [go.chimneys.ai](https://go.chimneys.ai/download) から `arm64` APK を入手（アプリ内更新対応）。
- **iOS（15.0+）**：Releases の `*-ios-unsigned.ipa` を自己署名するか、[app/ios/README.md](app/ios/README.md) に沿ってビルドします。
- **HarmonyOS（7.0 / API 26+）**：Releases の `*-ohos-unsigned.hap` をサイドロードします（[初回導入ガイド](docs/design/harmonyos/first-device.md) · [app/ohos/README.md](app/ohos/README.md)）。
- **Windows（x64）**：`dsh-go-windows-x64-*.zip` を展開して起動（Node 22 と VC++ ランタイム同梱。スマホから QR コードを読み取るだけで LAN ペアリングできます）。

初回起動時は**この端末で実行**・**リモートホスト接続**・**酒場のみ**から選べ、後者 2 つはローカルランタイム不要です。

<details>
<summary><b>ソースからビルド</b></summary>
<br>

- **Android**（Linux x86_64、前提環境は [CONTRIBUTING.en.md](CONTRIBUTING.en.md) を参照）：

```bash
git clone https://github.com/ccch1mneyyy/dsh-go.git && cd dsh-go
bash tooling/setup-toolchain.sh && source tooling/env.sh
bash runtime/build-runtime.sh arm64-v8a
bash tooling/build-apk.sh -f arm64 --no-companion
```

- **iOS**（macOS + Xcode）：`tooling/ios/prepare-engine.sh` を実行し、`app/` 配下でビルド（[app/ios/README.md](app/ios/README.md)）。
- **HarmonyOS**：[app/ohos/README.md](app/ohos/README.md) と[初回導入ガイド](docs/design/harmonyos/first-device.md) を参照。
- **Windows デスクトップ**：`tooling/build-desktop.ps1` と [docs/design/desktop.md](docs/design/desktop.md) を参照。

</details>

<details>
<summary><b>よくある質問</b></summary>
<br>

- **DeepSeek 公式アプリですか？有料ですか？** いいえ。[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) を土台にした無料のオープンソース・コミュニティ製クライアントです。モデル通信は設定したプロバイダへ直接送られ、その課金体系に従います。
- **ローカルエンジンは必須ですか？** いいえ。SSH・DSH Remote・Windows デスクトップの LAN ゲートウェイでリモートマシンに接続でき、接続先に DSH が入っていなくても使えます。
- **使わない機能を隠せますか？** はい。**設定 › インターフェース › シンプルモード**から、コンパニオンルーム・酒場・ペット・クジラ島・コミュニティをデータを消さずに隠せます。
- **プライバシーと統計は？** モデル通信は設定済みプロバイダのみに送信されます。匿名の集計統計は **設定 › プライバシーと共有** からいつでもオフにでき（HarmonyOS では常時オフ）、会話・プロンプト・キー・ファイルは含まれません。詳細は [FAQ](docs/guide/en/11-faq.md) へ。

</details>

## プライバシーと注意点

AI の応答やツール実行は誤ることがあり、外部ページやファイルの内容に誘導される可能性もあります。コマンド実行や端末操作は実際のファイル・アカウントに影響するため、決済端末では既定の保護を保ち（[端末操作ガイド](docs/guide/en/04-phone-control.md)）、共有前のプレビュー確認とバックアップを心がけてください。本ソフトは [LICENSE](LICENSE) 第 15–17 条に基づき現状有姿で提供されます。

## コミュニティと貢献

現在、外部からの Pull Request は受け付けていません。不具合報告や提案は [Issues](https://github.com/ccch1mneyyy/dsh-go/issues) へどうぞ（[CONTRIBUTING.en.md](CONTRIBUTING.en.md)）。プラグイン開発は[ガイド](docs/plugins/en/README.md)と [SDK](sdk/plugin-kit/README.en.md) から始められます。セキュリティ問題は [SECURITY.en.md](SECURITY.en.md) 経由で非公開にご報告ください。

<a id="community"></a>

- **フォーラム：** [forum.chimneys.ai](https://forum.chimneys.ai) · **QQ グループ：** `1132118290`（[参加](https://qm.qq.com/q/OEy2RqZnqY)） · **WeChat グループ：** 下の QR コード（毎週更新）
- **姉妹プロジェクト：** **[DSH-TUI](https://tui.chimneys.ai/)**（[GitHub](https://github.com/ccch1mneyyy/dsh-TUI)）— 同一作者による DeepSeek Harness 向けターミナル UI。

<p align="center">
  <a href="https://qm.qq.com/q/OEy2RqZnqY"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/qr-qq-en-dark.webp"><img src="docs/assets/qr-qq-en-light.webp" width="260" alt="QQグループ DSH-Go!! 番号 1132118290"></picture></a>&emsp;&emsp;<picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/qr-wechat-en-dark.webp"><img src="docs/assets/qr-wechat-en-light.webp" width="260" alt="WeChatグループ DSHGo 2群"></picture>
</p>

## ライセンスと謝辞

- **コード：** 本体は [AGPL-3.0](LICENSE)、`sdk/` と `examples/` は **MIT**。サードパーティ表記は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にまとめています。
- **ブランドと素材：** DSH Go の名称・ロゴ・マスコット（Deepy・クジラ娘）は AGPL-3.0 の対象外です。改変版を配布する場合は独自の名称と素材へ差し替えてください（[ASSETS.md](ASSETS.md)）。
- **派生版の配布：** 学習やセルフホスト目的のフォークは歓迎です。派生プロダクトを公開する際は事前に [Issues](https://github.com/ccch1mneyyy/dsh-go/issues) または[コミュニティ](#community)から [ccch1mneyyy](https://github.com/ccch1mneyyy) へ連絡し、本リポジトリを明記してください。
- **謝辞：** [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)、[DSH-TUI](https://github.com/ccch1mneyyy/dsh-TUI)、[ds-harness-remote](https://github.com/liguobao/ds-harness-remote)。

<p align="center"><sub>DSH Go は非公式のコミュニティ製クライアントであり、DeepSeek と提携・承認関係にはありません。</sub></p>
