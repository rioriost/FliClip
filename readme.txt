FliClip
=======

FliClip は、YouTube の公式 iframe Player または iOS のローカル動画を使って遊ぶ神経衰弱ゲームです。

基本情報
--------

- アプリ名称: FliClip
- Bundle ID: st.rio.fliclip
- 最低対応: iOS 16.0 以降
- 公式サポート: Appleがサポートを継続しているiOS/iPadOSバージョン以降
- UI: SwiftUI
- YouTube再生: WKWebView + YouTube IFrame Player API
- ローカル動画再生: AVPlayer
- オンライン対戦: Game Center / GameKit
- アプリ内課金: StoreKit 2

重要: YouTube動画の扱い
----------------------

このアプリは YouTube などの動画ファイルをダウンロードしません。
YouTube動画については動画IDのみを保持し、再生時は公式 YouTube iframe Player を表示します。
再生用の動画ファイルURL抽出、yt-dlp等の外部ダウンロードツール、動画ファイルの保存、動画キャッシュは使用しません。
YouTubeチャンネル、Shorts、プレイリスト等のリストURLを入力した場合も、取得するのはページ上の動画IDメタデータだけです。

入力値と通信データの安全性
--------------------------

- YouTube入力は、動画IDまたは http/https のYouTube系ホストだけを受け付けます。
- javascript:, file:, data: などのURL schemeやYouTube以外のホストは取得前に拒否します。
- 入力文字数、行数、動画ID形式、取得タイトル長を制限しています。
- Game Centerで受信するオンライン対戦データは、JSONとしてデコードできるだけでは採用しません。
- 受信データはサイズ、matchID、送信者、ホスト権限、YouTube動画ID、カード重複、配置、スコア範囲を検証してから反映します。
- 詳細は docs/SecurityReview.md を参照してください。
- プライバシーポリシーは docs/PrivacyPolicy.en.md と docs/PrivacyPolicy.ja.md にあります。
- App Store Connect提出用のメモは docs/AppStoreConnectSubmission.md にあります。
- Privacy Manifest は FliClip/Resources/PrivacyInfo.xcprivacy にあります。

YouTube Shortsの扱い
-------------------

YouTubeの通常動画には共有メニュー上に「埋め込み」が表示される一方、Shortsでは同じUIが表示されない場合があります。
FliClipではShortsを独自の動画形式として扱わず、Shorts URLは動画IDを取り出すための入力形式としてのみ扱います。
再生時は通常動画と同じく、抽出した動画IDをYouTube公式の iframe Player / IFrame Player API に渡して表示します。

FliClipは以下を行いません。

- Shortsページの動画ファイルURLを抽出しません。
- YouTube公式プレイヤー外でShorts動画をAVPlayer再生しません。
- 埋め込み不可、年齢制限、地域制限等を回避しません。
- YouTubeロゴ、タイトル、外部遷移導線など公式プレイヤーが表示する要素をマスクしません。

App Review等で説明する場合は、「YouTube Shortsを独自再生する」のではなく、
「ユーザーが指定したYouTube URLから動画IDを取得し、YouTube公式埋め込みプレイヤーで再生する。
Shorts URLは動画ID抽出の入力形式として対応している」と説明します。

権限
----

- 写真ライブラリ: Photos の動画をゲームソースとして選択するために読み取りアクセスを使用します。
- Files: ユーザーが明示的に選んだ動画ファイルURLを AVPlayer で再生します。
- Game Center: 友人招待、近くのプレイヤー検索によるリアルタイム対戦の作成・参加に使用します。
- In-App Purchase: 「みんなで対戦パス」の購入・復元に使用します。
- Entitlements: FliClip.entitlements はXcodeプロジェクトに接続済みで、Game Center entitlementを含みます。

アプリ内課金
------------

- 商品名: みんなで対戦パス
- Product ID: st.rio.fliclip.pass
- 種別: Non-consumable（買い切り）
- 想定価格: 480円
- 購入者だけがオンライン対戦の部屋を作成できます。
- 招待された友だちは購入不要で参加できます。
- オンライン対戦はYouTubeソースのみを共有します。動画ファイルは共有・送信・ダウンロードしません。
- シミュレータ確認用のStoreKit設定は FliClip/StoreKit/FliClip.storekit にあります。
- XcodeGenのscheme設定で、このStoreKit設定をRun時に使用するように指定しています。

ビルド方法
----------

1. XcodeGen が未インストールの場合はインストールします。
2. リポジトリ直下で `xcodegen generate` を実行します。
3. `FliClip.xcodeproj` を Xcode で開きます。
4. Team / Signing を設定して iOS シミュレータまたは実機でビルドします。

