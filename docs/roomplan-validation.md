# JBot 同層兩室實機驗證

**尚無實機量測結果。** 以下次數、時間窗與配對距離是首輪試驗設計，不能當作產品精度或 Apple 保證。先驗證相鄰兩室能否各自重現，再決定是否值得擴大到整層。全程手持或固定手機，車輪不需動作。

## 一次布置，重複使用

選相鄰的 A、B 兩室，至少涵蓋一扇有門板的門、無門板開口、凹角和兩件同類家具。若有開放式餐廚，一併測分區。先畫實測平面圖，編號門框、家具及用途區，記錄無法判定的區域。每室固定掃描起點、繞行方向、測站和鏡頭朝向，獨立掃描三次。各次保持門況、照明與家具相同，另做一次開關門對照。

每張圖用兩個相距較遠、可辨認的牆角對齊實測 XZ 平面，只允許平移、旋轉。另留第三個不共線牆角檢查誤差，禁止用待測門框校正。記錄手機型號、iOS、程式版本、照度、鏡頭離地高度、地圖 ID 與掃描時間。留存未修訂的 `spatial/room_map`，另列人工修改和畫面顯示差異。

## 依序執行四組測試

### 1. 門、輪廓和標籤

- 在同一面牆上按中心距離由近到遠一對一配對，門與開口先不分類，中心距離上限先定 0.5 m。分別統計門、開口、窗的混淆、漏報和重複。比較門框內緣間寬度與 `size.x`，另報中心水平偏差。左右內緣、門板寬和實際可過車淨寬需分開記錄。[RoomMapBuilder](../ios/Packages/JBotKit/Sources/JBotSpatial/RoomMapBuilder.swift) 未保留門的開關狀態，無法以此判斷通行。
- 家具按實測占地與預測包圍盒投影的交並比由高到低一對一配對，首輪取 ≥ 0.5。逐類報精確率（正確數／預測數）、召回率（正確數／實物數），分母為零記「無樣本」。錯類同時計入預測類誤報和真實類漏報。
- 把 [Section](https://developer.apple.com/documentation/roomplan/capturedroom/section) 中心落在預先圈定的同用途區內算命中，每區一次。未知、重複、落在區外及漏標分列。中心不代表邊界。核對凹角和地板面積相對誤差，另列缺少輪廓的次數。[polygonCorners](https://developer.apple.com/documentation/roomplan/capturedroom/surface/polygoncorners) 由手機轉成世界座標，讀圖時直接取 XZ。

### 2. 冷啟動及跨室切換

每室取第一張圖，各重複三輪。先在原起點冷啟動，再改用車載高度和不同朝向冷啟動。接著在 B 室內背對門、看不到 A 室時載入 A 圖，觀察 30 秒，再切 B 圖。反向重複。不要把剛儲存後沿用原座標的追蹤算成重新定位。

從啟用地圖計時，記錄首次連續 2 秒 `tracking` 且 `spatial/phone_pose.room_id` 相符的起始時間，再核對測站的鏡頭水平位置與朝向。分報成功次數、逾時、錯室誤匹配、位置與角度誤差。錯室進入追蹤即需調查，ID 相符只能確認載入哪張圖。切換期間檢查舊位置有無疊到新圖。

Apple 說明 [initialWorldMap](https://developer.apple.com/documentation/arkit/arworldtrackingconfiguration/initialworldmap) 可能無限等待。[JBot 開始新掃描](../ios/Packages/JBotKit/Sources/JBotSpatial/ARKitSpatialSession.swift) 會重設追蹤。兩室各自定位成功仍無法證明整層對齊，[合併房間](https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure)另需共同座標。

### 3. 即時物件位置

開啟手機深度及偵測，使用模型能辨識、正面平坦的固定目標。在 1、2、4 m 各拍中央與偏側兩個位置，每組停 10 秒，手機端與遠端各跑一輪。另以遮擋、反光、關閉深度與切換地圖測試缺值。用影格編號及擷取時間配對兩個偵測 topic，記錄未偵測、已偵測但無位置、有效定位三種數量。發布有限速，定位覆蓋率按每秒有偵測的時間窗中至少一次有效定位的比例計算。

[DepthGrid](../ios/Packages/JBotKit/Sources/JBotSpatial/DepthGrid.swift) 在 33 × 25 格中採用框中央半寬、半高內至少三個 0.2–5 m 有效值的中位數，再沿框中心反投影。估計點接近可見表面，背景也可能混入。以鏡頭光心到目標正面的軸向距離比深度，偏側時不能直接拿斜距比較。另用實測目標平面與框中心視線的交點比世界位置，報水平及高度誤差。別用車頭、物件重心或地面投影替代。參考 Apple [深度圖](https://developer.apple.com/documentation/arkit/ardepthdata/depthmap)與[信心圖](https://developer.apple.com/documentation/arkit/ardepthdata/confidencemap)。

### 4. 效能和頻寬

固定同一 Wi-Fi、訂閱端、視角和影像設定。每組暖機 15 秒、量測 60 秒，再反向跑一輪。依序比較純追蹤、加深度、加手機偵測、改遠端偵測。另比較開關即時表面檢視，關閉後等超過 6 秒讓[訂閱意願](../ios/App/SurfacePublisher.swift)過期。

- 用 Instruments 記錄主執行緒耗時、記憶體峰值、掉幀、熱狀態與偵測延遲。以 Hub 同一接收點統計各 topic 的訊息數與 payload 位元組，平均 kbit/s 為總位元組 × 8 ÷ 秒數 ÷ 1000。實際網路流量另計 WebSocket 及 UDP，避免把 Hub 扇出重複算成手機上傳。
- 單列重連、改名與刪除時的 `spatial/room_library` 大小和更新耗時。確認靜止且無編輯時不隨姿態重傳。[定位發布](../ios/Packages/JBotKit/Sources/JBotPerception/Perception.swift)間隔設定至少 334 ms，擷取超過 1 秒的結果應被捨棄。分開看發送端與接收端，網路延遲可能造成成批抵達。

## 回報格式

每列記「版本、場景、地圖 ID、輪次、條件、樣本數、命中／失敗數、誤差及單位、異常原因」。三次掃描列原始值與中位數，連續資料另列第 95 百分位。保留所有失敗及缺值，避免只計成功樣本。優先追查錯室誤匹配、跨圖殘影與無深度仍有位置的案例。
