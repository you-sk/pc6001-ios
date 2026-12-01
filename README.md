# P6 BASIC for iOS

iPhoneを縦持ちで使うPC-6001エミュレータです。互換BASICを起動し、手元のカセットイメージからプログラムを読み込めます。画面の下に十字キー、A/Bボタン、BASICコマンドの入力欄があります。

## シミュレータで起動する

macOS、iOS SimulatorランタイムをインストールしたXcode、CMake 3.24以降を用意してください。CPU・音源のコードと互換ROMはGitサブモジュールから取得します。

```sh
git clone --recurse-submodules https://github.com/you-sk/pc6001-ios.git
cd pc6001-ios
cmake -S . -B simulator-build -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator
open simulator-build/P6Boot.xcodeproj
```

Xcodeでスキームに「P6Boot」、実行先にiPhoneシミュレータを選び、⌘Rで起動します。すでにクローンしてある場合は、CMakeを実行する前に `git submodule update --init --recursive` で依存コードを取得できます。

## iPhone実機で起動する

同じソースディレクトリで実機用プロジェクトを生成します。

```sh
cmake -S . -B device-build -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos
open device-build/P6Boot.xcodeproj
```

Xcodeの「Signing & Capabilities」でP6BootターゲットのTeamを選びます。Bundle Identifierの登録で競合が出たら、自分の識別子に変更してください。実行先に接続したiPhoneを選び、⌘Rで起動します。

## BASICとカセットの使い方

1. 起動して `Ok` が表示されたら、「BASIC コマンド」に `PRINT 1+2` と入力し、「RETURN」を押します。画面に `3` が表示されます。
2. 「カセットを選ぶ」から、手元のCAS、P6、またはP6T v2イメージを選びます。ゲームやカセットイメージは利用者が用意してください。
3. BASIC形式のテープは `CLOAD` を入力して「RETURN」を押します。読み込みが終わって `Ok` に戻ったら、`RUN` で実行します。ほかの形式はソフトごとの起動手順に従ってください。

| 操作 | 入力 |
| --- | --- |
| キー操作 | 十字キーでカーソル移動、AでSPACE、BでSHIFT |
| ジョイスティック | 十字キーで方向入力、A/Bで各トリガー |
| P6固有キー | 「STOP」は画面の専用ボタン。「P6キー」からPAGE、HOME、INS、DEL、F1〜F5などを入力 |
| 外部入力 | 物理キーボードの矢印キー、スペース、左Shift、および対応ゲームパッドの方向入力とA/Bボタン |

## ライセンスとクレジット

このプロジェクト独自のiOSアプリコードは **GNU Lesser General Public License v2.1 only**（SPDX: `LGPL-2.1-only`）で公開しています。[ライセンス全文](LICENSE)

CPU（Z80）と音源（AY-3-8910）のエミュレーションにはPC6001VXのコードを使用しています。サブモジュール内のコードと素材には各作者の著作権表示および配布条件が適用されます。[PC6001VX](https://github.com/eighttails/PC6001VX) · [上流のライセンス](https://github.com/eighttails/PC6001VX/blob/73f5574768a732e6a92db015fb29d8ea61937e64/LICENSE)

互換BASIC ROMの配布条件は各版のCOPYINGに記載されています。互換文字ROMには門真なむ氏の美咲フォント・k8x12フォントに由来する字形が含まれます。[basic60のCOPYING](https://github.com/eighttails/PC6001VX/blob/73f5574768a732e6a92db015fb29d8ea61937e64/compatible_rom/basic60-v082/COPYING) · [basic66のCOPYING](https://github.com/eighttails/PC6001VX/blob/73f5574768a732e6a92db015fb29d8ea61937e64/compatible_rom/basic66-v053/COPYING) · [フォントの配布資料](https://github.com/eighttails/PC6001VX/tree/73f5574768a732e6a92db015fb29d8ea61937e64/fonts)
