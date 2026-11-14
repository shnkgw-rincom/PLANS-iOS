# App Store Connect — PLANS（下書き）

制限字数は App Store Connect の表示に従う（名前・サブタイトル 30 字、プロモーション用テキスト 170 字、
説明 4,000 字、キーワード 100 字）。

## 基本情報

| 項目 | 値 |
|---|---|
| Bundle ID | jp.nakagawa.PLANS |
| SKU | PLANS-IOS-001 |
| 主言語 | 日本語（英語をローカリゼーションとして追加） |
| カテゴリ | ヘルスケア／フィットネス（副：フード／ドリンク） |
| 価格 | 無料 |
| 年齢制限 | 4+（質問はすべて「なし」） |
| 著作権 | 2026 Shin-ichi Nakagawa |
| サポート URL | https://github.com/shnkgw-rincom/PLANS-iOS |
| プライバシーポリシー URL | https://github.com/shnkgw-rincom/PLANS-iOS/blob/main/PRIVACY.md |
| 対応 | iPhone、iPad（Apple シリコン搭載 Mac でも利用可能にする） |

## 名前（30 字以内）— 取れない場合は下の候補順に

1. PLANS
2. PLANS 栄養推定
3. PLANS - On-device Nutrition

## 日本語

**サブタイトル**
写真から栄養を端末内で推定

**プロモーション用テキスト**
食事の写真から、エネルギー・たんぱく質・脂質・炭水化物・食塩相当量を推定します。解析はすべて端末の中で行い、写真を外部に送りません。

**説明**
PLANS（Personal-device Local Assessment of Nutrients System）は、食事の写真から栄養値を推定する、栄養学研究のための研究用ソフトウェアです。

■ できること
・食事を撮影するか、写真ライブラリから選ぶと、エネルギー・たんぱく質・脂質・炭水化物・食塩相当量の推定値を表示します。
・研究プロトコルのモードでは、料理だけの重さを入力して推定することもできます。
・食事の記録を端末内に保存し、CSV などで書き出せます。
・フォルダ内の写真をまとめて解析できます。
・日本食品標準成分表（八訂）増補2023年から、食品を選んで栄養値を計算できます。

■ 端末の中で完結します
・解析には公開されている視覚言語モデル（Qwen3-VL-4B-Instruct の 4bit 版）を使い、すべて端末の中で計算します。
・写真や結果を外部に送信しません。通信は、初回にモデル（約 3.1GB）をダウンロードするときだけです。ダウンロードしたモデルは照合値（SHA-256）で確認してから使います。

■ ご利用にあたって
本アプリは栄養学研究のために開発された研究用ソフトウェアです。表示される栄養値は写真からの推定値で、推定方法は研究の進展に合わせて改良を続けています。数値を利用・参考にする場合はご自身の責任でお願いします。開発者は表示される数値について責任を負いません。診断・治療など医療上の判断には使用しないでください。

■ 動作環境
メモリ 8GB 以上の iPhone・iPad を推奨します。初回のダウンロードには約 3.5GB の空き容量が必要です。

■ ソースコード
ソースコードは GitHub で公開しています（非商用利用に限り無償、PolyForm Noncommercial License 1.0.0）。
https://github.com/shnkgw-rincom/PLANS-iOS

**キーワード（100 字以内、カンマ区切り）**
栄養,カロリー,食事記録,食事写真,栄養推定,オフライン,研究,AI,成分表,たんぱく質,塩分

**このバージョンの新機能**
初回公開版です。

## English

**Subtitle**
On-device nutrient estimates

**Promotional text**
Estimates energy, protein, fat, carbohydrate and salt from a meal photo. All analysis runs on your device; photos are never sent anywhere.

**Description**
PLANS (Personal-device Local Assessment of Nutrients System) is research software for nutrition research that estimates nutrient values from meal photographs.

WHAT IT DOES
• Take a photo of a meal, or choose one from your library, to see estimates of energy, protein, fat, carbohydrate and salt.
• In the research-protocol mode, the weight of the food can also be entered.
• Keep meal records on the device and export them as CSV.
• Analyse a folder of photos in one go.
• Calculate nutrient values from the Standard Tables of Food Composition in Japan (2020, Supplement 2023).

ON YOUR DEVICE
• Analysis uses a publicly available vision–language model (4-bit Qwen3-VL-4B-Instruct) and runs entirely on the device.
• Photos and results are never sent anywhere. The only network access is the one-time download of the model (about 3.1 GB), which is checked with SHA-256 before use.

BEFORE YOU USE THIS APP
This app is research software developed for nutrition research. The nutrient values shown are estimates from photographs, and the estimation method continues to be improved as the research progresses. If you use or refer to the values, you do so at your own responsibility. The developer accepts no responsibility for the values shown. Do not use them for diagnosis, treatment or other medical decisions.

REQUIREMENTS
iPhone or iPad with 8 GB of memory or more is recommended. About 3.5 GB of free storage is needed for the first download.

SOURCE CODE
The source code is available on GitHub (free for noncommercial use, PolyForm Noncommercial License 1.0.0).
https://github.com/shnkgw-rincom/PLANS-iOS

**Keywords**
nutrition,calorie,meal log,food photo,offline,on-device,research,AI,protein,salt,diet

**What's New**
First release.

## App のプライバシー

「データの収集」→ **いいえ、このアプリではデータを収集しません**

## 輸出コンプライアンス

Info.plist に `ITSAppUsesNonExemptEncryption = NO` を設定済み（HTTPS 以外の暗号を使わないため）。

## 審査用メモ（App Review Information → Notes）

This is research software for nutrition research. No account or sign-in is needed.

On first use the app downloads the analysis model (mlx-community/Qwen3-VL-4B-Instruct-4bit, about 3.1 GB, a fixed revision) from huggingface.co and verifies each file with SHA-256. Please use Wi-Fi; the download takes several minutes. Model weights are data, not executable code. After the download, analysis runs entirely on the device without network access, and no data leaves the device.

To try it: accept the first-launch notice, tap "Download the 4B model", then take a photo of a meal (or choose one from the photo library) and tap the analyse button. The first analysis takes longer while the model loads.

The app is intended for devices with 8 GB of memory or more; on devices with less memory a notice is shown.

Contact: Shin-ichi Nakagawa, sn@ngi-lab.jp

## スクリーンショット（本人が撮影）

- iPhone 6.9 インチ（iPhone 17 Pro Max 等）または 6.7 インチ：最低 1 枚、推奨 3〜5 枚
- iPad 13 インチ：最低 1 枚
- 候補：①撮影直後の写真と推定結果 ②5 栄養素の表示 ③記録一覧 ④「ご利用にあたって」画面 ⑤フォルダ一括解析
