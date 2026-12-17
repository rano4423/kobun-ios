# 古文翻訳機 iOS版 (Kobun)

現代語を古文(っぽい何か)に、古文を現代語に翻訳する玩具アプリ。
Android版 `com.useless.kobun` v2.1.0 のiOS移植。精度は一切保証しません。
むしろ何の役にも立ちません。国語の宿題には絶対に使わないこと。

- Bundle ID: `com.useless.kobun.ios`
- 対応OS: iOS 16+
- 見た目はAndroid旧版の素朴な感じ(白地、素のSwiftUI)

## 機能(Android版 v2.1.0 との対応)

| 機能 | Android | iOS |
|---|---|---|
| 現代語→古文(文体4種: 平安貴族/武士/江戸町人/漢文訓読、濃さ3段階) | ○ | ○ |
| オンライン検索で知らぬ語に名を授ける(別の名引き直し・語釈表示・キャッシュ) | ○ | ○ |
| 古文→現代語(古典語彙・助動詞・敬語・音便・歴史的仮名) | ○ | ○ |
| 方向入れ替え、方向別例文(竹取・枕草子・徒然草・平家・方丈記・伊勢) | ○ | ○ |
| コピー / 共有 / 画像カード(札)共有 | ○ | ○ (ShareLink) |
| 読み上げ(歴史的仮名の読み変換つき) | ○ | ○ (AVSpeechSynthesizer) |
| 文庫(履歴・お気に入り、最大100件) | ○ | ○ (UserDefaults) |
| 語の注釈表示 | ○ | ○ |
| 外部辞書 kogo_dict.tsv(2524語) | ○ | ○ (同梱) |
| 他アプリからの共有・テキスト選択受信 | ○ | **未対応**(Share Extensionなし) |

変換エンジンの辞書・規則は、Android版 `Translator.kt` / `OnlineKogo.kt` から
`tools/generate_swift_data.py` で機械的に抽出して `Kobun/TranslatorData.swift` を
生成している。手書き移植ではないので語彙の欠落はない。
名付けの決定性(Javaの `String.hashCode`)も再現してあるので、
同じ語にはAndroid版と同じ名が付く。

## ビルド手順

### GitHub Actions で未署名IPAを作る(推奨、PhotoPro方式)

1. GitHubに private リポジトリ `kobun-ios` を作る(rano4423配下想定)
2. この一式を `main` ブランチへ push する
   - `.github/workflows/build.yml` も一緒に push すること
     (workflowファイルの追加には、トークンに `workflow` スコープが必要な場合がある)
3. push すると macos-latest で未署名IPAがビルドされ、
   Actions の artifact と、Release `ci-<コミット短縮SHA>` に
   `Kobun-unsigned.ipa` が出る。手動実行は Actions タブの
   「Build unsigned IPA」→ Run workflow(workflow_dispatch)
4. IPAをダウンロードして Sideloadly(または AltStore / SideStore)で
   iPhoneへインストールする。署名は自分のApple IDで付け直される

### Xcode で直接ビルド

1. `Kobun.xcodeproj` を開く
2. Signing & Capabilities で自分のTeamを選ぶ
   (Bundle ID `com.useless.kobun.ios` が使えない場合は変更する)
3. 実機を選んで Run

## 開発メモ

- 辞書・規則データの再生成:
  `python3 tools/generate_swift_data.py [Androidソースのディレクトリ]`
- 変換の検証(Pythonシミュレーション、Android版テストと同じ期待値):
  `python3 tools/simulate.py`
- アイコンは同梱済み。無ければCI側で生成される

## 未対応事項

- Share Extension(他アプリからの共有・テキスト選択で文を受け取る機能)
- App Store配布を前提とした署名・審査対応
- ダークモード専用の配色(白地固定。システムの文字色に追従する部分はある)

## 出典

- 外部辞書および語義検索: ja.wiktionary.org / ja.wikipedia.org (CC BY-SA)
