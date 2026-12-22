# JBot 技術手冊｜從室內空間感知到移動機器人

**期末報告、簡報與後續實驗的共用底稿**　·　2026-12-13　·　專案 `jetbot`　·　基底 `7631a0b` 加當日工作區未提交內容

> 研究題目尚未定案。這份文件用「把一次相機偵測變成可解釋、可回看的空間觀測」串起各模組。可直接取用圖、技術定義與流程。所有數字先辨認是設定、推算、模擬或量測。現階段沒有足夠資料宣稱整車已能自主找到指定人物、避障抵達或完成比賽。

| 取用目的 | 章節 | 可以回答 |
|---|---|---|
| 三分鐘提案 | 1、8 | 做什麼、誰負責、貢獻如何驗證 |
| 通訊與後端 | 2、7、附錄 A–B | 誰發資料、誰保存、漏包怎麼補、每個欄位怎麼解讀 |
| 感測與視覺 | 3、4 | 手機如何把影像、姿態、深度和語意對齊 |
| 移動與互動 | 5、6 | 誰有控制權、輪子怎麼校正、預覽怎麼避障 |
| 接車與報告 | 7、8、附錄 C | 如何搭環境、安排對照實驗、更新證據與製作投影片 |

**章節導覽**

- [1. 系統全貌與問題定義](#chapter-1)
- [2. 通訊、同步與後端](#chapter-2)
- [3. iPhone 如何從一張影像建立可用的空間資訊](#chapter-3)
- [4. 電腦視覺與尋人尋物](#chapter-4)
- [5. JetBot 車端如何把移動要求變成左右輪動作](#chapter-5)
- [6. Dashboard 地圖、控制、搜尋與導航預覽](#chapter-6)
- [7. 部署、流量與驗證](#chapter-7)
- [8. 期末報告與後續研究設計](#chapter-8)
- [附錄 A　全部 topic 一覽](#chapter-a)
- [附錄 B　線上資料字典](#chapter-b)
- [附錄 C　持續更新與實驗紀錄](#chapter-c)

**證據標籤**　「實作」表示目前工作區有可追溯的程式路徑。「測試」只涵蓋註明的環境。「示範」包含合成資料、照片或腳本事件。「推估」有可替換的假設。「規劃」尚待實作或硬體驗收。後續讀者若只收到這一份檔案，可用章節和圖號引用。反引號中的檔案位置從專案根目錄起算。

<a id="chapter-1"></a>

## 1. 系統全貌與問題定義

### 1.1 先用一次尋物說明

假設使用者問「剛才在哪裡看到背包？」掃描階段先取得房間邊界和大件家具。定位成功後，在一張相機影像裡找到背包的方框。若同一時間有深度與有效相機姿態，手機能估算背包表面在房間的位置。瀏覽器把觀測放在對應房間，連同觀測時間交給人判斷。使用者還能選擇途經點，在地圖和手機上檢查候選路線。

這條流程有三個獨立問題。「有背包」是類別偵測，「這是我的背包」需要個體比對，「車子能安全到達它附近」還需要可通行證據、控制閉環與實車測試。背包的位置常在障礙物表面，未來應產生靠近它的可達停靠點，不能直接把物件中心送給馬達。

**圖 1A　裝置、程序與資料擁有者｜實作拓撲**

```mermaid
flowchart TB
  subgraph Phone["iPhone ｜ Swift 6"]
    S["相機、深度、ARKit 姿態"] --> P["JBotSpatial 與 RoomPlan"]
    S --> D["JBotPerception 與 Core ML"]
    P --> L["本機地圖庫與 AR HUD"]
    P --> C["JBotSync"]
    D --> C
  end
  subgraph Host["Mac、伺服器或車端"]
    H["單一同步 Hub"] <--> K["指定 state 的 protobuf 檔"]
    H --> F["提供 Dashboard 靜態檔"]
  end
  subgraph Car["JetBot"]
    A["Python agent 與控制權"] --> G["逾時、限幅、急停"]
    G --> M["馬達介面與左右輪"]
  end
  C <-->|"WebSocket 與可選 UDP"| H
  H <-->|"命令、姿態、回報"| A
  F --> B["瀏覽器｜地圖、搜尋、遙控、路徑預覽"]
  B <-->|"WebSocket"| H
  H <-->|"選用影像與偵測結果"| I["Python inference｜YOLO26"]
  M -.->|"移動改變下一次觀測"| S
```

手機、車端與瀏覽器都是主動連入的客戶端。Hub 位於一台主機上，負責轉送和部分狀態保存。瀏覽器下載網頁後在使用者裝置上運算。圖中虛線代表現實世界的因果關係，不代表已具備自動追蹤路線的軟體。

| 子系統 | 主要入口與可替代邊界 | 停止時的影響 |
|---|---|---|
| 手機 | `ios/App/JBotApp.swift`、`ios/Packages/JBotKit`。真實與模擬空間工作階段共用介面 | 姿態、即時觀測中斷。Hub 的已保存房間仍可能顯示 |
| 同步 | `hub/src/jbot_hub/app.py`、`pylib/src/jbot_client` | 失去跨端資料和遠端控制，車端獨立檢查收令逾時 |
| 車端 | `robot/src/jbot_robot`。可換模擬馬達 | 仍能看圖，無法藉由瀏覽器直接操作硬體 |
| 推論 | `inference/src/jbot_inference`、`JBotPerception/Detector.swift` | 伺服器模式失效，手機端模型是可選方案，需確認目前設定 |
| 操作端 | `dashboard/src`。網頁與 Hub 可分開開發 | 失去該頁面的規劃、遙控與訂閱。手機仍能在開啟深度時記錄 |
| 契約 | `contracts/proto/jbot/v1`、`contracts/topics`、`tools/gen_topics.py` | 型別、欄號或語意不相容會造成跨版本錯讀 |

### 1.2 同一個房間有多種表示

| 表示 | 主要問題 | 資料形態與保存邊界 |
|---|---|---|
| ARWorldMap | 我回到原房間了嗎 | 裝置端原生重定位資料。無法從一張平面圖還原 |
| RoomPlan 語意底圖 | 牆、門、家具約在哪 | 結構、尺寸、類別、姿態。以 RoomMap 同步，允許人工命名 |
| ARKit Mesh | 手機畫面看到什麼曲面 | 原生重建網格，由手機呈現，不逐三角形上傳 |
| 深度取樣與體素 | 最近哪些地方量到表面 | 軸向深度投影成 5 cm 格，依場景與追蹤工作階段更新，按需同步 |
| 偵測與觀測 | 何時在哪裡看到什麼 | 2D 框可沒有深度。有位置時才建立房間觀測。搜尋有自己的時效限制 |
| 路線 | 依目前資訊可以怎麼走 | 使用者途經點、計算後路徑、車身尺寸、阻擋與未知區段，屬於預覽 |

**圖 1B　從感測到可解釋的搜尋結果｜資料條件**

```mermaid
flowchart LR
  R["房間掃描"] --> B["底圖與名稱"]
  R --> W["本機世界地圖"]
  W --> T{"已在同一房間定位？"}
  F["相機影格"] --> O["類別、框、信心值"]
  F --> Z["同影格深度與相機變換"]
  O --> Q{"時間、房間、深度皆有效？"}
  Z --> Q
  T --> Q
  Q -->|"是"| X["3D 表面觀測與時間"]
  Q -->|"否"| Y["只保留可用的 2D 結果"]
  B --> V["地圖查詢與候選位置"]
  X --> V
  Z --> U["獨立的體素記憶"]
  U --> N["路徑檢查"]
  B --> N
```

### 1.3 報告中常見名詞與界線

- **VIO、IMU、SLAM**。IMU 泛指慣性感測單元，包含加速度與角速度量測。Apple 說明 ARKit 世界追蹤會結合影像特徵與裝置動作資料。專案使用 ARKit 估計的姿態，未自行實作原始 IMU 積分、回環最佳化或完整 SLAM 後端。將技術貢獻放在座標對應、重定位工作流程和跨端使用。[Apple 世界追蹤](https://developer.apple.com/documentation/arkit/understanding-world-tracking) · [Core Motion 直接取樣介面供對照](https://developer.apple.com/documentation/coremotion/cmmotionmanager)
- **LiDAR 與語意**。深度提供幾何距離。RoomPlan 提供結構化房間，YOLO 提供影像類別。三者的分類粒度、更新頻率和生命週期各自不同。[Apple sceneDepth](https://developer.apple.com/documentation/arkit/arframe/scenedepth) · [RoomCaptureSession](https://developer.apple.com/documentation/roomplan/roomcapturesession) · [ARWorldMap](https://developer.apple.com/documentation/arkit/arworldmap)
- **BEV、Mesh、Voxel、3D Gaussian Splatting**。BEV 是俯視視角，Mesh 用頂點與面表達表面，Voxel 用空間格表達觀測。專案未實作高斯潑濺訓練或渲染。若未來追求寫實回放，應與碰撞判定使用的幾何資料分開評估。
- **API** 在本專案有三層。作業系統框架提供感測、影像和運算，包內介面隔離硬體，跨程序功能由具型別的 topic 表達。`/sync` 承載二進位訊息，讀取網頁的 HTTP 請求不等同於車輛控制 API。

<a id="chapter-2"></a>

## 2. 通訊、同步與後端

### 2.1 從資料契約到收件人

`contracts/proto/jbot/v1/*.proto` 定義 protobuf v3 資料形狀與數字欄號，`contracts/topics/*.yaml` 宣告名稱、種類、訊息型別、擁有者和是否落盤。`just gen` 透過 buf 和 `tools/gen_topics.py` 產生 Python、Swift、TypeScript 可引用的契約。傳輸時先序列化業務訊息為 payload，再包進 `jbot.v1.Frame`。每則 WebSocket binary message 或 UDP datagram 各含一個 Frame。附錄 A 列出完整業務目錄，附錄 B 提供線上格式。

| 機制 | 誰接收 | 遺失或重連時的含義 |
|---|---|---|
| state | 訂閱者收到最新整份值。新訂閱立即回放已有值 | 只對 `persist: true` 落盤。重播不等於存在歷史版本或已被硬體接受 |
| stream | 及時訂閱者只需最新樣本，Hub 對同一來源同一 topic 拒收倒退或重複的 seq | 沒有歷史回放。增量地圖自行加 revision 和快照修復 |
| command | 由一個 Serve 端點回覆，回傳 ok 或 error | 斷線、超時或無服務要分辨。收到啟動成功仍應追蹤後續狀態 |

特別容易誤讀的例子是 `drive/command`。它是需要持續更新的 **stream**。`control/estop` 與 `calibration/start` 才走 Call/Reply。`owner: any` 表示通訊層允許多種角色發表，車端仍須檢查目前控制權。

**圖 2A　連線、授權、訂閱與重播**

```mermaid
sequenceDiagram
    participant C as 手機或 Python 客戶端
    participant D as Bonjour 或 mDNS
    participant H as Hub
    participant R as 車端 agent
    opt 未指定固定地址
        C->>D: 查詢 _jbot._tcp
        D-->>C: 主機、埠、path、udp、auth
    end
    C->>H: 建立 WebSocket /sync 並送 Hello
    alt 權杖不符
        H-->>C: 關閉 4001
    else 接受
        H-->>C: Welcome 含工作階段識別與 UDP 埠
        C->>H: Subscribe
        H-->>C: 回放已有的 state
        R->>H: 已連線後 Serve 指定命令
        opt 有啟用 UDP
            C->>H: AttachDatagram 定期更新地址綁定
        end
        C->>H: TimeSync 本地送出時間
        H-->>C: 原時間與 Hub 時間
        H-->>C: hub/presence 更新
    end
```

`hub/src/jbot_hub/app.py` 組裝 Starlette、WebSocket、靜態網頁與服務生命週期。預設綁定所有介面，TCP 8765，UDP 預設同埠，`--udp-port 0` 停用。`discovery.py` 透過 zeroconf 公告 `_jbot._tcp`，TXT 帶路徑、UDP 埠、授權模式。mDNS 通常限定同一區域網路，跨網段或場地隔離時直接指定地址。Python `--hub auto` 尋找相容服務，手機在 Keychain 依 Hub 保存權杖。網頁可由 URL fragment 取得權杖後去掉該片段，保存於 localStorage。投影片與展示錄影要遮蔽憑證。

`Hello` 報角色與名稱，Hub 比對共用權杖後重寫交付用的 Sender。這能避免一般客戶端任填每筆訊息的來源，但持有相同權杖者仍可聲明角色。預設區網部署沒有 TLS，適合受控網段。`Welcome.session_token` 是 UDP 位址綁定用的暫時值，和登入權杖分開。`hub/presence` 列出連線時間、角色、名稱與最佳 RTT。上線只證明建立連線，無法代替定位有效、模型就緒或輪子已接地。

### 2.2 逐跳傳輸與流量控制

**圖 2B　每次傳送都重新判斷傳輸方式**

```mermaid
flowchart TD
    A["發布者將 payload 包成 Frame"] --> B{"state 或 command？"}
    B -->|"是"| W["WebSocket 有序傳送"]
    B -->|"否"| C{"手機 surface_update？"}
    C -->|"是"| S["獨立最新一筆佇列，走 WebSocket"]
    C -->|"否"| D{"有 UDP 通道且整個 Frame 不超過 1200 B？"}
    D -->|"是"| U["UDP 發送"]
    D -->|"否"| L["WebSocket 串流"]
    W --> H["Hub 驗證角色、型別與序號"]
    S --> H
    U --> H
    L --> H
    H --> P["重設 Sender 與 topic 交付序號，排除來源"]
    P --> Q{"對每位訂閱者，串流大小合格且綁定仍有效？"}
    Q -->|"是"| O["UDP"]
    Q -->|"否"| T["WebSocket，瀏覽器走此路徑"]
```

- `hub/src/jbot_hub/sync/hub.py` 的 `_publish` 使用來源連線的序號丟掉舊串流，`_stamp` 另給整個 topic 遞增序號。`_dispatch` 略過原發布連線，故 UI 不應等待 Hub 把自己的寫入原樣送回。應用層的 `frame_id`、`revision` 與傳輸 `seq` 各有用途。
- `transport/ws.py` 的 `_Outbox` 對每個 stream topic 只存一筆未送資料，替換內容並維持原排隊位置。有序項上限 1,024，讀取停滯可觸發 1008 關閉。這能控制記憶體，無法消除 TCP 上已送出資料的重傳等待。
- `transport/udp.py` 經 asyncio DatagramProtocol 收送。Hub 綁定有效期 5 秒，無效位址送來的 Publish 被忽略。iOS 約每 2 秒重新 Attach，Python 約每秒。UDP 遺失不會逐包重傳，通道可用卻單向丟包時也無法保證自動補送。
- `JBotSync/SyncClient.swift` 分開處理一般訊息、大型樣本、地圖更新、UDP。手機傳入 Hub 的地圖走獨立最新一筆 WebSocket 佇列，避免大快照和小差分切換通道。各佇列仍共用連線。瀏覽器可用 `Subscribe.remove_streams` 撤掉目前不看的串流，已在途資料可能仍到達。
- `sync/store.py` 以 topic 路徑保存 .pb，暫存檔寫入、flush、fsync 後 replace。恢復的資料沒有原連線身分。全量 state 的並發修改可能互相覆蓋，更新設定時應保留未修改欄位。

### 2.3 命令、時鐘與失效判讀

**圖 2C　一次校正請求的兩種完成條件**

```mermaid
sequenceDiagram
    participant U as 操作者
    participant H as Hub
    participant A as 車端
    U->>H: Call calibration/start，客戶端 call_id
    alt 無服務
        H-->>U: Reply 失敗
    else 車端已 Serve
        H->>A: 置換 call_id 並附上 Sender
        A-->>H: Reply 接受或拒絕
        H-->>U: 恢復原 call_id
        opt 接受後執行
            A->>H: calibration/status 與觀測
            H-->>U: 顯示進度、終態與結果
        end
    end
```

同角色及名稱重新 Serve 可接管舊連線，另一身分爭用相同命令會遭拒，衝突代碼 4009。重連須重新訂閱、Serve、綁定 UDP 和對時。呼叫逾時只表示本端沒及時收到答案，涉及移動時先查狀態，不盲目重送。

`pylib/src/jbot_client/clock.py` 以本地單調時鐘送出 t₀、收到 t₁，Hub 回傳時間 H。估計 RTT = t₁ − t₀，偏移 = H − (t₀ + t₁)/2。Python 在最近 8 次取 RTT 最短的樣本，約每 5 秒對時。iOS 約每 2 秒對時。相機擷取、校正排程用 Hub 時基的 Unix 奈秒，持續時間與逾時用單調時鐘。單向延遲不對稱會帶來偏差。presence 中的最佳往返時間無法代表壅塞時 p95，也不能代表相機到螢幕的總延遲。

### 2.4 漏一筆仍能修復的體素同步

**圖 2D　正常增量、漏版、斷訂閱與恢復｜序號為教學例**

```mermaid
sequenceDiagram
    participant P as 手機 SurfacePublisher
    participant H as Hub
    participant B as Dashboard
    B->>H: surface_interest，needs_snapshot
    H->>P: 訂閱需求
    P->>H: session A，revision 10，完整格集合
    H->>B: snapshot
    P->>H: revision 11，增加和移除
    Note over H,B: 假設未送出的 11 被較新資料取代
    P->>H: revision 12，差分或心跳
    H->>B: revision 12
    B->>B: 發現缺版，撤下副本並停止信任
    B->>H: 下次續訂要求快照
    H->>P: needs_snapshot
    P->>H: revision 13，完整替換
    H->>B: 重建副本
    Note over P,B: 無需求超過租期後停止傳送，手機仍在本機整合
```

若原集合為 {A,B}，下一筆移除 A、加入 C，結果為 {B,C}。若下一筆只寫「加入 D」而前一筆遺失，直接套用將得到錯誤的 {A,B,D}。因此快照要整份替換，差分只能接在同一 session 的連續版本後面。**收到心跳只能證明串流還活著，不能證明每一格仍然可通行。**

<a id="chapter-3"></a>

## 3. iPhone 如何從一張影像建立可用的空間資訊

**本章要回答的問題**　車子轉過一個彎，手機看見的椅子還在原來的位置嗎？要回答這個問題，系統得同時知道相機在哪裡、相機看向哪裡、椅子距相機多遠，以及這一筆觀測屬於哪個房間和時間。JBot 把這幾項資訊分成不同資料產品，分別用於定位、顯示、同步與推論。

以下描述工作樹中的實作。除 `ios/App/`、`ios/project.yml` 與測試目錄外，本章 Swift 路徑均相對於 `ios/Packages/JBotKit/Sources/`。更新頻率與閾值來自程式，實際延遲、精度、功耗與幀率待實機量測。

### 3.1 由 App 組裝的單一感測管線

`ios/project.yml` 是 XcodeGen 專案來源。App 使用 Swift 6、SwiftUI，部署目標為 iOS 26 起。Swift Package Manager 在 `ios/Packages/JBotKit/Package.swift` 定義依賴。畫面功能透過共用模組和閉包合作，由 `ios/App/JBotApp.swift` 的 `RootView` 持有長生命週期物件。這能讓設定頁或小地圖消失時，底下的定位與連線工作繼續。

| 模組 | 在系統裡做的事 | 追程式的起點 |
|---|---|---|
| JBotSpatial | 持有後鏡頭、座標與地圖，提供實機及模擬輸入 | `SpatialSession.swift`、`ARKitSpatialSession.swift`、`SimulatedSpatialSession.swift` |
| JBotMap | 把房間、相機、地板路線轉成視圖幾何與材質 | `RoomGeometry.swift`、`RoomMap3DView.swift`、`FloorRoute.swift` |
| JBotContracts、JBotSync | 產生的 Protobuf 型別、連線與命令、時間換算、控制狀態 | `Generated/`、`HubConnector.swift`、`SyncClient.swift`、`RobotControl.swift` |
| JBotPerception | 取用同一批相機影像，管理本機和遠端偵測 | `Perception.swift`、`Detector.swift` |
| JBotDesign | 共用手勢、材質、旋轉偏好與回饋 | `EdgePanel.swift`、`Tokens.swift`、`OrientationLock.swift` |
| FeatureHome、FeatureScan | 即時畫面、相機調整、地圖、定位提示、掃描和房間管理 | `HomeView.swift`、`HomeModel.swift`、`ScanFlowView.swift`、`RoomMapsView.swift` |
| FeatureSidebar、FeatureSettings、FeatureCalibration | 控制中心、急停、輪組診斷、Hub 與參數、校正預約和結果 | `ControlCentrePanel.swift`、`RobotDiagnostics.swift`、`SettingsView.swift`、`CalibrationModel.swift` |

**圖 3A　從後鏡頭到多個消費端。** 實線分支表示資料去向，兩個後鏡頭來源互斥。每個消費端可以有自己的更新節奏。

```mermaid
flowchart TD
  Boot["JBotApp 選擇 SpatialSession"] --> HW{"實機或模擬器"}
  HW -->|實機| Owner["ARKitSpatialSession 仲裁後鏡頭"]
  HW -->|模擬器| Sim["腳本姿態、合成深度、內附照片"]
  Owner -->|追蹤| AR["ARSession 與 ARFrame"]
  Owner -->|暫停追蹤後| AV["AVCaptureSession 與 CMSampleBuffer"]
  AR --> Bridge["ARSessionBridge 分離影像、姿態與事件"]
  AV --> Bridge
  Bridge --> Pose["DevicePose 最新值"]
  Bridge --> Frame["CameraFrame 最新值"]
  Bridge --> Evt["狀態變更事件依序處理"]
  Sim --> Pose
  Sim --> Frame
  Pose --> Map["2D / 3D 地圖與軌跡"]
  Pose --> Pub["PosePublisher 更新 Hub"]
  Frame --> AI["偵測與鏡頭髒污檢查"]
  Frame --> Picture["3D 相機視錐貼圖"]
  Evt --> UI["主執行緒更新提示"]
  AR --> HUD["當前影像與 Mesh 在 Metal 合成"]
  AR --> Worker["低頻深度取樣與體素記憶"]
  Worker -->|有效訂閱| Hub["快照或差分"]
```

- `RootView.task` 分別啟動 Hub 搜尋與連線、機器人狀態、空間工作階段、姿態、房間圖、AI 與表面資料發布。連線時設定 `UIApplication.shared.isIdleTimerDisabled` 防止自動鎖屏。沒有依此取得任意背景持續拍攝能力。
- `ARSessionBridge` 在專用的 `DispatchQueue` 收到 `ARSessionDelegate.session(_:didUpdate:)`。它以 `Mutex` 保護追蹤狀態、房間、畫面旋轉角和遞增影格 ID。狀態改變經事件流依序交給 `@MainActor`。影像及姿態則走 `Broadcast`，各訂閱者使用 `AsyncStream.bufferingNewest(1)`，運算落後時跳到最新資料。
- `CameraFrame` 用 `CVReadOnlyPixelBuffer` 保留感測器原始方向的全範圍雙平面 YCbCr 4:2:0 影像與可選內參。取用方應盡早縮放到自己的緩衝區並釋放來源，避免耗盡相機池。影像有人訂閱才建立。已對準房間時，影格亦可附同次拍攝的深度供物件定位。這條取樣路徑與每秒最多五次的體素同步迴圈分開，評估 CPU 成本時兩者都要算。
- `ARFrame.timestamp` 與 `ProcessInfo.systemUptime` 相減取得拍攝距今多久，再換成 `Date`。發布時透過 `HubClock.hubTime(at:)` 轉為 Hub 時間。連線中 `ios/App/PosePublisher.swift` 將傳送間距限制在至少 30 ms，60 Hz 來源通常約每兩幀傳一次。重新傳送舊姿態不得把擷取時間刷新成現在。

### 3.2 ARKit、IMU 與三種不同的狀態

**視覺慣性里程計（VIO）** 把連續畫面裡的視覺特徵變化和裝置運動資訊合併，估計三軸位置與三軸旋轉。IMU 指慣性量測單元，加速度計與陀螺儀分別提供加速度相關量與角速度。ARKit 內部執行視覺與慣性融合，JBot 讀取其估計結果。專案未直接用 `CMMotionManager` 讀原始 IMU、沒有自製慣性積分器，也無法從相機 FPS 反推 IMU 取樣率。這項分工可對照 [Apple 的世界追蹤原理說明](https://developer.apple.com/documentation/arkit/understanding-world-tracking)。

| 狀態層 | 要回答的問題 | 程式如何判斷 |
|---|---|---|
| `SessionState` | 相機管線能否工作？ | 啟動、執行、中斷、無權限、不支援及錯誤。先查 `ARWorldTrackingConfiguration.isSupported` 和 `AVCaptureDevice.authorizationStatus(for: .video)`，必要時才請求授權 |
| `TrackingState` | 當前姿態能否放到指定房間？ | `TrackingStateMachine` 結合相機追蹤品質與載入的地圖是否已配對。沒有房間仍可有暫時座標 |
| `MappingStatus` | 新建立的世界圖能否保存？ | `ARFrame.worldMappingStatus` 分成未就緒、有限、延伸中及已建圖，掃描進入 review 且為 extending 或 mapped 才允許儲存 |

**圖 3B　載入舊地圖與保存新地圖走不同路徑。** 載入時可能還會收到重設前的最後一張正常影格，所以程式要求先見到重設跡象。

```mermaid
stateDiagram-v2
  [*] --> NoMap
  NoMap --> AwaitReset: 載入 initialWorldMap
  AwaitReset --> AwaitReset: 仍收到 normal
  AwaitReset --> Matching: 觀察到非 normal
  Matching --> Tracking: 首次恢復 normal
  NoMap --> Tracking: 掃描保存成功且相機正常
  Tracking --> Matching: 相機回報 relocalizing
  Tracking --> Limited: 追蹤品質降低
  Limited --> Tracking: 恢復 normal
  Tracking --> Paused: 切入純相機模式
  Paused --> AwaitReset: 回到追蹤且有可用房間圖
  Paused --> NoMap: 無有效房間圖
  Tracking --> NoMap: 停用地圖或開始新掃描
```

`AwaitReset`、`Matching` 為圖中拆開的內部階段，對外都顯示重新定位中。實作還會區分初始化、移動過快和特徵不足。中斷時 `sessionShouldAttemptRelocalization` 回傳 true，允許嘗試找回原座標。`FeatureHome/SpatialStatusViews.swift` 等待約 12 秒才提供較積極的定位協助，成功時觸發觸覺回饋。重新定位期間 `HomeModel` 清掉畫面上的舊位置與軌跡。重新載入既有地圖和建立新掃描是兩個不同操作。

### 3.3 掃房間、存檔與再次對準

**圖 3C　RoomPlan 產生房間語意，ARWorldMap 保存重定位線索。** 兩者依賴同一個 ARSession，因而可共用座標。

```mermaid
sequenceDiagram
    participant U as 操作者
    participant S as ARKitRoomScan
    participant A as ARSession
    participant R as RoomPlan
    participant D as RoomMapStore
    participant H as Hub
    U->>S: 新增房間
    S->>A: 清舊錨點並重設追蹤
    S->>R: RoomCaptureView 共用 ARSession
    loop 掃描途中
        R-->>S: 房間元素與移動指引
        S->>A: 每 250 ms 查詢建圖品質
    end
    U->>S: 結束掃描
    S->>R: stop 且不暫停 ARSession
    R-->>S: CapturedRoomData
    S->>R: RoomBuilder 產生 CapturedRoom
    alt review 且建圖品質足夠並確認儲存
        S->>A: getCurrentWorldMap
        A-->>S: 封存定位圖
        S->>D: 暫存目錄寫入後整批移入
        D-->>S: 啟用新房間
        S->>A: 沿用當前座標
        S-->>H: 發布使用中房間和圖庫配置
    else 使用者取消
        S->>A: 重新啟用先前房間
    end
```

1. `RoomCaptureSession.isSupported` 決定裝置能否掃房。新掃描設定水平與垂直平面偵測，支援時開 `.meshWithClassification` 及 `.sceneDepth`。一般即時 Mesh 使用 `.mesh`。請求分類不代表網頁會收到每個三角面的類別。
2. `RoomCaptureSession.Configuration.isCoachingEnabled` 開啟引導。委派方法更新牆、開口與物件數量，提示靠近、退後、慢移、補光或紋理不足。`stop(pauseARSession: false)` 後，以 `RoomBuilder(options: [.beautifyObjects]).capturedRoom(from:)` 產生結構。儲存出錯回到 review，可重試。
3. `RoomMapBuilder.swift` 輸出牆、門、窗、開口、地板。地板還可帶多邊形，局部角點以元素矩陣轉至世界座標。現有轉換沒有獨立天花板類別。家具取類別、中心姿態與局部寬高深，正規化旋轉矩陣的基底後轉成四元數。椅子呈盒狀源於這種幾何表示，語意標籤仍可為 `chair`。
4. 已映射的物件為收納、冰箱、爐具、床、水槽、洗烘衣機、馬桶、浴缸、烤箱、洗碗機、桌、沙發、椅、壁爐、電視及樓梯，另有未知類別。分區標籤含客廳、餐廳、臥室、衛浴、廚房和未辨識，附中心點。這份靜態掃描不會因為另一個即時偵測框移動就自動改寫。
5. `RoomMapStore.swift` 在 `Application Support/RoomMaps/<UUID>/` 保存四種檔案。先寫入 staging 目錄，再整體搬入正式位置。讀取時檢查 UUID。舊版配置若欠缺分區及多邊形，可從本機 RoomPlan JSON 補回，地板筆數需相符。

| 檔案 | 內容與用途 |
|---|---|
| `map.json` | UUID、名稱、建立時間，重新命名用原子寫入 |
| `worldmap.arexperience` | `NSKeyedArchiver` 啟用 secure coding 封存 ARWorldMap，回來時指定類別解封並設為 `initialWorldMap`。這是序列化型別約束，不能據此宣稱檔案已加密 |
| `layout.pb` | Protobuf 房間幾何，供跨平台顯示 |
| `room.json` | RoomPlan 的 CapturedRoom，只有取得原始掃描時才有 |

`ios/App/RoomMapPublisher.swift` 透過 `Observations` 監看使用中配置及整個圖庫。停用地圖會發布空配置，重連後重發。發布圖庫前核對清單與硬碟，避免用殘缺快照覆蓋完整資料。跨端分享的房間幾何不含 ARWorldMap，從 Dashboard 看到房間不等於另一支手機已能在該房間定位。

### 3.4 內參、座標與深度如何對齊

- `ARWorldTrackingConfiguration.worldAlignment = .gravity`。使用公尺、右手系、世界 +Y 朝上，地板投影取 XZ。相機在感測器橫向座標中看向 −Z。重力能決定垂直方向，水平朝向仍依房間座標，不能當成地理正北。
- `ARCamera.transform` 是相機到世界的 4×4 齊次矩陣。第 4 欄前三項為平移，旋轉用 `simd_quatf` 表示。姿態描述相機光心，若要估車軸中心，還需要手機與車身的安裝外參。切換橫直畫面只改顯示座標。
- `ARCamera.intrinsics` 提供像素焦距 fx、fy 和主點 cx、cy。`CameraLens` 所用水平視角為 `2 × atan(W / (2 × fx))`，垂直視角以 H、fy 同理計算，單位為弧度。
- `DepthGrid.unproject` 將取樣中心映回相機影像像素 (u,v)。軸向深度 d 的相機點為 `((u−cx)d/fx, (cy−v)d/fy, −d, 1)`，再乘相機到世界矩陣。舉例，主點量到 2 m 且相機矩陣為單位矩陣時，點在世界 (0,0,−2)。斜向點到鏡頭的直線距離通常大於 d。
- `DepthGrid.position(in:)` 在旋轉至正向的偵測框中，寬、高各縮到中間一半，要求至少三個有效樣本，以中位深度沿框中心反投影。這是可見表面的估計，背景穿透、遮擋與細小物件都可能造成誤差。

**圖 3D　同一個畫面有三種幾何表示。** 高頻顯示、低頻取樣及房間掃描各自解決不同問題。

```mermaid
flowchart LR
  F["ARFrame"] --> C["capturedImage 與 displayTransform"]
  F --> M["ARMeshAnchor 局部頂點、索引、變換"]
  F --> D["sceneDepth 與 confidenceMap"]
  C --> G["Metal 相機底圖"]
  M --> P["依 UUID 保留三角面片"]
  P --> V["用最新姿態重投影"]
  D --> O["逐片元遮擋比較"]
  V --> O
  G --> HUD["手機即時合成"]
  O --> HUD
  D --> L["33 × 25 格低頻取樣"]
  L --> W["反投影到世界座標"]
  W --> S["5 cm 體素與觀測記憶"]
  S --> B["Dashboard 地圖圖層"]
  F -->|掃房期間共用座標| R["RoomPlan 語意元素"]
  R --> A["可保存房間配置"]
  A --> B
```

### 3.5 為什麼手機可以隨手轉動而不重建整張網格

`JBotSpatial/CameraFeedView.swift` 由 `MTKView` 取當前 ARFrame，依裝置介面方向與 viewport 呼叫 `displayTransform`，取逆矩陣把畫面座標對回感測器。`CVMetalTextureCacheCreateTextureFromImage` 讓 GPU 取用亮度、色度和可用的深度紋理。相機底圖與 Mesh 在同一個繪製流程中對齊。

| 處理步驟 | 實作與目的 |
|---|---|
| 讀取原生網格 | `DepthRenderer.Patch` 使用 ARMeshAnchor 既有的 Metal 頂點和面索引緩衝區，讀取 offset、stride、16 或 32 位索引以及局部變換。每隔至少 0.2 秒更新一次面片集合，每次繪製仍用當前相機矩陣 |
| 減少閃爍 | `MeshPatchHistory` 依 UUID 固定繪製順序，更新時淘汰距最後觀測達 0.36 秒的面片。支援原生 Mesh 時短暫缺片不切換至粗網格。這個顯示緩衝與下一節的障礙記憶獨立 |
| 備援幾何 | 缺少原生重建能力但有深度格時，`DepthMesh` 將相鄰四點按較連續的對角線分成兩個三角形。頂點缺失或深度跨度達 `max(0.12 m, 近端深度 × 10%)` 就略過，以免跨越物件輪廓連出虛假表面 |
| 視覺遮擋 | `DepthMesh.clipFromCamera` 建立投影，近遠裁切為 0.05、6 m。`DepthRenderer` 使用 memoryless 深度附件與深度測試。`DepthShader` 取四個相鄰實測值，各自比較網格深度後才混合可見度，容差基準為 8 cm 與量測值 5% 中的較大者 |
| 色彩與動畫 | `meshFragment` 由近至遠混合紫、洋紅和橙色，以重心座標畫線和節點，細小三角形降低細節，填色隨距離衰減。掃描揭示動畫約 1.25 秒，支援降低動態效果及降低透明度。顏色表示深度，不能解讀為辨識信心或碰撞機率 |

### 3.6 兩階段空間記憶、刪除判準與重連

**圖 3E　每個舊體素在下一次有效觀測中的去留。** 未看到、被擋住、確認已移走，三者對應不同結果。

```mermaid
flowchart TD
  A["同一房間與追蹤世代的新深度影格"] --> B{"本次仍命中該格？"}
  B -->|是| C["刷新最後觀測時間及清除計數"]
  B -->|否| D{"水平距離超過 3 m 且已達 30 秒？"}
  D -->|是| E["移除舊格"]
  D -->|否| F{"有效射線穿過該格且回波遠逾 10 cm？"}
  F -->|遮擋或無穿透證據| G["保留時間並歸零清除計數"]
  F -->|是| H{"累計連續三次有效反證？"}
  H -->|是| E
  H -->|否| I["累加計數並保留"]
  C --> J["檢查容量並產生差分"]
  E --> J
  G --> J
  I --> J
```

- `ios/App/SurfacePublisher.swift` 在 Depth 開啟時每輪休眠 200 ms，關閉時 500 ms。`SurfaceWorker` actor 負責整合。只有有效訂閱時才傳送，無訂閱或斷網時可繼續本機記憶。切換房間、重設追蹤世代或不符合追蹤條件時會清空。App 重啟後不讀回體素歷史。
- `DepthGrid.sample` 以唯讀方式鎖住 Float32 深度影像，按列跨度讀取 33 × 25 個樣點。忽略可用置信圖中的最低等級，接受 0.2 至 5 m，零值代表未知。`pack` 將世界座標乘 20 後向下取整，分別加偏移 1024、512、1024，以 X 11 位、Y 10 位、Z 11 位合成 UInt32。超出鍵值範圍的點略過，格距 5 cm 不代表誤差僅 5 cm。
- `SurfaceMap.swift` 記錄每格最後命中時間及清除計數。水平半徑 3 m 內免時間淘汰，離開時沿用原來的時間。若格子早已超過 30 秒，移出範圍後下一次有效更新就可能消失。上限 12,000 格，優先保留本輪命中，先淘汰遠處舊格，再淘汰近處舊格。
- `seesBeyond` 將舊格中心轉回相機座標，檢查可能穿過格子的取樣射線及其回波。重複讀取同一有效 ARFrame 時間戳不增加反證次數。整張深度失效時撤回即時副本一次，保留同一追蹤脈絡中的本機記憶。回復後補完整快照。
- 訂閱有效期 6 秒。首份、重新同步、版本耗盡或增刪鍵數大於全部現存鍵數時傳快照，靜態時每 10 次有效更新送心跳。只送格子鍵與版本等欄位，每格的時間與清除計數留在手機。**即時收到封包，不代表所有格子都剛被看到。** 若車子將以此圖自主移動，仍需評估舊地板被新障礙物占據的風險。

### 3.7 相機模式、手動調整與影像品質

| 操作 | 具體 API 與取捨 |
|---|---|
| Tracking 模式 | `ARKitCameraControl` 查 `supportedVideoFormats`，優先 1920 × 1440、60 fps。可用時透過 `configurableCaptureDeviceForPrimaryCamera` 調整。依能力配置 HDR。只重配格式時沿用世界座標 |
| 純相機模式 | 進入時在條件允許時暫存世界圖，暫停 ARKit，再由 `CaptureCamera` actor 啟動 `AVCaptureSession`。透過裝置探索、鏡頭輸入、`AVCaptureVideoDataOutput` 提供格式、變焦和低延遲防手震。設定 `alwaysDiscardsLateVideoFrames`，防手震啟用時可能缺內參 |
| 暫停定位 | 每 500 ms 重送最後姿態，保留原始時間。Swift 的 paused 對外對應 limited。離開純相機模式先停止 AVCapture，再用暫存或磁碟世界圖重定位。若開啟相機失敗亦嘗試恢復追蹤 |
| 曝光、快門 | `DeviceTuning.swift` 先 `lockForConfiguration`，結束解鎖。自動曝光或固定時間，快門取裝置能力與 1/8000 至 1/30 秒的限制。iOS 27 分支還要確認格式支援才用 `autoISO`，其他能手動曝光的裝置以原 ISO × 原曝光時間 / 新曝光時間估算固定 ISO 並裁至範圍。EV 透過 `setExposureTargetBias` 套用 |
| 白平衡、焦點 | 支援自動、鎖定和日光、陰天、陰影、鎢絲、螢光等白平衡，以溫度色調轉 RGB 增益後限制到裝置範圍。焦點可連續自動或鎖定於 0 至 1 的鏡頭位置，此數字不代表公尺。兩種模式分開存入 UserDefaults，啟動先回 Tracking |
| 鏡頭髒污 | `LensSmudgeMonitor` 每輪等待 30 秒後取得一張影格。`FrameScaler` 用 VideoToolbox 像素傳輸與旋轉工作階段、Core Video 緩衝池輸出正向最長邊 512 像素的影像。Vision 的 `DetectLensSmudgeRequest.perform` 信心達 0.8 顯示提示，執行失敗停止監測。這是獨立於物件辨識的品質檢查 |

### 3.8 介面、地圖與 AR 路徑

- **三個版面與兩種擷取模式。** `FeatureHome/HomeView.swift` 的 Camera 是相機加小地圖，Map 是全螢幕地圖，HUD 保留相機和角落控制。切版面不必改變鏡頭所有權。`JBotDesign/OrientationLock.swift` 保存允許方向，請 UIKit 更新支援方向並呼叫 `UIWindowScene.requestGeometryUpdate`，實際可轉方向受系統及裝置限制。
- **控制中心與回饋。** 左緣面板採漸變材質遮罩。連線、設定、校正與地圖由穩定根視圖呈現系統 sheet，新掃描使用 fullScreenCover。`CameraRuler.swift` 把拖動和寫入分開，跨過約 0.58 個刻度才切檔，拖動中約每 100 ms 最多寫入一次。跨檔觸發 selection，重定位成功與急停分別用 success、warning。Depth 與中央公尺讀數可分開控制，讀數使用中心深度樣本，無效顯示破折號。
- **2D 和 3D。** `RoomFloorPlan` 與 `MapViewport` 將 XZ 投到 SwiftUI Canvas。軌跡至少相距 5 cm 才追加，最多 240 點。跟隨可關閉、置中或朝向前方。`RoomSceneAssets` 快取 RealityKit 幾何，`OrbitCamera` 處理繞行、縮放和取景。`CameraPicture` 以 Metal compute 將 YCbCr 寫入 RealityKit 的 LowLevelTexture 供相機視錐顯示。`RoomMapView` 等到 3D 就緒才淡出 2D，約 360 ms 後卸下平面圖。返回 2D 時保留 3D 約 950 ms 讓快速切換可重用，進背景即卸載。
- **路線幾何。** `HomeModel.followRoute` 讀取預覽，要求連線、房間匹配與有效追蹤。與 `depthCheck` 對應的 `activeCheck` 續期有效 5 秒，逾期降為未知，無可用路徑時撤下預覽。`FloorRoute` 接受 2 至 512 個路徑點、最多 24 個途經點，檢查房間邊界及有限數值。用半車寬沿法向量展開，轉角過尖時避免斜接突出。未提供車寬時以 0.18 m 顯示且整體可信度降為未知。
- **相機投影。** `JBotMap/RouteDrawing.swift` 以地板高度、相機逆旋轉、視角及 `CameraViewGeometry` 組成平面投影矩陣，在 5 cm 近裁切面裁剪後才除以齊次深度。`FeatureHome/RouteOverlay.swift` 用 Canvas 疊到相機。此路線為視覺預覽，車身掃掠檢查由規劃端另外計算，不能用畫出的色帶直接推論煞停距離或可通行性。

### 3.9 可以拿什麼當報告證據

| 可重現的範圍 | 證據入口 | 尚待量測 |
|---|---|---|
| 重定位切換、房間轉換及保存 | `ios/Packages/JBotKit/Tests/JBotSpatialTests/` 下的 TrackingStateMachineTests、RoomMapBuilderTests、RoomMapStoreTests | 重複進房成功率、定位時間、弱光漂移 |
| 深度網面與記憶 | 同目錄的 DepthMeshTests、SurfaceMapTests、CameraViewGeometryTests | 轉身重看後的小物件保留率、物件移走後的殘影時間、錯刪率 |
| 地圖和投影 | `ios/Packages/JBotKit/Tests/JBotMapTests/` 下的 FloorRouteTests、MapViewportTests、CameraFrustumTests、OrbitCameraTests、RoomGeometryTests | 真機 AR 對位誤差、旋轉與切換時的掉幀及能耗 |

模擬器用腳本掃描、合成深度及內附照片。可錄製操作流程，圖說應註明模擬。實機可用 Console 的 `JBotSpatial` 子系統追查 Session、Scan、Maps、Relocalization、Camera、CaptureCamera、Depth 與 LensSmudge 記錄。保留裝置型號、OS、實際格式、光照、機身溫度狀態與每輪事件時間，才能把測試結果和設計目標分開比較。

<a id="chapter-4"></a>

## 4. 電腦視覺與尋人尋物

### 4.1 共用結果，兩種推論位置

手機的 `JBotPerception/Perception.swift` 同時監看 `perception/config`、`hub/presence` 和連線狀態。`Detector` 將輸入定義為 CameraFrame 串流，輸出為 FrameDetections。切換時清理舊結果，遠端需要連線和名為 inference 的 service。手機沒有設定時解讀為關閉，推論服務首次發現 Hub 無設定時會發布 remote 預設。開機行為因此取決於 Hub 有無既存值和服務是否上線。

**圖 4A　影像在哪裡離開手機**

```mermaid
flowchart TD
    F["最新相機影格"] --> C{"perception/config"}
    C -->|"off"| O["停止偵測"]
    C -->|"onDevice"| L["方向修正、縮放、補邊"]
    L --> M["Core ML 預測與還原偵測框"]
    M --> P["手機本機結果"]
    M --> H["Hub 的 perception/detections"]
    C -->|"remote 且服務可用"| E["旋正、縮放、JPEG 或 HEIC"]
    E --> U["Hub 的 camera/frame"]
    U --> I["解碼、YOLO26、選用 ByteTrack"]
    I --> H
    H --> B["瀏覽器結果與疊圖"]
    H -->|"遠端結果核對影格與時間"| P
    P --> Z["同影格深度和房間檢查"]
    Z --> V["perception/located_detections"]
```

| 參數 | 設定行為 | 實驗要記錄的值 |
|---|---|---|
| 模型與信心門檻 | 預設 yolo26n、0.4。手機載入包內模型，遠端可換指定模型 | 實際輸出的 model、backend 與門檻，避免把設定值當成已載入 |
| 本機頻率 | on_device_max_fps 為 0 時用 20，手機上限 30 | 達成 FPS、長時間穩態 FPS、冷啟動時間 |
| 遠端頻率 | 標準設定 10 fps，手機上限 15。收到 max_fps=0 時手機依上限，服務端省略限速等待 | 每秒送出、解碼、完成與顯示張數分開計算 |
| 影像 | 標準長邊 640 px、品質 0.7，格式在手機本機選擇 | 編碼位元組、編碼時間、掉幀、實際網路流量 |
| 熱狀態 | ThermalFrameGate 在 serious 或 critical 下將目標減半 | 同時註記亮度、充電、機型、持續時間與散熱條件 |

### 4.2 手機上每一步做了什麼

1. `OnDeviceDetector.swift` 依擷取時間節流，忙時只保留新的影格。降低舊圖排隊的延遲，代價是影格編號可能跳號。
2. `YOLOModel.swift` 以 `MLModelConfiguration.computeUnits = .cpuAndNeuralEngine` 載入編譯後的 .mlmodelc。允許 CPU 與 Neural Engine，保留圖形運算資源給畫面。不保證每個運算子都跑在 Neural Engine。[Apple MLModel](https://developer.apple.com/documentation/coreml/mlmodel)
3. 檢查 modelDescription 的正方形影像輸入和單一輸出，從 metadata 取類別名稱。FrameScaler 依方向旋正並等比例縮放，Letterbox 補足正方形。CVPixelBufferPool 復用輸入空間。將 MLFeatureValue 裝入 MLDictionaryFeatureProvider，再呼叫 `model.prediction(from:)`。
4. `YOLOOutput.swift` 讀取 Float32，每列六個值為 x₁、y₁、x₂、y₂、信心、類別。依模型已排序的輸出遇低於門檻即停止，反扣補邊並正規化，略過無面積的框。更換模型若輸出未排序、座標定義不同或需要額外 NMS，必須同步修改解碼與測試。
5. **算例**。640×480 的正向畫面上下各補 80 px 進 640×640。方框角點 (160,200) 至 (320,440) 要先扣除垂直 80，換回左上 (0.25,0.25)、寬 0.25、高 0.50。否則畫面中央附近可能看似合理，邊緣與深度取樣卻會錯位。

### 4.3 伺服器路徑

`RemoteDetector.swift` 在工作任務中一次編碼一幀。`FrameEncoder.swift` 以 VideoToolbox 的 `VTCreateCGImageFromCVPixelBuffer` 和 ImageIO 的 `CGImageDestinationCreateWithData`、`AddImage`、`Finalize` 形成獨立圖片，載入時檢查 HEIC 寫入能力，必要時降回 JPEG。輸出影像已旋正，同步換算內參 fx、fy、cx、cy，能提供姿態時附上拍攝位姿。每張可單獨解碼，接收端可以丟過時畫面。

`inference/src/jbot_inference/cli.py` 建立服務。`pipeline.py` 透過 asyncio.TaskGroup 分別監看設定與新影格，模型載入和單次偵測交給 asyncio.to_thread，切換成功才替換舊模型。`image.py` 用 Pillow、pillow-heif、NumPy 解 JPEG 或 HEIF，壞圖略過。`yolo.py` 將 RGB 轉連續 BGR，模型名限 yolo26n、s、m、l、x 系列，auto 依序選 CUDA、MPS、CPU。首次可能需要取得權重，離線展示前應先備妥。用空白影像預熱 predict，實際呼叫採 `rect=False`、`nms=False`，配合這個模型的端到端輸出。`--track` 才啟用持續 ByteTrack。`postprocess.py` 統一輸出框、標籤、信心、可選追蹤碼。

手機使用 Mutex 保護最近 64 筆已發送影格紀錄，以 frame_id 加 captured_at_unix_ns 雙鍵找回擷取時的尺寸、深度與時間。回覆太晚或不相符即略過。這比把延遲的偵測貼到「現在這一幀」更可靠。遠端 inference_ms 從解碼完成後計算 detector.detect，本機包住預測呼叫，兩者測量範圍不同。服務約每 10 秒記錄處理量、影格跳號與中位推論時間。

### 4.4 從方框到房間位置

**圖 4B　同一個人移動時，如何避免錯配舊影像**

```mermaid
sequenceDiagram
    participant A as iPhone 取像
    participant S as 遠端模型
    participant L as 手機位置估計
    participant B as 地圖搜尋
    A->>L: 記錄影格 n、時間 t、該幀深度及姿態
    A->>S: 透過 Hub 送影格 n 與 t
    A->>A: 相機繼續移動
    S-->>L: 透過 Hub 回覆 n、t 與偵測框
    alt 雙鍵相符、時效與房間有效
        L->>L: 取框中央區域深度中位數並反投影
        L-->>B: 透過 Hub 發布有位置的觀測
    else 無法確認
        L->>L: 略過無效位置，不挪用最新深度
    end
```

`Perception.show` 要求 Depth 開啟、追蹤有效、相機沒有切換中、房間已啟用。`LocationPublisher.next` 要求影格 ID 遞增、擷取年齡在 0–1 秒，發布至少間隔 334 ms，約每秒三次。`FrameDetections.located` 只保留同房間且可求位置的偵測。`DepthGrid.position` 用框中央一半寬高範圍內至少三個有效取樣的中位數，沿中心射線反投影。結果代表可見表面的估計點。透明、細長、被遮擋、背景占框多數的目標特別容易出錯。物體被看到的時間、體素保留時間與縮圖保留時間各自獨立。

### 4.5 如何向評審解釋身分辨識進度

| 層次 | 目前可提供 | 無法由此推論 |
|---|---|---|
| 類別偵測 | person、backpack 等標籤與方框 | 特定姓名、物主 |
| 連續短期追蹤 | 可選 ByteTrack、瀏覽器近期觀測合併 | 跨場次不變的身分 |
| 空間搜尋 | 名稱與類別查詢、近期位置、條件式縮圖 | 該人此刻仍在原地 |
| 照片展示 | 合成索引、預設分數與互動流程 | 模型相似度、準確率 |
| 離線評估 | 已有相似度分數的查詢與候選排序 | 影像特徵模型已部署或有實測成績 |

`inference/src/jbot_inference/reid_eval.py` 可用 `cd inference` 後執行 `uv run python -m jbot_inference.reid_eval pairs.csv --max-fpir 0.01`。輸入欄位依序為 `split,query,truth,gallery,identity,face,body,text,object`。val 用來決定門檻，test 檢查泛化。未知目標的 truth 留空。避免同一軌跡重複跨組或跨角色，每個查詢包含完整候選，缺訊號留空。分數須在 0–1 之間。

評估器將可用訊號取平均，依分數排序，對照融合、單一訊號與移除個別訊號。以驗證集未知查詢的最高分選門檻，同分不得硬切。Rank-1、Rank-5 衡量已知目標出現在前幾名的比例，mAP 平均各查詢的平均精確率，FPIR 計算未知者卻獲接受的比例，TPIR 需要已知查詢首名正確且通過門檻。預設 1% 是希望限制的驗證集誤報率，樣本少時不能據此宣稱真實風險等於 1%。

`docs/reid-plan.md` 和 `docs/reid-models.md` 另列人臉、全身、文字和同類物件的候選方案。將 SFace、ArcFace、CLIP-ReID、ViSeLA、DINOv2 等列為待選模型。蒐集實驗資料應取得同意、避免公開原始臉部與室內定位資料，報告優先使用匿名代號、經同意影像或明確標記的示範素材。

<a id="chapter-5"></a>

## 5. JetBot 車端如何把移動要求變成左右輪動作

**本章可以回答的研究問題**　手機架在車上之後，如何用它觀察到的運動，估計兩顆馬達的差異和相機的安裝偏差？如果地面改變，又如何在行駛中小幅補償，而不擅自展開校正動作？

**進度邊界**　車端已實作差速運動學、控制權仲裁、主動校正、被動觀測與選配的小幅直行補償。已有軟體模擬與聯合測試。正式車板、輪胎、裝載手機之後的重心、地面材質、煞停距離與比賽表現都要另行實測。以下原始碼相對路徑以 `robot/src/jbot_robot/` 為基準。

### 5.1 車端程式與硬體邊界

`agent.py` 以 Python 3.12 的 `asyncio` 執行。CLI 決定使用 `MotorHat` 或 `--sim` 的 `SimulatedMotors`，再以 `ROLE_ROBOT` 主動連 Hub。預設名稱取主機名首段。單一 Hub 只容許一個 robot agent 提供車端服務，同名重連會取代舊連線。啟動時先檢查保留的急停狀態，註冊控制和校正命令，再用 `TaskGroup` 並行處理控制、校正、參數與連線變化。Hub 沒有 `drive/params` 時補上預設值。

**圖 5A　從指令到輪子，再從相機回到模型**

```mermaid
flowchart TD
    UI["Dashboard 或 iPhone"] -->|drive/command| H["Hub 標記發送者"]
    H --> C{"Control.admits 是否符合模式"}
    C -->|否| X["丟棄並按來源與模式節流記錄"]
    C -->|是| D{"DriveCommand.target"}
    D -->|Twist| K["差速運動學與死區反算"]
    D -->|WheelDuty| L["左右輪共同限幅"]
    D -->|空指令| Z["零輸出"]
    K --> L
    Z --> L
    CAL["校正取得獨占控制"] --> L
    L --> T["僅符合條件的直行套用暫時減量"]
    T --> M["Motors.set_duty"]
    M --> HW["MotorHat 或 SimulatedMotors"]
    M --> W["成功後更新 drive/state 與本機計時器"]
    W -->|逾時| STOP["要求停止"]
    E["急停鎖定或模式變更"] --> STOP
    STOP --> HW
    HW --> MOVE["車體運動或模擬 Plant"]
    MOVE --> P["PhonePose 經 Hub 回傳"]
    P --> O["WheelObserver 比對預測與實際軌跡"]
    W --> O
    O -->|限時修正下一筆直行| T
    O -->|calibration/observation| UI
    P --> FIT["主動校正期間記錄與估計"]
    FIT -->|通過品質門檻| PARAM["持久化輪組模型與手機安裝參數"]
    PARAM --> K
```

`control.py` 決定誰可以開車，`drive/controller.py` 決定允許的輸出，`hardware/motors.py` 定義硬體介面。後兩層不匯入網路 SDK。同步的計時器與馬達回呼透過 `publishing.py` 的 `LatestPublisher.put` 更新最新值，背景工作等待事件並發布。被後值取代的中間狀態可能被省略，因此 Dashboard 顯示適合監看近況，做逐筆控制實驗仍需要獨立時間序列紀錄。

| 實作層 | 程式定義及實驗含義 |
|---|---|
| I²C | `hardware/motor_hat.py` 用 `smbus2.SMBus` 讀寫 PCA9685。預設匯流排 1、位址 `0x60`、左 M1、右 M2，兩輪均不反轉。CLI 可調匯流排、位址、輪號與反向。板子連不上時實體模式會報錯退出 |
| 通道 | 依 PWM、IN2、IN1 順序，M1 為 8、9、10，M2 為 13、12、11，M3 為 2、3、4，M4 為 7、6、5。另依課程用 JetBot 驅動慣例寫入 Waveshare 方向通道。實際載板接線待核對 |
| PWM | 初始化全通道、MODE1/2 與預分頻，依 25 MHz 假設時脈和 4096 階計算，目標頻率 1600 Hz。控制值先轉為帶方向的 `int(255 × sign × duty)`，幅值乘 16 寫入 PWM 計數。目標頻率與速度皆須量測 |
| 降低 I/O | 只重寫 8 位幅值或方向變化的輪子。停止時清快取再明確送零，結束時釋放方向腳並關閉匯流排。控制過程的 `drive/state.applied` 是成功交給驅動的浮點命令，無法據此宣稱量到了實際輪速或電流 |

### 5.2 四種控制模式與兩種狀態機

**圖 5B　車端控制權的轉移**

```mermaid
stateDiagram-v2
    [*] --> Boot
    Boot --> ESTOPPED : Hub 保留急停
    Boot --> MANUAL : 其餘啟動情況
    MANUAL --> AUTONOMOUS : 手機或網頁指定 pilot
    AUTONOMOUS --> MANUAL : 切回手動或重新連線
    MANUAL --> CALIBRATION : 到達校正開始時間並取得控制
    AUTONOMOUS --> CALIBRATION : 到達校正開始時間並取得控制
    CALIBRATION --> MANUAL : 錄製完成或中斷並釋放控制
    MANUAL --> ESTOPPED : 急停
    AUTONOMOUS --> ESTOPPED : 急停
    CALIBRATION --> ESTOPPED : 急停並中止校正
    ESTOPPED --> MANUAL : 手機或網頁明確解除
```

- **MANUAL** 接受 Dashboard 和手機角色的駕駛串流。若兩端同時操作，這層沒有單一駕駛者租約。
- **AUTONOMOUS** 由 Dashboard 或手機發起，僅接受符合指定 `Sender` 角色及名稱的 pilot，省略時採用呼叫者。這是控制權授予機制。僅切換模式不會產生導航命令，也無法證明已實作自主尋人。
- **CALIBRATION** 拒絕外部駕駛串流，校正程式透過 `Control.calibrating` 和 `DriveController.exclusive` 操作。限幅、逾時、急停仍生效。
- **ESTOPPED** 任何呼叫者都可要求急停，僅 Dashboard 或手機能解除。急停先在車端鎖定，保留狀態含發起者和原因。啟動時讀取 Hub 已持久化的急停，換 Hub 或遺失狀態檔時不可假設舊紀錄仍在。

模式切換會要求停止，急停解除後回手動。重新連線會把自動控制退回手動。**另有一條校正工作進度** `calibration/status`，包含 IDLE、SCHEDULED、RUNNING、SUCCEEDED、FAILED。預約等待期間尚未取得馬達控制。錄製結束後會先停車、釋放控制，再由背景執行緒擬合，因此畫面可能同時顯示手動模式和「Fitting」。

### 5.3 差速模型、參數與計算例

依據 `drive/kinematics.py`、`drive/controller.py` 與 `contracts/proto/jbot/v1/drive.proto`。以輪軸中點為原點，前進為車體 +x，左側為 +y，從上方看逆時針角速度為正。輪距 b 是有效接觸點間距，與導航用的車體外寬不同。

| DriveParams 欄位 | 起始值 | 車端接受範圍 |
|---|---:|---|
| left_mps_per_duty、right_mps_per_duty | 各 0.50 m/s | 正值，代表 duty = 1 時模型預測的輪速 |
| left_deadband、right_deadband | 各 0.10 | 大於等於 0 且小於 1 |
| track_width_m | 0.12 m | 正值 |
| max_duty | 0.50 | 大於 0 且不超過 1 |
| command_timeout_ms | 500 ms | 1 至 2000 ms |
| adaptive_trim | false | 操作者選擇啟用 |

浮點參數還須有限。收到無效設定會記錄警告並沿用先前有效模型。Hub 的設定值仍可能與車端接受的值不同。主動校正另有較嚴的品質檢核。

```text
vL = v − ωb/2                  vR = v + ωb/2
v  = (vL + vR)/2               ω  = (vR − vL)/b

單輪模型，d 為帶方向的 duty，δ 是死區，k 是全幅模型輪速
|d| ≤ δ            → 輪速 u = 0
|d| > δ            → u = sign(d) × k × (|d| − δ) / (1 − δ)
|u| < 0.0001 m/s   → d = 0
其餘反算           → d = sign(u) × [δ + (1 − δ) × |u| / k]
```

例如要求 v = 0.10 m/s、ω = 1 rad/s，套用預設輪距，左右輪分別需 0.04 和 0.16 m/s，反算 duty 為 0.172 和 0.388。右輪較快，車體向左轉。若較大幅值超過上限，兩輪同乘 `max_duty / peak`，維持原始 duty 比例。死區會影響實際曲率。非有限輸出會歸零，空白命令也會送零。原始 `WheelDuty` 省略速度反算，仍經共同限幅。此例為公式推算。

### 5.4 手機安裝位置如何影響輪速估計

`calibration/geometry.py` 的 `floor_sample` 將房間座標 (X,Y,Z) 投影到地板 (X,−Z)。從四元數 q 旋轉相機的 −Z 視線，取水平分量 `view_x = −2(qx·qz + qw·qy)`、`view_z = −(1 − 2(qx² + qy²))`。若水平向量長度小於 0.3，視線過於垂直，航向估計不可用。否則用 `atan2(−view_z,view_x)` 取角度。用相鄰角差折回 [−π,π) 再逐步累加，可避免跨越正負 π 時估出錯誤轉速。

`PhoneMount` 是手機相機相對車軸中點的平面安裝外參，包含往前 `forward_m`、往左 `left_m`、相對車頭旋轉 `yaw_rad`。車頭角 θ 等於相機航向減 yaw，車軸中點位置等於相機位置減去 `R(θ) × [forward_m, left_m]`。當相機架在輪軸前方，車子原地旋轉時相機會劃圓。若把相機軌跡直接當車心軌跡，就會將旋轉誤當平移。這套校正估計平面外參及驅動模型，未解算完整六自由度安裝姿態或鏡頭內參。

### 5.5 主動校正如何同時辨識輪組與安裝誤差

**圖 5C　完整校正交易與失敗分支**

```mermaid
sequenceDiagram
    participant U as 手機或網頁
    participant H as Hub
    participant A as 車端 Calibration
    participant C as Control 與 DriveController
    participant P as 手機姿態來源
    U->>H: calibration/start 與選用的開始時間
    H->>A: StartCalibration
    alt 已急停或已有排程或執行中
        A-->>H: CallError
        H-->>U: 拒絕
    else 已受理
        A-->>H: 接受請求
        H-->>U: 命令回覆
        opt 指定未來時間
            A->>H: SCHEDULED
            A->>A: 等待 Hub 時間
        end
        A->>C: 取得獨占控制並停車
        A->>H: RUNNING 等待有效定位
        P->>H: spatial/phone_pose
        H->>A: 檢查追蹤與姿態
        alt 追蹤有效
            loop 單輪階梯與多級直行及旋轉
                A->>C: 每 50 ms 要求輪輸出
                P->>H: 取樣時間與姿態
                H->>A: 累積穩態片段
                A->>H: 進度與正在進行的動作
            end
            A->>C: 結束錄製並釋放控制
            A->>A: 背景擬合四輪次
            alt 品質合格且驅動參數未變
                A->>H: drive/params
                A->>H: spatial/phone_mount
                A->>H: SUCCEEDED 與殘差
            else 擬合失敗或參數衝突
                A->>H: FAILED 與原因
            end
        else 無法取得有效定位
            A->>C: 停車並釋放控制
            A->>H: FAILED
        end
        H-->>U: calibration/status 最新狀態
    end
```

1. **等待與錄製。** `calibration/service.py` 接收 `start_at_unix_ns`，使用 Hub 時鐘排程。命令成功回覆僅代表工作已受理。`calibration/motions.py` 的 `PoseFeed` 最多保留 1024 筆追蹤樣本，初次等待約 3 秒，運動中要求最近 0.5 秒內有姿態送達且處於 TRACKING。每段略過前 0.25 秒的啟動暫態，按 Hub 時間擷取其餘樣本，每段至少 4 筆。每 50 ms 刷新輪輸出，分組間有 0.3 秒停頓。
2. **找出馬達開始動的區間。** 左右輪各做前後兩方向測試，單輪 duty 每級增加 0.03、維持 0.45 秒。以航向對時間的迴歸斜率估轉速，絕對值至少 0.15 rad/s 算開始移動，目標連續取得 3 個移動級，並檢查轉向符號。四組起動值取最大，與 max_duty 間須至少相差 0.08。這是選擇實驗區間的粗估，最終死區由擬合決定。
3. **增加可辨識性。** 在可用範圍的 20%、60%、100% 各測前進、後退、向左旋轉、向右旋轉。直行最長 1 秒，手機位移達 0.25 m 可提早結束。每次旋轉 1.2 秒。各級結束離起點達 0.15 m 時嘗試轉回並接近起點，轉向及前進各最多 3 秒。觀測到手機離初始位置超過 0.6 m 會失敗退出。這是以手機位置判斷的測試範圍，沒有計算周圍障礙與整車掃掠範圍。
4. **交替解算。** `calibration/fit.py` 從零偏移起始，進行 4 輪更新。至少兩段位移達 3 cm 的直行，以行程加權圓形平均求 yaw，倒車修正 π。至少兩段掃過 1 rad 的旋轉，分別扣除軌跡均值消去各自轉心，估共用前向偏移。左右輪反應不等時，轉心可隨 duty 改變。
5. **最小平方法。** 將各段相機位移投影至中間航向，用累積前向位移與展開航向各自對時間求斜率，得到相機前速 u 與角速度 ω。若相機左偏 ℓ，軸心速度為 u + ωℓ，左右輪速度為 u + ωℓ ∓ ωb/2。每段產生兩個方程，聯立求兩輪各自的斜率及偏移、有效輪距 b、左偏 ℓ 共六個未知數。死區為偏移除以斜率。純 Python `calibration/linalg.py` 組正規方程並選主元消去，近奇異資料會拒絕。擬合以 `asyncio.to_thread` 執行，避免占住控制事件迴圈。
6. **驗收與保存。** 安裝偏移 RMS ≤ 0.01 m，航向離散度 ≤ 0.1 rad，輪速相對 RMS ≤ 10%，有效輪距在 0.05–0.30 m，各輪全幅速度在 0.05–2.0 m/s。死區容許估至 −0.02，寫入時最低取 0，且必須小於 max_duty。寫回前再次比對保留的 DriveParams，有變動便失敗。成功會沿用既有 max_duty、逾時與 adaptive_trim，依序發布兩個持久化狀態。兩次寫入沒有跨主題原子交易，若中途斷線須核對兩份資料。最新校正進度、殘差說明與被動觀測並無永久歷史紀錄。

使用者取消後回到 IDLE，急停會取消排程或工作並標示 FAILED。品質不足、定位遺失、測試方向異常都要查明原因。上述 RMS 是模型對訓練片段的擬合殘差，不能拿來代表未見路面的定位精度。

### 5.6 被動輪組觀測與短期自適應

**圖 5D　行進中何時提示，何時才允許補償**

```mermaid
flowchart TD
    A["新姿態及最近已套用 duty"] --> B{"直行且追蹤與時間都有效"}
    B -->|否| X["中止當前視窗並撤回補償"]
    B -->|是| C["扣除安裝外參並確認速度穩定"]
    C --> D["等待 0.3 秒後累積至少 0.8 秒"]
    D --> E{"位移與轉角符合條件"}
    E -->|否| X
    E -->|是| F["實測輪行程除以預測輪行程"]
    F --> G["最近 30 秒最多 9 窗的中位數和 MAD"]
    G --> H{"至少 5 窗且 MAD 不超過 0.04"}
    H -->|否| I["只回報觀測值"]
    H -->|是| J{"單輪偏差或左右差達 8%"}
    J -->|是| K["提示檢查校正，不啟動校正"]
    J -->|否| L{"已啟用且低離散且最近 3 窗方向一致"}
    L -->|否| I
    L -->|是| M["快輪有效輸出最多減 4%，期限 1.5 秒"]
    M --> N["僅下一批前進直行命令可套用"]
```

`calibration/observer.py` 的 `WheelObserver` 只在 MANUAL 或 AUTONOMOUS、前進且角速度恰為零的 Twist 下取得驅動狀態。倒車、原地轉向與直接輪輸出均不學習。以下門檻是工程設定。

| 檢查 | 規則與原因 |
|---|---|
| 姿態 | 需有效安裝參數、TRACKING、四元數長度 0.99–1.01、擷取時間與 Hub 現在相差不超過 150 ms。換房間、時間倒退、相鄰樣本超過 150 ms 或追蹤中斷會清除舊證據 |
| 直行區段 | 模型速度約 0.07–2 m/s，允許已補償的慢側略低。輪速差不得超過 0.015 m/s 與較快輪 4.5% 的較大者。預測輪速變動超過 0.005 m/s 重新等待穩定 |
| 異常排除 | 相鄰位置跳動超過 1.5 倍預測位移加 1.5 cm 或單步航向跳動超過 0.12 rad 便中止。整窗轉角不超過 0.45 rad，橫移不超過 2 cm，前進至少 5 cm |
| 比例 | 將前進弦長修正成弧長 s。左右行程估為 s ∓ Δθb/2，再各除以該窗依實際套用 duty 積分的預測行程。每側比例須在 0.5 與 1.5 之間。1.06 代表該側推估行程較模型多 6% |
| 穩健統計 | 取兩側各自中位數，spread 取兩側中位絕對偏差 MAD 較大者。若新值偏離先前中位數超過 0.14，清空舊窗重新累積。30 秒沒有新結果會撤回觀測。此期限與空間體素記憶無關 |
| 提示與補償 | 至少 5 窗且 spread ≤ 0.04 才判斷是否需校正。任一輪偏離 1 或兩輪差達 0.08 便提示。補償還要求 spread ≤ 0.02、左右中位數差至少 0.02、最近三窗同向且每窗差落於 [0.02,0.08)，個別偏差亦小於 0.08 |

快輪修正率為 `min(0.04, 左右中位數絕對差 / 較高中位數)`。先限幅，再從快輪扣除 `修正率 × max(0, duty − deadband)`。例如快輪 duty 0.40、死區 0.10、修正率 4%，結果為 0.388。補償 1.5 秒到期，只作用在後續直行命令，不自行驅動、不延長命令逾時、不覆寫已保存模型。採樣條件中斷會提早撤回。**檢查校正提示不會主動發車。**

這些比例由車身運動間接推估，無法單獨區分打滑、輪徑、電池、接地、手機支架鬆動與定位漂移。兩輪同時變慢時也不會自行提高功率。正式實驗要另量外部軌跡或輪速，才能推論原因。

### 5.7 故障處理與證據界線

| 事件 | 目前處理與限制 |
|---|---|
| 指令停止 | 每次成功的非零輸出重設車端單調時鐘計時器，到時要求停止並回報 timed_out。明確送零則取消倒數。預設 500 ms 從車端最後一次套用命令算起，沒有涵蓋網路中遲到的舊命令、事件迴圈阻塞、物理慣性與煞停距離 |
| 斷線 | 一般駕駛仰賴本機逾時。校正動作由車端自行週期下令，另受姿態到達逾時約束。失聯時無法假設遠端急停可以送達 |
| I²C 失敗 | 送出馬達命令失敗時先嘗試停車再傳出錯誤。執行期間停止寫入失敗會排定約 50 ms 後重試，成功寫入前板子可能維持上一筆輸出 |
| 程序退出 | SIGTERM 觸發任務取消與關閉，`robot/deploy/jbot-robot@.service` 的 ExecStopPost 另嘗試關閉全部 PWM，預設 2 秒後重啟。此備援依賴系統服務、I²C 工具、權限及與實際板子一致的匯流排和位址，未驗證實體斷電保護 |

### 5.8 模擬、測試與未來的 RL 接入點

`just robot-dev` 使用模擬馬達，`just robot-sim-phone` 另啟手機替身。後者監聽 `drive/state`，由 `sim/plant.py` 推進差速車，再以目標 60 Hz 發送 `spatial/phone_pose`。模擬手機與真手機不應混作同一份定位來源。另有 `just robot-sim-camera` 透過 OpenCV 循環圖片、影片或攝影機供應影像，獨立驗證偵測通道，並未把畫面和車體物理模擬綁成同一場景。

| 模擬真值 HIDDEN_DRIVE | 設定 |
|---|---|
| 左右全幅速度、死區 | 0.42 / 0.46 m/s，0.14 / 0.11 |
| 有效輪距 | 0.105 m |
| 手機位置與偏角 | 前 0.05 m、左 0.02 m、高 0.15 m、偏角 0.06 rad |
| 動態與雜訊 | 一階馬達時間常數 0.06 秒，輪速追隨係數 1 − exp(−Δt/0.06)，依圓弧弦長與中間航向積分。水平位置高斯雜訊標準差 1.5 mm，航向 0.003 rad |

**可引用的軟體驗證。** 本次於 `robot/` 執行 `uv run --locked --no-sync pytest -q -p no:cacheprovider`，76 項通過。聯合測試使用本機 loopback 的 Hub、虛擬時鐘、模擬馬達及固定亂數種子的 Plant。`robot/tests/test_calibration.py` 對指定模擬案例要求全幅速度與輪距相對誤差在 5% 內、死區絕對誤差在 0.015 內、安裝平移誤差每軸在 5 mm 內、偏角在 0.02 rad 內。這些是測試斷言的容許值，沒有量測真車精度。其他證據見 `test_control.py`、`test_drive.py`、`test_motor_hat.py`、`test_observer.py`、`test_calibration_fit.py` 與 `test_standalone.py`，涵蓋模式仲裁、斷線與急停、暫時寫入失敗、暫時補償到期和模擬暫存器寫入順序。

**研究延伸，尚未接入。** 目前車端用解析模型、最小平方法辨識與有限度的觀測補償。若後續接入 Isaac Sim／Isaac Lab 的強化學習（RL）策略，可考慮令策略輸出車體 Twist，保留現有車端仲裁、限幅、逾時與急停。先以實測估計輪組增益、死區與有效輪距，再規劃地面摩擦、左右接地、電量、延遲和雜訊的隨機化。建議分開比較預設參數、主動校正、校正加短期補償、再加 RL 策略四種條件，按地面與載重分組，留出未用於調參的路段。記錄每公尺橫向偏移、終點航向誤差、路徑追蹤 RMS、失聯停車時間與距離、校正拒絕率和補償生效比例，另用獨立量測建立基準。這組設計可拆開評估模型校正與策略學習各自增加的效益。

<a id="chapter-6"></a>

## 6. Dashboard 地圖、控制、搜尋與導航預覽

### 6.1 從哪個畫面看哪種證據

**已實作的瀏覽器能力**包含遙控、參數編輯、校正操作、空間資料檢視、標註、近期觀測搜尋、路徑預覽與遇障重算。關鍵界線是「發出行車命令」和「畫出計算所得的路徑」走不同主題。控制模式顯示 Autonomous 表示控制權交給指定 pilot，無法單憑這個字證明車子會跟著預覽行駛。

| 入口 | 看得到什麼 | 報告時如何描述 |
|---|---|---|
| Dashboard 首頁 | 房間、相機、車身、軌跡、體素與 Drive／Calibrate／Parameters | 畫面可接實機或模擬資料，截圖前記錄來源 |
| `?presentation=maps` | 地圖庫、平面圖、命名與區域編輯 | 使用已掃描的房間資料和獨立標註 |
| `?presentation=search` | 在所選房間搜尋地圖項目、近期人物或物品 | 只有目前啟用且收到定位資料的房間有即時觀測 |
| `?presentation=demo` | 內建場景、人物與物品照片、模擬候選分數 | 用來說明使用流程。分數由程式預先填入，禁止當作模型準確率或實驗數據 |

網址的 `scan` 選擇特定掃描版本。瀏覽器透過 History API 記住畫面切換，上一頁與下一頁會更新檢視。展示頁仍有全域急停按鈕，連到實車時應視為有效控制介面。

**圖 6A　瀏覽器元件和對外通訊邊界**

```mermaid
flowchart TB
    H["同一個 Hub 提供靜態資源和 /sync"] <-->|"WebSocket 二進位 Protobuf"| C["SyncClient"]
    C <-->|"訂閱、發布、命令、時間同步"| R["SyncProvider 與 React hooks"]
    R --> P["Presence、控制模式與急停"]
    R --> M["MapView 即時地圖"]
    R --> L["MapWorkspace 地圖庫與搜尋"]
    R --> D["RobotActivity 和三個控制分頁"]
    M --> T["RoomCanvas 與 Three.js"]
    M --> B["CameraPicture 解碼與偵測框"]
    M --> V["LiveSurface 體素副本"]
    V --> W["RouteLayer 與規劃 Worker"]
    W -->|"route_preview"| R
    D -->|"drive/command、校正命令、參數"| R
    L -->|"map_annotations"| R
    P -->|"模式與急停命令"| R
    L --> S["SVG 語意平面圖"]
    L --> X["內建展示資料"]
```

技術依據為 `dashboard/package.json`、`dashboard/src/app/App.tsx`、`app/MapWorkspace.tsx` 和 `eslint.config.js`，下文 Web 原始碼路徑以 `dashboard/src/` 為根。版本以套件宣告為準，精確解析值另見 Bun 鎖檔。

- React 19.3.1、TypeScript 6.0 系列、Vite 8、Bun。Astryx Core 與 Neutral Theme 0.7.23、Lucide 圖示和 CSS Modules 負責 UI。一般頁面隨系統明暗，搜尋與情境展示使用深色。
- Three.js 0.187 系列、React Three Fiber 9、Drei 10 和 WebGL 負責立體場景。SVG 負責地圖庫的語意平面圖。Buf Protobuf 2.17.0 處理產生的訊息型別。
- `app` 組合各功能，`features` 彼此不直接匯入，共用操作收進 `ui`，幾何與純渲染收進 `scene`。只有 `sync` 操作 WebSocket 和外層 Frame。各功能可直接使用產生的領域訊息型別。
- 769 px 起使用地圖加 400 px 控制欄，768 px 以下採單欄與黏附分頁。切換寬度沿用同一棵 React 元件樹，避免因版型重建 WebGL。React lazy、Suspense 延後載入部分頁面。PanelBoundary 將頁面錯誤隔離，房間視圖失敗時盡量回退到靜態平面圖，全域急停留在失敗區塊外。

### 6.2 連線、資料更新與控制操作

`sync/SyncClient.ts` 以同來源 `/sync` 連線，瀏覽器端只用 WebSocket。權杖可由網址 fragment 讀入，存至該來源的 localStorage 後移除網址片段。勿把權杖、完整登入網址或瀏覽器儲存區截入簡報。拒絕認證時用 `AccessTokenPrompt` 更換。一般重連退避由 500 ms 起到 8 s，命令回覆期限 5 s，時鐘同步間隔 2 s，未回應的同步請求上限 3 次。這些時間各有用途，車輪的命令逾時另由車端執行。

| 接口 | 典型使用 | 效能或一致性考量 |
|---|---|---|
| `useTopic` | 房間、參數、控制狀態 | 取得該主題的最新訊息 |
| `useTopicSelector` | 只取 tracking、是否已有 pose | 選出的值有變化才需要重新渲染 |
| `useTopicListener` | 姿態、相機、體素差分 | 高頻值寫入 ref，差分不重播單一舊封包 |
| `usePublish` | 速度、感知設定、標註、路徑 | 本機送出成功不等於馬達已動或其他端已套用 |
| `useCall` | 模式、急停、校正開始與取消 | 命令有相關聯的回覆、逾時及錯誤 |
| `useHubClock` | 預約校正、觀測年齡 | 用估計的 Hub 時間比對跨裝置時間戳 |

**圖 6B　操作員輸入、釋放與狀態回傳**

```mermaid
sequenceDiagram
    participant U as 操作員
    participant D as DrivePanel
    participant H as Hub
    participant R as 車端代理
    R->>H: control/state 和 drive/state
    H-->>D: 控制模式與輪子輸出
    alt 車在線且為 Manual
        U->>D: 拖動搖桿或在聚焦區按鍵
        loop 保持有效輸入
            D->>H: 每 50 ms 發送 drive/command
            H->>R: 送達來源與目標速度
            R->>R: 核對控制權、急停、輸出上限
            R-->>H: 實際套用的輸出
            H-->>D: 更新左右輪與 Robot state
        end
        U->>D: 放開、失焦或頁面隱藏
        D->>H: 主動發送零速度
        H->>R: 請求停止
    else 不允許操作
        D-->>U: 顯示離線、校正、急停或 pilot 狀態
    end
    opt 通訊中斷且命令逾時
        R->>R: 車端 watchdog 停止馬達
    end
```

- **Drive**　`features/drive/stick.ts` 把指標位移除以搖桿半徑、反轉螢幕 Y，或用 WASD／方向鍵建立向量。限制向量長度為 1，長度小於 0.12 時輸出零。前進速度為 `y × 線速上限`，角速度為 `−x × 角速上限`。向右為俯視順時針。鍵盤控制須有焦點，`Joystick.tsx`、`useDriveCommands.ts` 管理中止與週期發送。
- **Robot state**　`app/activity.ts` 綜合 peer 是否在線、控制模式、pilot 身分、校正進度與左右輪 applied 值。逾時優先於一般方向，雙輪零為 Idle，一輪停轉或異向為 Turning，同向依正負顯示 Forward／Reverse。這是輸出推論，車輪打滑、車體是否移動以及實際曲率仍需獨立證據。輪子面板透過 `watchdogStoppedMotion` 區分主動歸零後的逾時和行駛中斷令。
- **Calibrate**　`features/calibration/CalibrationPanel.tsx` 提供開始、依 Hub 時間指定開始、倒數、取消、進度及擬合結果。UI 也提供直行輪速補償設定，介面說明上限為減少較快一側 4%，不主動開始校正。校正狀態與實際控制權可分開，排程時尚未接管，擬合時可能已釋放馬達。
- **Parameters**　`features/parameters/ParametersPanel.tsx` 讀寫 `drive/params` 和 `spatial/phone_mount`。可調最大 duty、命令逾時、兩輪每單位 duty 速度與死區、輪距、前向／左向安裝偏移、相機 yaw。角度欄位顯示度，傳輸使用弧度。最大 duty 大於 0.7 顯示提醒。編輯單欄時複製整筆現值再發布，多端同時編輯須注意覆蓋。
- **急停**　`ui/StopButton.tsx`、`ui/estop.ts` 提供 Stop robot、Esc 和確認解除。網頁仍需網路把命令送到車端，不能把畫面上有按鈕當成斷網仍能遠端急停的保證。

### 6.3 兩種平面圖、立體場景與座標轉換

操作頁的 Top 是同一個 Three.js 場景的俯視相機，地圖庫的 `SemanticPlan` 則把 XZ 幾何轉成 SVG。前者能保留即時體素、車身與路線，後者方便標註、縮放與文字搜尋。截圖時應分辨是哪一個檢視。

1. `scene/roomGeometry.ts`、`RoomLayout.tsx`、`Walls.tsx` 讀取房間表面、姿態與物件尺寸，組合牆板、開口和物件，從地板推得場景高度。房間矩形和物件包圍盒屬於語意模型，不能把方塊輪廓當成原始攝影或精細 Mesh。
2. `features/map/RoomCanvas.tsx` 以 `frameloop="demand"` 和 `invalidate()` 要求必要畫格，像素比限在 1 至 1.5，使用抗鋸齒、NeutralToneMapping、sRGB、半球光與方向光。姿態目標寫入 ref，由標記元件插值。位移小於 6 mm 且方向差小於約 0.69° 時省略該次顯示更新，與上次接受值比較，因此緩慢運動仍可累積。
3. `CameraControls.tsx` 透過 OrbitControls、球座標和視場角調整完成 Orbit／Top、跟隨與回到全景。依相機距離和房間邊界調整 near／far，減少俯視時地板、網格和路徑的深度閃爍。支援系統減少動態效果偏好。場景可透過 `ScenePicker` 和 `scene/picking.ts` 選取帶方向的包圍盒，路徑編輯期間停用一般選取。
4. `groundHeading.ts` 以手機四元數旋轉相機前向量 `(0,0,−1)` 得到 `f`。車頭角 `θ = atan2(−fx, −fz) − yawRad`。令前偏移為 F、左偏移為 L，車的旋轉中心為 `x車 = x手機 + F sin θ + L cos θ`、`z車 = z手機 + F cos θ − L sin θ`。因此手機固定架量測誤差會直接改變車身圖示位置。未設定時三項偏移取零。
5. `cameraFov.ts` 用 `2 atan(width / (2 fx))` 和 `2 atan(height / (2 fy))` 計算視角，依影像方向對應長短軸。缺內參時以長邊 68°、4:3 示意。相機視錐、地板交線、遠端影像 UV 由 `scene/frustum.ts`、`PhoneCamera.tsx`、`picture.ts` 處理。相機 footprint 是鏡頭視野覆蓋，導航 footprint 是車體碰撞包絡，兩者用途不同。

### 6.4 相機、偵測疊圖與資料成本

`features/map/PerceptionSettings.tsx` 和 `perceptionConfig.ts` 透過 `perception/config` 切換關閉、手機推論或伺服器推論。介面列出 YOLO26 的 n、s、m、l、x 尺寸，遠端畫面長邊可選 320、480、640、960。初次建立設定採信心門檻 0.4、遠端 10 fps、長邊 640、品質 0.7。手機目標預設 20、上限 30 fps，遠端上限 15 fps。該選單提供設定值，是否載入指定模型及達到目標幀率須分端確認。

**圖 6C　同一份遠端影像如何被不同元件使用**

```mermaid
flowchart LR
    V{"遠端模式、頁面可見且顯示影像"} -->|是| F["訂閱 camera/frame"]
    V -->|否| O["停止此檢視的影像訂閱"]
    F --> Q["解碼忙時只留最新待處理畫格"]
    Q --> I["Blob 到 createImageBitmap"]
    I --> K["保留最近四張 ImageBitmap"]
    K --> U["3D 相機遠面紋理"]
    K --> A["尋找對應 frameId"]
    D["perception/detections"] --> A
    A -->|精確命中| B["用該張圖片畫框"]
    A -->|未命中| T{"結果夠新且與最新畫面接近"}
    T -->|是| N["最新圖片與近似框"]
    T -->|否| E["最新圖片不疊框"]
```

`useCameraPicture.ts`、`cameraPicture.ts` 在即時地圖頁共用解碼結果，兩次啟動解碼至少間隔 66 ms，圖片 2 秒後過期，釋放時呼叫 bitmap.close。這只限制該瀏覽器的接收與解碼，不能據此推論伺服器已停止收圖。`detectionOverlay.ts` 使用 1 秒結果時限，先比 frameId，再檢查時間差，透過 containRect 算等比留白，再將左上角原點的正規化框乘實際影像尺寸、加上偏移。近似配對在快速移動時可能有錯位。

### 6.5 體素副本、差分修復與重繪

**圖 6D　手機端空間記憶和瀏覽器端資料有效期**

```mermaid
sequenceDiagram
    participant B as 瀏覽器 LiveSurface
    participant H as Hub
    participant I as iPhone SurfacePublisher
    B->>H: surface_interest 要求快照
    H->>I: 轉送訂閱意願
    I-->>H: surface_update 快照與版號
    H-->>B: 初始化同房間的 Set
    loop 前景顯示體素、編輯或追蹤預覽
        B->>H: 每 2 秒續訂並附有效 activeCheck
        H->>I: 續約
        I-->>H: 增刪格子或心跳
        H-->>B: 同一工作階段的更新
        alt 版號連續且資料新鮮
            B->>B: 先刪再加，變動時重驗路徑
        else 差分缺版或副本失效
            B->>B: 清除副本與先前驗證
            B->>H: needsSnapshot
            H->>I: 請求完整格子集合
        end
    end
    Note over B,I: 網頁停止續訂後手機停止傳輸，開啟深度時仍在本機積累
```

- `features/map/MapView.tsx` 僅在頁面可見、手機在線，且開啟 Live depth、編輯路線或同房間有至少兩個航點時掛載 `LiveSurface`。使用者可隱藏格子而保留路線檢查。
- `surface.ts` 依 sessionId 和 revision 拒收重複、倒退和已退役工作階段的更新，保留最近八個退役 ID。新工作階段或缺版後須取得快照。失效時保留最高已見版號，避免延遲快照倒退地圖。超過 12,000 格會清空並要求修復。瀏覽器每 500 ms 檢查，距末次有效更新達 5.5 秒即判過期。此為**整條資料流**的有效期，手機每格的最後觀測時間並未逐格送到瀏覽器。
- 固定 32 位元格子鍵由低到高分別為 X 11 位、Y 10 位、Z 11 位。格心以各欄位原值減 1023.5、511.5、1023.5 後各除以 20 得到公尺。例子為 `0x80100400` 對應格心 `(0.025, 0.025, 0.025) m`。
- `LiveSurface.tsx` 共用 BoxGeometry 和 InstancedMesh，以矩陣及顏色緩衝繪製。相對地板低於 −5 cm 略過，±5 cm 內用厚 5 mm 的地磚，5 至 52.5 cm 高的障礙候選用暖色，更高結構用冷色，方塊邊長 4.8 cm 留出格線。收到變動且圖層可見時重寫有效範圍，傳輸差分並不代表 GPU 只更新變動的單一格子。

### 6.6 從航點到可共享的避障路線

**圖 6E　靜態幾何、動態障礙與路線撤回**

```mermaid
flowchart TD
    A["在俯視圖點選 XZ 航點"] --> B["檢查地板、尺寸、姿態及航點"]
    B --> C{"靜態幾何可連通嗎"}
    C -->|否| D["提示換點或重新掃描"]
    C -->|是| E["直線或可視圖繞行，安全時平滑"]
    E --> F{"有同房間的新鮮體素嗎"}
    F -->|否| G["保留預覽並標為未驗證"]
    F -->|是| H{"掃掠圓盤碰到障礙嗎"}
    H -->|否| I["標記缺少地板證據的區段"]
    H -->|是| J["不送出碰撞新線，撤回已失效舊線"]
    J --> K["Worker 在八鄰域格網搜尋"]
    K --> L{"最新體素複驗通過嗎"}
    L -->|否| N["無路或等待再試"]
    N -->|重新評估| K
    L -->|是| I
    G --> P["Hub 共享 route_preview"]
    I --> P
    P --> Q["Dashboard 與手機 AR 顯示"]
    Q -->|新觀測改變| F
```

**車身包絡與可視寬度**　介面預設寬 W = 18 cm、長 L = 24 cm、額外裕度 M = 5 cm。碰撞半徑 `R = √(W² + L²) / 2 + M = 20 cm`。在旋轉中心位於矩形中央的假設下，任意偏航角的四個車角都落在此圓內。整條線段掃掠成兩端帶半圓的區域。5 cm 格子另加半對角線 `√2 × 2.5 cm ≈ 3.54 cm`，因此範例的格心碰撞門檻約 23.54 cm。畫面色帶寬 18 cm，碰撞檢查較寬。這個半徑描述幾何包絡，無法直接表示車輛速度下的最小轉向半徑。若旋轉中心偏移，要量測前後及左右最大外伸並修正外包尺寸。保守圓盤也可能放棄實際能直行穿過的窄道。

| 步驟 | 實作與限制 | 原始碼 |
|---|---|---|
| 編輯 | 以隱形平面接收點擊，拖移量小於 5 才加點。最多 24 個航點，相鄰距離須至少 5 cm，每段航點直線距離不得大於 50 m。可復原末點及清空 | `MapView.tsx`、`RouteLayer.tsx` |
| 靜態幾何 | 檢查有限數值、合理尺寸、方向與地板高差。單一 XZ 投影要求水平地板，地板與參考面差不得超過 2 cm。縮小可用地板，擴大牆和家具。明確 opening 可開放，門扇不假定開啟。把線段轉進各矩形局部座標裁切，合併地板區間，連小縫隙也要檢查 | `route.ts` |
| 靜態繞行 | 先試直線。無有效體素障礙時，從擴張矩形外 4 cm 的角點按經過該點的估算長度排序，最多考慮 320 個候選，取至多 128 個有效角點。以距離代價加到終點的直線估計搜尋可視圖 | `route.ts` |
| 動態障礙 | 高度大於 5 cm 且不超過 52.5 cm 的格子投影到 XZ，同一垂直柱去重。以 25 cm 空間桶縮小查詢範圍，長線分成不超過 50 cm 的查詢區塊，再算格心到完整線段的最短距離 | `voxelPlanner.ts` |
| 動態繞行 | Web Worker 使用 8 cm 網格、八鄰域 A*，直行成本 10、斜行 14。啟發式為 `10 max(dx,dz) + 4 min(dx,dz)`，距離以格數計。全路徑共享 12,000 次有效節點展開預算。接近終點時仍須驗證最後連線，回溯嘗試安全捷徑 | `route.worker.ts`、`liveRoute.ts`、`voxelPlanner.ts` |
| 平滑 | 繞行折角試二次 Bézier，截距上限為鄰段的 35% 或 16 cm，取 7 點。明確航點以共享切線試三次 Bézier，控制距離不超過 15 cm 或段長三分之一，每段取 12 步。折線樣本碰撞就保留原轉角。輸出最多 512 點，使用體素碰撞器時轉 float32 再驗證 | `route.ts` |
| 複驗 | 以 10 cm 地板格檢查採樣涵蓋，缺格標 unknown。碰撞段優先於未知段。評估器限制總長 250 m、半徑不超過 1 m。Worker 完成後用最新副本重查，避免計算期間漏收障礙。無路時重試有 750 ms 節流 | `clearance.ts`、`liveRoute.ts`、`RouteLayer.tsx` |
| 顯示與分享 | 以路徑法向量展開車身寬度，轉角限制接合延伸。色帶略高於地面 2.7 cm，邊緣標示檢查狀態，箭頭表示前進方向。發布 `spatial/route_preview`，依 `depthCheck` 和 `activeCheck` 關聯新鮮度 | `RouteLayer.tsx`、`LiveSurface.tsx` |

**報告界線**　預覽可以主動繞過已觀測障礙。搜尋預算用完或簡化模型拒絕某區域，均可能回報無路。缺少地板證據時仍可能提供未知段預覽，舊地板也可能已變動。演算法未依速度、延遲、打滑或煞停距離模擬真實動力學。背景分頁失去新鮮體素後，不能依靠它持續替車子更新避障。實車閉迴路須另驗證定位、姿態追蹤、動態停止距離和失效處置。

### 6.7 地圖庫、尋人尋物與模擬展示

**圖 6F　搜尋結果的資料血緣**

```mermaid
flowchart LR
    A["room_library 與 room_map"] --> C["以房間 ID 和掃描時間配對"]
    B["map_annotations"] --> C
    C --> D["靜態物件、區域、地點名稱"]
    P["phone_pose"] --> T["確認同房間、追蹤與時效"]
    F["located_detections"] --> T
    T --> S["依 trackId 或同類最近距離合併"]
    S --> L["最近 60 秒至多 100 筆"]
    J["遠端 camera/frame"] --> K["frameId 加時間戳精確配對裁切"]
    K --> L
    D --> Q["文字查詢與地圖聚焦"]
    L --> Q
    G["內建 gallery 照片與預設分數"] --> H["獨立 demo 展示"]
```

- `app/mapLibrary.ts` 以 `room.id + scannedAtUnixNs` 區分重掃版本，地圖庫缺席才退回啟用中的地圖。空庫是有效狀態。標題、物件別名與自訂區域寫入 `spatial/map_annotations`，原始掃描幾何保持獨立。標記某區域並不使該區域自動成為導航障礙。
- `features/library/LibraryEditor.tsx` 和 `edits.ts` 支援選取、框選、改名、區域寬深、還原、刪除、復原與重做。合併同一欄的連續輸入，最多 50 步歷史。自訂區域使用 UUID 與 float32 座標。若遠端已改動草稿的基準，介面阻止直接覆蓋。多端並行仍需留意整份標註訊息的競爭。
- `features/search/useSightings.ts` 依手機連線時刻與房間建立記憶。只接納同房間、TRACKING、1 秒內且座標有效的手機姿態，以及 2 秒內的 `perception/located_detections`。容許最多 200 ms 時鐘超前。略過缺座標、空標籤、無效信心值和過舊資料。優先用 trackId 合併，缺 ID 時以同類別、距離小於 35 cm 的前次觀測配對，一筆舊資料在同一幀最多用一次。顯示約每 125 ms 更新，最多保留 100 筆、60 秒。這是短期觀測，無法保證跨遮擋或跨場次人物身分。
- `RoomSearch.tsx` 將部分英文類別轉成中文，如 person、人與 backpack、背包。查詢在顯示名稱和原名進行不分大小寫的子字串比對，可聚焦單一命中。此處的文字比對、trackId 和深度定位都不能等同以參考照片確認特定人的身分。
- `thumbnails.ts` 的照片功能預設關閉。只有可見、遠端模式、已啟用照片且有時鐘與有效會話時，才額外接收影像。原圖暫存最多 24 幀、合計 4 MiB、2 秒。每幀最多選八個框，要求 frameId 與拍攝時間完全吻合，裁切至長邊不超過 128 px 的 JPEG，品質參數 0.78。縮圖綁定單次觀測，避免相同追蹤碼沿用舊照片。
- `SearchPresentation.tsx`、`FloorScene.tsx` 和 `gallery.ts` 是獨立展示。內建九筆範例，按類別與預設主分數至少 50 篩選後排序。建議簡報在每張此類截圖直接加「情境模擬」，避免觀眾把 96 之類分數看成真實辨識率。

### 6.8 建置、驗證及簡報取證

以專案根目錄執行 `just dashboard-dev` 開啟 Vite 開發伺服器，`/sync` 代理至 Hub。執行 `just dashboard-check` 依序進行 TypeScript 型別檢查、ESLint、Prettier、Vitest、Vite 正式建置和預壓縮。`dashboard/compress.js` 以 Node zlib 為至少 4,096 bytes 的 JS、CSS 產生 gzip 副本。這是網頁資源最佳化，與 camera/frame 或 WebSocket 影像流量分開計算。

專案正式 Web 測試工具是 **Vitest**。目前套件和標準檢查命令未配置 Selenium、Playwright 或 Puppeteer。手動操作與額外瀏覽器抽查應獨立記錄。可引用的測試入口包括 `sync/SyncClient.test.ts`、`features/map/{surface,route,clearance,liveRoute,cameraPicture,detectionOverlay}.test.ts`、`features/search/{gallery,useSightings,thumbnails}.test.ts`、`features/library/edits.test.ts` 和 `ui/{control,estop}.test.ts`。

建議補錄三段對照影片。第一段固定同一房間，從靜態地圖切到體素，讓障礙進入路線，再移除並觀察撤回、重算與未知段。第二段刻意造成差分缺版，記錄快照請求與恢復時間。第三段分別開啟真實搜尋與內建 demo，比較資料來源。保留掃描版本、瀏覽器與 GPU、視窗尺寸、手機型號、是否模擬、網路狀況、測試時間及實際輸出。這三段是取證建議，並未宣稱現場驗收完成。

<a id="chapter-7"></a>

## 7. 部署、流量與驗證

### 7.1 三種環境不要混在同一張成績表

**圖 7A　場地接線建議與目前開發配置｜兩者擇一**

```mermaid
flowchart TB
  subgraph Dev["開發配置"]
    P1["手機或模擬器"] <--> H1["Mac Hub"]
    R1["模擬或真實 agent"] <--> H1
    H1 <--> I["同機 inference"]
    H1 <--> B1["Dashboard"]
  end
  subgraph Field["建議的場地配置，待驗收"]
    P2["iPhone 本機推論"] <-->|"USB-C 乙太網路轉接器與短網線"| H2["車上 Hub"]
    H2 <-->|"loopback"| R2["車上 agent"]
    H2 <-->|"私有 AP 或第二條有線網路"| B2["筆電 Dashboard"]
  end
```

- **純軟體**。在隔離的測試 Hub 使用模擬馬達、模擬姿態或範例影格。可重現協定、介面、規劃與故障分支，不推定實體輪胎或 LiDAR 精度。
- **真機手機加模擬車**。可量測掃描、重新進房、投影、AR 旋轉與推論。若手持手機，不可拿手部運動推算輪速。真機和模擬手機不要在同一實驗同時發布相同來源。
- **整車，待驗收**。車端有 standalone systemd 服務範本 `robot/deploy/jbot-hub@.service`。手動確認載板、網路、電池、網卡 AP 能力和安裝尺寸後，再驗證車上 Hub 與本機 agent。兩個 Hub 之間沒有自動同步或主備選舉。

建議點對點網段由車端 10.77.0.1/24、手機 10.77.0.2/24 組成，不設該介面的預設閘道。手機 Other Address 指向 10.77.0.1 與 8765，車端用 `ws://127.0.0.1:8765/sync`。若車板能開 AP，可另用 10.78.0.1/24 服務筆電，否則考慮隔離的小型 AP 或工作台有線連接。網路設備與軟體 Hub 分工不同，內網不依賴外網。沒有筆電連線時失去該頁面遙控和新規劃，不會自動轉入自主模式。手機到車端有線也無法消除外部操作者那一段無線干擾。

[Apple USB-C 配件說明](https://support.apple.com/en-gb/105099)列有 USB 乙太網路轉接器。[NVIDIA 2GB Nano 載板指南](https://developer.nvidia.com/embedded/learn/jetson-nano-2gb-devkit-user-guide)中的 USB-C 用於電源。實際車板仍待確認，直接一條資料線需要額外測試 USB 角色和驅動。現場應檢查手機充電、車板單獨供電、線材拉力與輪子間隙。

### 7.2 多少流量真的通過網路

以下為本版 **離線序列化量測**。用 `pylib` 的生成型別建立 Publish，再以 `Frame.ByteSize()` 取大小。設定 seq、revision 各 1,000，非零 fixed64 時間，房間與 session 各 36 字元。未加 Hub 的 Sender、WebSocket、TCP/UDP、IP、無線重傳、加密或其他訂閱者。表內頻寬是一條發布方向的示例，1 kbps = 1,000 bit/s。

| 樣本 | 業務 payload | 整個 Frame | 假設頻率 | 推算流量 |
|---|---:|---:|---:|---:|
| Twist 0.2 m/s、0.5 rad/s | 12 B | 43 B | 20 Hz | 6.88 kbps |
| Tracking 姿態，三個位置和四個四元數欄位皆非零 | 90 B | 126 B | 30 Hz | 30.24 kbps |
| 體素空心跳 | 79 B | 119 B | 0.5 Hz | 0.476 kbps |
| 新增 825 格 | 3,382 B | 3,424 B | 5 Hz | 136.96 kbps |
| 新增 825 格並移除 825 格 | 6,685 B | 6,727 B | 5 Hz | 269.08 kbps |
| 12,000 格完整快照 | 48,085 B | 48,129 B | 加入或補版等事件 | 約 385 kbit／次 |

重現方法為填入附錄 B 的對應訊息，將 `message.SerializeToString()` 指定給 `Publish.payload`，topic 用附錄 A 的原名。快照令 snapshot=true，其餘體素例為 false。數字改變可能使 varint 長度改變，預設零值也可能省略。5 Hz 是手機更新上界附近的算例，實際取樣和處理需要時間。大量淘汰和重新訂閱可產生尖峰。

影像要另外量。假定 50–100 KB/張 × 10 fps × 8，單條約 4–8 Mbps。若同時送給 inference 和一個瀏覽器，Hub 會產生兩份影像出站，若 inference 同機則其中一份走 loopback。純感知與控制先規劃 1–2 Mbps 餘裕，單路影像規劃 10–20 Mbps，均為設計預算。最有效的對照是同一場景分別開啟本機模型、遠端模型、遠端加縮圖，分介面記錄流量和延遲。

### 7.3 可重現的開發流程

`mise.toml` 固定 buf 1.75.0、Node 24、Bun 1.3、uv 0.12、just 1.59.0、XcodeGen 2.49.1、SwiftFormat 0.64.8 等版本線。Python 專案各自使用 uv 與鎖檔。網頁依 dashboard/bun.lock，iOS 使用 Xcode、SwiftPM 與 XcodeGen。記錄實驗時另存實際解析的版本。

| 用途 | 從 repo 根目錄執行 | 預期結果與限制 |
|---|---|---|
| 初次準備 | `just setup` | 依專案設定備妥各端依賴。權重、簽章、Xcode 平台須另核對 |
| 測試 Hub | `just hub-dev --no-advertise` | 可改用固定地址，避免自動發現到實車 |
| 整合環境 | `just up` | 建置 Dashboard，啟動 Hub 與推論。和前一列擇一 |
| 車端替身 | `just robot-dev --hub ws://127.0.0.1:8765/sync` | 確認目前是測試 Hub，使用模擬馬達 |
| 姿態或影像替身 | `just robot-sim-phone` 或 `just robot-sim-camera --images ../ios/Resources/SimulatorFrames` | 前者依馬達輸出模擬姿態，後者可用照片、影片或攝影機。配合上面不公告的 Hub 時另帶固定 --hub |
| 網頁與 iOS | `just dashboard-dev`、`just ios-project` | Vite 開發入口或開啟 ios/JBot.xcodeproj 指定模擬器／手機 |
| 契約與整體檢查 | `just gen`、`just lint`、`just check` | 契約變更才需重新生成。check 包括多套件和 iOS 環境，測試數量不能代替完整檢查 |
| 未來部署 | `just robot-deploy USER@HOST` | 會修改遠端並透過 rsync --delete 同步目錄，先核對目標和備份。這次文件整理未部署 |

**圖 7B　新增一項跨端功能時的修改順序**

```mermaid
flowchart LR
    N["描述誰產生、誰消費及失效行為"] --> K{"需要跨程序？"}
    K -->|"否"| L["放入既有共用模組"]
    K -->|"是"| Y["選 kind、owner、保存方式"]
    Y --> P["proto 欄號與 YAML topic"]
    P --> G["just gen，核對三端產物"]
    G --> T["發布與訂閱、重連、舊版相容測試"]
    T --> E["模擬，接著硬體驗收"]
    L --> E
    E --> U["更新本文件、圖號、數值與證據"]
```

### 7.4 可引用的驗證紀錄

| 範圍 | 2026-12-13 結果 | 怎麼取得與如何解讀 |
|---|---:|---|
| iOS | 209 通過 | 同日空間記憶修改後的 Xcode 模擬器測試，另完成 iPhone 16 Pro 安裝啟動。本次整理引用該輪 xcresult |
| Python SDK | 27 通過 | 本次在 pylib 執行 pytest |
| Hub | 41 通過 | 本次在 hub 執行 pytest |
| 推論 | 24 通過 | 本次在 inference 執行 pytest，不代表實景辨識率 |
| 車端 | 76 通過 | 本次在 robot 執行 pytest，模擬及本機整合 |
| Dashboard | 202 通過，35 檔 | 本次在 dashboard 執行 bun run test，測試框架 Vitest |

四個 Python 目錄各執行 `uv run --locked --no-sync pytest -q -p no:cacheprovider`。本次針對文件重跑的 Python 與網頁測試為 370 項。以上不是同一輪全量 CI，測試項目也不可換算為系統可靠度或任務成功率。

<a id="chapter-8"></a>

## 8. 期末報告與後續研究設計

### 8.1 題目尚未確定時的三條主線

| 可選的核心問題 | 可展示的現有方法 | 最需要補的證據 |
|---|---|---|
| 在低頻地圖更新下，如何保留小物件又能消除殘影？ | 位置與時間分離、重複反證、增量同步 | 同一段轉身與移除場景，對照純 TTL、雙階段記憶 |
| 手機感知能否減輕車端與無線網路負擔？ | 本機與遠端模型、按需訂閱、WebSocket 與 UDP | 相同錄影、解析度和環境的延遲、耗電、流量與辨識比較 |
| 換地板和載重後，如何維持直行？ | 主動校正、被動觀測與限制式補償 | 跨材質重複量測，和固定參數比較，控制電量與起點 |

可以用第一條當技術主題，以尋物作為情境。若老師要求完整車體展示，再把第三條和任務成功率納入主線。三個題目都屬於選項，尚未指定實驗場地、團隊分工或評分規則。

### 8.2 實驗矩陣與共同量測方式｜規劃

| ID | 操作與比較 | 控制條件 | 輸出與失敗也要記錄 |
|---|---|---|---|
| E1 定位 | 同房間多個起點，明暗、低紋理、移動家具 | 保存同版世界圖、起點標記和手機方向 | 載入至首次穩定 tracking 時間、逾時率、回到標記的平面與偏航誤差 |
| E2 體素 | 靜置、轉身 60 秒、走出 3 m、遮擋、移除後回看。分開測小物與大件 | 相同感測序列或固定腳架，記錄真實出入視野時間 | 仍存在物品保留率、遮擋誤刪率、移除至舊格清除時間、容量淘汰次數 |
| E3 同步 | 關閉訂閱、靜止、移動、故意漏版、恢復連線 | 先在隔離測試 Hub 重播相同輸入 | 每秒位元組、快照頻率、修復時間、恢復後集合差集大小 |
| E4 視覺 | 同場景對比本機與伺服器，冷啟動與持續運行分開 | 模型版本、門檻、光線、距離、方向、輸入尺度 | 採集至呈現 p50/p95、有效 FPS、漏檢、誤檢、位置誤差、熱降頻 |
| E5 導航 | 窄門、直角彎、路中新增障礙、未知地面、完全封路 | 實測車身外包尺寸，固定路點和比例尺 | 重算時間、成功與無解、最小淨空、未知段長度。先離線驗證，再低速實車 |
| E6 底盤 | 固定參數、主動校正、校正加暫時補償 | 同地面隨機交錯順序，記錄電量、載重與安裝偏角 | 固定距離橫向偏移、末端偏航、停止距離、誤提示、補償飽和時間 |
| E7 尋物 | 在場、離場、同類多件、遮擋與移位 | 保留獨立真值，區分類別查詢和指定個體 | 找到正確候選時間、位置誤差、查無時錯報比例、任務中人工介入次數 |
| E8 通訊 | 有線、專用 Wi-Fi、場地 Wi-Fi，各測無影像、地圖、影像並發 | 相同配置與距離，建議每組 10 分鐘 | RTT p95、收令間隔 p99、峰值頻寬、中斷時間、恢復後是否誤動 |

採樣前先約定失敗條件、樣本數與評估方法。例如每組先做 5 次探索測試，再依變異規劃正式樣本。未完成的回合保留在分母，另列超時原因。位置真值用獨立捲尺、地板標記或外部量測，避免用同一套 ARKit 同時當預測和真值。網路初始設計目標可用控制端到 Hub RTT p95 < 50 ms、持續操控收令間隔 p99 < 150 ms，尚未量測。預設 500 ms 收令逾時不能推導物理煞停距離。

**圖 8A　逐步接上實車的驗收流程｜規劃**

```mermaid
flowchart TD
    A["確認車板、輪距、外包尺寸、電池與手機固定"] --> B["隔離測試 Hub，確認身分與參數"]
    B --> C["輪子架空，核對方向、急停、逾時、斷線"]
    C --> D{"能可靠停止且重連不自行起步？"}
    D -->|"否"| X["停止試驗，記錄版本及失敗原因"]
    D -->|"是"| E["空曠封閉區低速測距與旋轉，人工監督"]
    E --> F["人工啟動校正，記錄原值與擬合結果"]
    F --> G["固定參數與暫時補償對照"]
    G --> H["靜態障礙路徑預覽，獨立核對淨空"]
    H --> I{"已另行完成閉環控制和失效驗證？"}
    I -->|"否"| J["報告目前可證明的預覽與手動測試"]
    I -->|"是"| K["受控環境逐步進行任務驗收"]
```

### 8.3 可直接交給簡報製作者的分鏡

| 頁 | 一頁要回答的一個問題 | 建議圖與證據 |
|---|---|---|
| 1 | 找到一個背包需要哪三種資訊？ | 第 1 章情境，放實景、偵測框、地圖點。素材不足時以圖 1B 代替 |
| 2 | 為什麼是手機加車端？ | 圖 1A，三色標示感知、傳輸和本機控制 |
| 3 | 看過房間後如何再定位？ | 圖 3B 或 3C，並排地圖與保存檔用途 |
| 4 | 一張照片如何得到公尺座標？ | 圖 3D 與第 4 章補邊算例，只留中心射線與相機變換 |
| 5 | 為什麼轉頭後不會忘記？ | 圖 3E，三格連續畫面示意保留、遮擋、確認移除 |
| 6 | 怎麼兼顧低傳輸量與漏包修復？ | 圖 2D、7.2 序列化數據。明標算例與量測層次 |
| 7 | AI 放在哪裡？ | 圖 4A 或 4B，並列兩條路徑，以 E4 報告實測 |
| 8 | 能搜尋的是類別還是特定身分？ | 圖 6F，實際近期觀測和 demo 分頁分開 |
| 9 | 路徑怎麼避開障礙？ | 圖 6E 與轉角淨空，註明預覽、未知、無解三種狀態 |
| 10 | 如何適應輪胎與地面？ | 圖 5C、5D 選一張，搭配 E6 直行偏移實測或待測設計 |
| 11 | 怎麼驗證系統真的有效？ | 7.4 測試表與挑選的實驗。沒有數據的圖改用實驗設計 |
| 12 | 目前邊界和下一個里程碑？ | 圖 8A，分開標示已到達與尚未到達的步驟 |

簡報時將 Mermaid 渲染成 SVG 或重畫為可編輯形狀。每頁最多保留一個主要因果關係，細節圖拆成數張，保留原圖號、條件、箭頭方向與失敗分支。照片、縮圖和分數須標記資料來源。若要 5 分鐘版，使用第 1、2、5、6、9、11、12 頁，聚焦一項實驗。若要完整書面報告，增加相關研究、材料與方法、誤差來源、限制、倫理與分工。

**可複製給下一個 agent 的工作說明**

> 僅依這份手冊與另附的實驗原始紀錄製作繁中期末簡報。先列出已知題目、受眾、時長、硬體與待補證據。缺項留為「待確認」。逐頁提供標題、核心論點、引用章節或圖號、可重畫的圖、講稿和可能被問的問題。將實作、模擬、設計預算、實測和未來工作分開。不得把測試通過數換算成準確率，不得把示範照片分數當實驗，不得宣稱已完成自主尋人、RL 上車、指定人物辨識或未量測的效能。

<a id="chapter-a"></a>

## 附錄 A　全部 topic 一覽

共 23 項，11 項 state、8 項 stream、4 項 command，其中 7 項有磁碟保存。命令的 owner 指接受並執行請求的角色。表中「僅記憶體」指 Hub 保留最後狀態，其他本機資料另計。

| 名稱 | kind | owner | 訊息 | Hub 保存 | 用途 |
|---|---|---|---|---|---|
| `calibration/start` | command | robot | `StartCalibration` | 無 | 要求開始校正，可排定 Hub 時間 |
| `calibration/cancel` | command | robot | `CancelCalibration` | 無 | 取消校正，空 payload 仍需 Reply |
| `calibration/status` | state | robot | `CalibrationStatus` | 僅記憶體 | 階段、進度、排程與錯誤文字 |
| `calibration/observation` | state | robot | `DriveObservation` | 僅記憶體 | 滑動觀測、左右比例、分散度與暫時補償 |
| `camera/frame` | stream | phone | `CameraFrame` | 無 | 單張旋正影像、時間與可用的內外參 |
| `control/state` | state | robot | `ControlState` | 磁碟 | 控制權、駕駛者與急停原因 |
| `control/set_mode` | command | robot | `SetControlMode` | 無 | 請求手動或指定自主 pilot |
| `control/estop` | command | robot | `SetEstop` | 無 | 上鎖或解除急停，另看 control/state |
| `drive/command` | stream | any | `DriveCommand` | 無 | 連續速度或左右輪輸出要求 |
| `drive/params` | state | any | `DriveParams` | 磁碟 | 驅動模型、限制與自適應開關 |
| `drive/state` | stream | robot | `DriveState` | 無 | 已套用的輸出及逾時旗標 |
| `hub/presence` | state | hub | `Presence` | 僅記憶體 | 各連線身分、時間與 RTT |
| `perception/config` | state | any | `PerceptionConfig` | 磁碟 | 模型、推論位置、門檻、畫面與速率 |
| `perception/detections` | stream | any | `Detections` | 無 | 本機或遠端的影格偵測 |
| `perception/located_detections` | stream | phone | `Detections` | 無 | 由手機投影到同房間的觀測 |
| `spatial/phone_pose` | stream | phone | `PhonePose` | 無 | 世界姿態、定位狀態、擷取時間與房間 |
| `spatial/room_map` | state | phone | `RoomMap` | 磁碟 | 目前啟用的房間幾何 |
| `spatial/phone_mount` | state | any | `PhoneMount` | 磁碟 | 相機相對底盤的位置和偏航 |
| `spatial/surface_update` | stream | phone | `SurfaceUpdate` | 無 | 指定場景的全量或增刪格子 |
| `spatial/surface_interest` | stream | dashboard | `SurfaceInterest` | 無 | 訂閱深度、要求補快照、續期路徑檢查 |
| `spatial/route_preview` | state | dashboard | `RoutePreview` | 僅記憶體 | 途經點、路線、車身、風險及無解標誌 |
| `spatial/room_library` | state | phone | `RoomLibrary` | 磁碟 | 已儲存房間的結構化地圖清單 |
| `spatial/map_annotations` | state | dashboard | `MapAnnotations` | 磁碟 | 房間別名、物件文字與自訂區域 |

<a id="chapter-b"></a>

## 附錄 B　線上資料字典

依當日 `contracts/proto/jbot/v1/` 的八份 schema 擷取。每個訊息列出「欄號、型別、欄名」。repeated 是序列，oneof 表示其內欄位互斥，enum 的數字代表取值。欄號決定線上相容性，重新命名或新增欄位要同步檢查舊客戶端。未填純量通常得到零值，業務邏輯另有預設。子訊息未設定與全零座標有不同含義。

- 距離採公尺，速度 m/s，角度 rad，角速度 rad/s。四元數以 x、y、z、w 給出，房間世界座標為右手系，Y 向上。矩形框在旋正影像以左上為原點，寬高和位置正規化到 0–1。
- Unix 奈秒紀錄擷取、傳送或排程時刻，三者不可互換。TimeSync 的 client_sent_ns 由本端填入供回傳對時。JavaScript 處理 64 位時間戳要保留精度，勿先轉一般 Number 再做影格配對。
- 圖片 bytes、Publish payload 和 Call payload 必須用外層型別或 topic 判讀。fixed32 體素鍵是位元封裝，索引和位置的換算見第 3 章。RoutePreview 的 blocked_segments、unknown_segments 是路段索引。

### calibration.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| enum `CalibrationPhase` | `0 CALIBRATION_PHASE_UNSPECIFIED` · `1 CALIBRATION_PHASE_IDLE` · `2 CALIBRATION_PHASE_SCHEDULED` · `3 CALIBRATION_PHASE_RUNNING` · `4 CALIBRATION_PHASE_SUCCEEDED` · `5 CALIBRATION_PHASE_FAILED` |
| message `StartCalibration` | `1 fixed64 start_at_unix_ns` |
| message `CancelCalibration` | 空訊息 |
| message `CalibrationStatus` | `1 CalibrationPhase phase` · `2 fixed64 start_at_unix_ns` · `3 float progress` · `4 string message` |
| message `DriveObservation` | `1 uint32 windows` · `2 float left_ratio` · `3 float right_ratio` · `4 float spread` · `5 fixed64 captured_at_unix_ns` · `6 float left_trim` · `7 float right_trim` · `8 bool check_calibration` |

### common.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| message `Vector3` | `1 float x` · `2 float y` · `3 float z` |
| message `Quaternion` | `1 float x` · `2 float y` · `3 float z` · `4 float w` |
| message `Pose` | `1 Vector3 position` · `2 Quaternion orientation` |

### control.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| enum `ControlMode` | `0 CONTROL_MODE_UNSPECIFIED` · `1 CONTROL_MODE_MANUAL` · `2 CONTROL_MODE_AUTONOMOUS` · `3 CONTROL_MODE_CALIBRATION` · `4 CONTROL_MODE_ESTOPPED` |
| message `ControlState` | `1 ControlMode mode` · `2 Sender pilot` · `3 Sender estopped_by` · `4 string estop_reason` |
| message `SetControlMode` | `1 ControlMode mode` · `2 Sender pilot` |
| message `SetEstop` | `1 bool engaged` · `2 string reason` |

### drive.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| message `DriveCommand` | **oneof target** · `1 Twist twist` · `2 WheelDuty wheel_duty` |
| message `Twist` | `1 float linear_mps` · `2 float angular_rps` |
| message `WheelDuty` | `1 float left` · `2 float right` |
| message `DriveParams` | `1 float left_mps_per_duty` · `2 float right_mps_per_duty` · `3 float left_deadband` · `4 float right_deadband` · `5 float track_width_m` · `6 float max_duty` · `7 uint32 command_timeout_ms` · `8 bool adaptive_trim` |
| message `DriveState` | `1 WheelDuty applied` · `2 bool timed_out` |

### hub.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| message `Peer` | `1 Role role` · `2 string name` · `3 fixed64 connected_at_unix_ns` · `4 uint32 round_trip_us` |
| message `Presence` | `1 repeated Peer peers` |

### perception.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| enum `ImageEncoding` | `0 IMAGE_ENCODING_UNSPECIFIED` · `1 IMAGE_ENCODING_JPEG` · `2 IMAGE_ENCODING_HEIC` |
| message `CameraIntrinsics` | `1 float fx` · `2 float fy` · `3 float cx` · `4 float cy` |
| message `CameraFrame` | `1 uint64 frame_id` · `2 fixed64 captured_at_unix_ns` · `3 uint32 width` · `4 uint32 height` · `5 ImageEncoding encoding` · `6 bytes data` · `7 CameraIntrinsics intrinsics` · `8 Pose camera_pose` |
| message `BoundingBox` | `1 float x` · `2 float y` · `3 float width` · `4 float height` |
| message `Detection` | `1 BoundingBox box` · `2 uint32 class_id` · `3 string label` · `4 float confidence` · `5 uint64 track_id` · `6 Vector3 position` |
| enum `InferenceBackend` | `0 INFERENCE_BACKEND_UNSPECIFIED` · `1 INFERENCE_BACKEND_OFF` · `2 INFERENCE_BACKEND_ON_DEVICE` · `3 INFERENCE_BACKEND_REMOTE` |
| message `Detections` | `1 uint64 frame_id` · `2 fixed64 captured_at_unix_ns` · `3 repeated Detection detections` · `4 string model` · `5 InferenceBackend backend` · `6 float inference_ms` · `7 string room_id` |
| message `PerceptionConfig` | `1 InferenceBackend backend` · `2 string model` · `3 float confidence_threshold` · `4 uint32 max_fps` · `5 uint32 frame_max_side` · `6 float frame_quality` · `7 uint32 on_device_max_fps` |

### spatial.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| enum `TrackingState` | `0 TRACKING_STATE_UNSPECIFIED` · `1 TRACKING_STATE_NO_MAP` · `2 TRACKING_STATE_RELOCALIZING` · `3 TRACKING_STATE_TRACKING` · `4 TRACKING_STATE_LIMITED` |
| message `PhonePose` | `1 Pose pose` · `2 TrackingState tracking` · `3 fixed64 captured_at_unix_ns` · `4 string room_id` |
| enum `SurfaceKind` | `0 SURFACE_KIND_UNSPECIFIED` · `1 SURFACE_KIND_WALL` · `2 SURFACE_KIND_DOOR` · `3 SURFACE_KIND_WINDOW` · `4 SURFACE_KIND_OPENING` · `5 SURFACE_KIND_FLOOR` |
| message `RoomSurface` | `1 SurfaceKind kind` · `2 Pose pose` · `3 Vector3 size` · `4 repeated Vector3 polygon` |
| message `RoomObject` | `1 string category` · `2 Pose pose` · `3 Vector3 size` |
| message `RoomMap` | `1 string id` · `2 string name` · `3 fixed64 scanned_at_unix_ns` · `4 repeated RoomSurface surfaces` · `5 repeated RoomObject objects` · `6 repeated RoomSection sections` |
| message `RoomSection` | `1 string label` · `2 Vector3 center` |
| message `RoomLibrary` | `1 repeated RoomMap maps` |
| message `MapLabel` | `1 string key` · `2 string text` · `3 Vector3 center` · `4 float width_m` · `5 float depth_m` |
| message `RoomLabels` | `1 string room_id` · `2 fixed64 scanned_at_unix_ns` · `3 repeated MapLabel labels` · `4 string title` |
| message `MapAnnotations` | `1 repeated RoomLabels rooms` |
| message `PhoneMount` | `1 float forward_m` · `2 float left_m` · `3 float yaw_rad` |
| message `SurfaceUpdate` | `1 string room_id` · `2 string session_id` · `3 uint32 revision` · `4 bool snapshot` · `5 repeated fixed32 added` · `6 repeated fixed32 removed` |
| message `SurfaceInterest` | `1 bool needs_snapshot` · `2 uint64 active_check` |
| message `RoutePreview` | `1 string room_id` · `2 repeated Vector3 waypoints` · `3 repeated Vector3 path` · `4 float clearance_m` · `5 float body_width_m` · `6 repeated uint32 blocked_segments` · `7 repeated uint32 unknown_segments` · `8 float body_length_m` · `9 uint64 depth_check` · `10 bool no_route` |

### sync.proto

| 類別與型別 | 欄位或列舉值 |
|---|---|
| enum `Role` | `0 ROLE_UNSPECIFIED` · `1 ROLE_ROBOT` · `2 ROLE_PHONE` · `3 ROLE_DASHBOARD` · `4 ROLE_SERVICE` |
| message `Frame` | **oneof body** · `1 Hello hello` · `2 Subscribe subscribe` · `3 Publish publish` · `4 Call call` · `5 Reply reply` · `6 TimeSync time_sync` · `7 Welcome welcome` · `8 AttachDatagram attach_datagram` · `9 Serve serve` |
| message `Hello` | `1 Role role` · `2 string client_name` · `3 string token` |
| enum `CloseCode` | `0 CLOSE_CODE_UNSPECIFIED` · `4001 CLOSE_CODE_TOKEN_REJECTED` · `4009 CLOSE_CODE_SERVE_CONFLICT` |
| message `Welcome` | `1 fixed64 session_token` · `2 uint32 udp_port` |
| message `AttachDatagram` | `1 fixed64 session_token` |
| message `Sender` | `1 Role role` · `2 string name` |
| message `Serve` | `1 repeated string topics` |
| message `Subscribe` | `1 repeated string topics` · `2 repeated string remove_streams` |
| message `Publish` | `1 string topic` · `2 uint64 seq` · `3 fixed64 sent_at_unix_ns` · `4 bytes payload` · `5 Sender sender` |
| message `Call` | `1 uint32 call_id` · `2 string topic` · `3 bytes payload` · `4 Sender sender` |
| message `Reply` | `1 uint32 call_id` · `2 bool ok` · `3 string error` |
| message `TimeSync` | `1 fixed64 client_sent_ns` · `2 fixed64 hub_unix_ns` · `3 uint32 round_trip_us` |

本版共 47 個 message 與 8 個 enum，合計 210 個欄位和列舉值。

<a id="chapter-c"></a>

## 附錄 C　持續更新與實驗紀錄

### C.1 接手時先核對哪些來源

| 有變動的部分 | 先讀的來源 | 同步更新 |
|---|---|---|
| 題目、展示範圍、任務成功定義 | 團隊決議、課程規範、實驗紀錄 | 首頁摘要、8.1、8.3。保留未決項目，不代填人名 |
| 感測、手機 API 與作業系統 | `ios/project.yml`、`ios/Packages/JBotKit/Package.swift`、`JBotSpatial`、`JBotMap` 與 Apple SDK | 3、4、圖 3A–E。能力檢查、可用 OS、降級策略一併記 |
| 影像與辨識 | `JBotPerception`、`inference/src/jbot_inference`、`ios/Resources/Models` | 4、6、E4/E7。模型檔版本、前處理、資料切分和授權來源 |
| 網路與資料型別 | `contracts`、`pylib`、`hub`、`JBotSync`、`dashboard/src/sync` | 2、7、附錄 A/B。逐項比對欄號、型別、發送者、持久性和錯誤處理 |
| 輪子、底盤與安裝 | `robot/src/jbot_robot`、`robot/deploy`、實車尺寸及參數匯出 | 5、7、E5/E6。附校正前後值、失敗記錄及回復方式 |
| 地圖與規劃 | `dashboard/src/features/map`、`features/library`、`features/search`、手機 AR 畫面 | 1、3、6。同步圖例、截圖、演算法閾值和未完成的控制閉環 |

延伸閱讀以同個工作區為準。`docs/architecture.md` 解釋架構取捨，`docs/field-network.md` 記載接線，`docs/spatial-review.md` 和 `docs/roomplan-validation.md` 列驗收思路。`docs/research/ios-spatial-imaging-apis.md` 是 SDK 能力盤點，API 出現在研究筆記中不代表 App 已經呼叫。`docs/implementation-handoff.md` 是歷史進度，若內容與當前程式衝突，必須先核對版本與測試。

### C.2 每次接車或改版時的更新步驟

1. 記錄日期、Git commit、有無未提交修改、手機和車板型號、OS、模型版本、電量、網路拓撲、地面及環境。正式實驗前保存可重現的版本和設定，移除權杖、裝置識別碼、住址與不必要的個資。
2. 按上表從實際程式與測試重查差異，修訂相關流程圖、欄位表、頻率、超時、容量和失效行為。契約新增時重新統計 YAML、message、enum 及欄位。更換設備時重新量封包和延遲。
3. 為每次實驗分配唯一 Run ID。把原始數據保存到受控位置，手冊只放摘要和可追溯的相對路徑。任何從「規劃」升級為「已驗證」的主張附上環境、樣本數、指標、結果和失敗例。
4. 檢查 Mermaid 圖可渲染，抽查投影片使用的主張均能回到程式或資料。更新文件日期和變更表。先前結果應留下當時條件，避免新舊硬體數據混用。
5. 如實車型號、控制權、路徑規劃位置或模型改變，重新檢查首頁系統圖、實驗對照與簡報分鏡。這份手冊需要隨工作更新，未設定自動監看或定期改寫。

### C.3 每輪紀錄範本

| 欄位 | 填寫內容 |
|---|---|
| Run ID／日期／負責人／問題 | 待填 |
| 程式版本、設定快照、資料來源、真值量法 | 待填 |
| 裝置、載板、馬達、輪距、外包長寬、支架偏移與載重 | 待量，註明單位和量具 |
| 場地、光線、地材、障礙配置、拍攝同意 | 待填 |
| Hub 位置、通訊介面、推論模型、熱狀態 | 待填 |
| 對照組、實驗組、重複次數、停止與失敗條件 | 試驗前填寫 |
| 成功數／全部回合、原始值、p50、p95、最大值 | 待量，樣本過少時列全部數值 |
| 失敗案例、排除原因、人工介入與安全事件 | 待填，零事件也明記 |
| 日誌、原始資料、影片、截圖與圖表來源 | 待填，保留可追查的位置 |
| 本輪支持的結論、無法回答的問題、下一輪變因 | 待填 |

### C.4 變更表

| 日期 | 範圍 | 記錄與證據 |
|---|---|---|
| 2026-12-13 | 第一版工作區盤點 | 建立 8 章、流程圖、完整契約字典、離線封包算例、測試快照與實驗設計。尚待確認正式題目和整車硬體 |