リリースゲート
--------------

- Xcode scheme の Archive pre-action に `Scripts/release-gate-tests.sh` を設定しています。
- TestFlight/App Store用にArchiveすると、先に `xcodebuild test` が実行されます。
- 単体テストが失敗した場合、Archiveは失敗します。
- ローカル検証で意図的にスキップする場合のみ、`FLICLIP_SKIP_RELEASE_GATE_TESTS=1` を指定できます。

実装済み機能
------------

- SwiftUI製のゲーム画面
- 偶数枚の神経衰弱ボード
- 2〜4人対戦
- 1人 + CPU 対戦
- YouTubeリストURLから、設定枚数の半分に相当する動画IDをランダム追加
- YouTube Shorts URL / 通常動画URL / 動画IDの追加
- Photos / Files からの動画追加
- YouTube公式 iframe Player による全画面再生
- ローカル動画の AVPlayer 再生
- 指定秒数再生後に盤面へ復帰
- 「みんなで対戦パス」のStoreKit 2購入・復元導線
- Game Center認証、友だち招待、近くの人とのマッチ作成導線
- Game Centerのデバッグログ表示モード
- ホストが選んだYouTubeソースとカード配置をGameKitで送信するオンライン初期化ペイロード
- 初期化ペイロード受信後、全参加者が同じカード配置でゲーム画面へ遷移
- 手番プレイヤーのカード選択をGameKitで送信し、参加者側でも同じカードを開いて再生
- 再生中に届いたオンラインカード選択イベントはキューに入れ、再生終了後に順番通り反映
- ターン結果はホストが確定し、参加者はホストから届いた結果でカード状態・スコア・次の手番を同期
- オンライン対戦から戻るときはGameKitのマッチ接続を切断
- ホストが退出または切断した場合、そのオンライン対戦は終了として扱い、参加者はホーム画面へ戻ります。
- ホスト以外の参加者が退出した場合は、退出済みとして表示し、選択途中のカードを戻して残りの参加者へ手番を進めます。
- 非ホスト端末は、ホストが確定した退出同期だけを正式反映します。
- ホストはターン確定後や退出同期後に状態スナップショットを送信でき、参加者側はカード状態・スコア・接続中プレイヤー・現在手番を再同期できます。
- 参加者側でカード選択やターン結果を反映できない場合は、ホストへ状態再同期を要求し、ホストが最新スナップショットを送り直します。
- オンライン対戦中は「あなたの番」「相手の操作待ち」「同期中」などの状態を盤面上部に表示します。
- 参加者が1人だけになった場合、ホストがオンライン対戦終了を通知して全員をホーム画面へ戻します。

通信対戦のテスト方法
--------------------

App Store Connect の本番設定を除き、以下の手順で実機確認します。

1. 2台以上のiPhone/iPadを用意します。シミュレータだけではGame Centerの招待・友人マッチングの実動作確認には不十分です。
2. 各端末で別々のApple Account / Game Centerアカウントにサインインします。同じGame Centerアカウントを複数端末で使うと同一プレイヤーIDとして扱われ、手番・スコア同期の検証ができません。
3. Xcodeから各端末へ同じビルドをインストールします。
4. ホスト端末ではStoreKitローカル設定またはSandbox/TestFlightで「みんなで対戦パス」が購入済みになる状態を作ります。招待される端末では購入不要です。
5. ホスト端末でYouTubeリストURLまたは複数のShorts URLを取得し、「友だちを招待」からGame Center招待を送ります。近距離検出を確認する場合は「近くの人と対戦」を使用します。
6. 参加端末で招待を受け、全端末が同じカード配置でゲーム画面に入ることを確認します。
7. 手番、動画再生、ターン結果、スコア、カード取得アニメーションが全端末で一致することを確認します。
8. 参加者の1人が戻る操作やアプリ終了で退出した場合、残りの参加者へ手番が進むことを確認します。
9. ホストが退出した場合、または参加者が1人だけになった場合、オンライン対戦が終了してホーム画面へ戻ることを確認します。

ローカルで確認する主な異常系
----------------------------

- ホストだけが「みんなで対戦パス」を持っている場合に部屋を作成できること。
- パス未購入端末はホストになれず、招待参加は購入なしで可能なこと。
- YouTubeソースが2件未満の場合、オンライン対戦を開始できないこと。
- 再生中に別端末の操作が届いた場合、再生終了後に順番通り反映されること。
- 通信順序や状態にずれが出た場合、参加者がホストへ再同期を要求し、ホストのスナップショットで復帰できること。
