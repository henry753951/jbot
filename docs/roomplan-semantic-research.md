# JBot 室內掃描能自動標出什麼？

在支援 RoomPlan 的 LiDAR iPhone 上，沿用一次掃描完成後的 `CapturedRoom`，就能取得建築構件、常見家具與部分空間用途。可以把「廚房」標在辨識中心，把「餐桌」標在桌子的包圍盒上。**廚房邊界、桌邊可停靠點、今天的門是否能通行，都需要其他證據。** 這三者不能直接從標籤推出。

下文區分 Apple API、調查時的 JBot 流程與建議做法。已核對本機 iPhoneOS 27.2 SDK 的 RoomPlan Swift 介面，尚未以實機量測辨識率、定位誤差或效能。

## 一次掃描可取得的資料

| 資料 | Apple 提供的內容 | 在 JBot 上的解讀 |
| --- | --- | --- |
| [Surface](https://developer.apple.com/documentation/roomplan/capturedroom/surface) | 牆、門、窗、開口、地板。門類別攜帶 `isOpen`，另有 `completedEdges`、多邊形角點和可選的曲線資料 | 門的狀態只代表掃描當時的估計。舊資料缺值時保留未知，開口與窗戶應分開處理 |
| [Object](https://developer.apple.com/documentation/roomplan/capturedroom/object) | 物件類別、朝向及包圍盒。部分物件有細部屬性，例如桌面形狀、椅背或扶手 | 可以自動標出「桌子」。兩張桌子的用途或使用者取的名字需要另行確認 |
| [Section](https://developer.apple.com/documentation/roomplan/capturedroom/section) | `label`、三維 `center`、`story`。客廳、臥室、浴室、廚房、餐廳或 `unidentified` | 一次掃描可有多個區域。沒有提供各區輪廓、UUID 或信心值。不要把最近中心當作確定的區域歸屬 |

RoomPlan 的 [16 種物件類別](https://developer.apple.com/documentation/roomplan/capturedroom/object/category-swift.enum) 在 JBot 對應為儲物櫃、冰箱、爐具、床、水槽、洗衣／烘衣機、馬桶、浴缸、烤箱、洗碗機、桌子、沙發、椅子、壁爐、電視、樓梯。細部屬性可見於椅子、沙發、桌子和收納家具，不能假設每次辨識都會填入。杯子、人物、寵物等不在這組類別內。若要疊加相機偵測結果，需另外保存觀測時間、深度與相符的相機姿態，單張影像框無法唯一確定三維位置。

表面和物件都有識別碼、樓層、姿態、尺寸與高／中／低三級信心。不要把等級換算成未校準的機率。可選的 [parentIdentifier](https://developer.apple.com/documentation/roomplan/capturedroom/object/parentidentifier) 能描述水槽所屬的櫃體等關係。建議在同一份掃描內透過識別碼查找父元素，缺失時允許單獨顯示。重新掃描後，即使同一張桌子仍在原地，也不應依賴 UUID 維持相同。

## 幾何與座標

- JBot 的[共用契約](../contracts/proto/jbot/v1/common.proto)用公尺、右手座標、重力對齊的世界 +Y 朝上，地圖平面取世界 X、Z。原點取決於 AR 工作階段，地板高度不保證為零。[相機座標](https://developer.apple.com/documentation/arkit/arcamera/transform)的觀看方向是局部 −Z，與車身前方的定義不同。
- [RoomMapBuilder](../ios/Packages/JBotKit/Sources/JBotSpatial/RoomMapBuilder.swift) 取矩陣第 4 欄為平移，將前三欄正規化後轉成四元數，依 x、y、z、w 儲存。物件的局部 x、y、z 分別對應寬、高、深。平面矩形在局部 x、y 展開。地板也須套用自己的旋轉，別直接把矩形的局部 y 解讀為世界高度。
- Apple 明定 [polygonCorners](https://developer.apple.com/documentation/roomplan/capturedroom/surface/polygoncorners) 是平面局部座標，適用於不規則地板與高度不一的牆面。對每個角點算一次 `world = surface.transform * SIMD4<Float>(corner, 1)`，再取 `(world.x, world.z)` 繪製平面圖。若已轉成世界座標，顯示端不要重複套用姿態。有效輪廓須保留頂點順序及凹角。
- [dimensions](https://developer.apple.com/documentation/roomplan/capturedroom/surface/dimensions) 只給外接範圍。角點不足時可用矩形作顯示近似；弧形牆另看 `curve`。家具投影可由包圍盒八角轉到世界座標後取水平凸包。凹形地板不能同樣取凸包，否則會填入房間外的區域。桌下淨空、落差和細障礙物仍需現場觀測。

## 掃描、儲存與重新定位

1. [ARKitRoomScan](../ios/Packages/JBotKit/Sources/JBotSpatial/ARKitRoomScan.swift) 讓 `RoomCaptureView` 使用既有的 `ARSession`。掃描中只更新進度與引導。結束時呼叫 `stop(pauseARSession: false)`，再由 `RoomBuilder(options: [.beautifyObjects])` 建立最終結果。應以這份結果產生標籤，避免把多次即時更新累積為重複家具。[Apple 的掃描流程](https://developer.apple.com/videos/play/wwdc2022/10127/)也區分即時與後處理結果。
2. [SpatialSession](../ios/Packages/JBotKit/Sources/JBotSpatial/SpatialSession.swift) 在檢閱階段、世界建圖狀態達到 `.extending` 或 `.mapped` 時允許儲存。這是 JBot 的門檻，不能保證下次定位成功。[RoomMapStore](../ios/Packages/JBotKit/Sources/JBotSpatial/RoomMapStore.swift) 先寫到暫存目錄，再一次移到 `Application Support/RoomMaps/<id>/`。
3. `map.json` 保存地圖識別碼、名稱和建立時間，`layout.pb` 是供應用程式與其他端使用的 [RoomMap](../contracts/proto/jbot/v1/spatial.proto)，`room.json` 是最終 `CapturedRoom` 的編碼，`worldmap.arexperience` 是供 ARKit 重新定位的封存檔。掃描原始的 `CapturedRoomData` 未另行保存。模擬掃描可沒有 `room.json`。
4. 新版轉換另保存地板多邊形及空間中心與分類。舊圖若缺少兩類欄位且有可解碼的 `room.json`，會在手機端嘗試補齊，沿用 [RoomMapLibrary](../ios/Packages/JBotKit/Sources/JBotSpatial/RoomMapLibrary.swift) 的識別碼、最新名稱和建立時間。缺檔或解碼失敗時保留原圖，無從推知的欄位留空。跨程序資料沿用 Protobuf topic，原始房間和世界地圖留在手機。
5. 儲存當下可沿用同一工作階段。冷啟動或切換地圖則需載入 [initialWorldMap](https://developer.apple.com/documentation/arkit/arworldtrackingconfiguration/initialworldmap)。在正確地圖恢復正常追蹤前，只顯示靜態圖，暫停疊加即時位置。重新定位可能一直失敗，應能返回先前拍攝位置重試或退出。

## 多房間與效能

[ARKitSpatialSession.beginScan()](../ios/Packages/JBotKit/Sources/JBotSpatial/ARKitSpatialSession.swift) 每次都執行 `.resetTracking` 和 `.removeExistingAnchors`。即使使用同一個 session 物件，兩次獨立掃描的原點與方向仍可能不同。相同樓層、相同名稱或同一扇門都不足以直接對齊。

依照 [Apple 多房間範例](https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure)，連續掃描時應保留追蹤，移到下一間再開啟新的房間掃描。中斷後先用前次世界地圖重新定位。待各房間共用座標，再把各份 `CapturedRoom` 交給 `StructureBuilder.capturedStructure(from:)`。合併失敗應保留各房間原檔，不能把各自的世界地圖直接串接。

[WWDC23](https://developer.apple.com/videos/play/wwdc2023/10192/) 建議多房間以單層住宅、總面積約 186 平方公尺以內、照度至少 50 lux 為佳。這是建議的掃描條件，不能據此推算辨識精度。建議沿用現有背景編碼流程，僅在完成掃描或切換地圖時計算靜態輪廓與文字位置，姿態更新只重投影可見標籤。避免逐幀解碼整份房間檔或額外啟動相機。記錄 `deviceTooHot`、追蹤失敗與場景過大等錯誤，保留可重試的流程。

## 實機驗證清單

| 測試情境 | 檢查方式 |
| --- | --- |
| 同室兩張桌子、開放式餐廚 | 逐一比對實物與標籤，記錄漏標、誤標、重複和未知數。確認區域中心沒有被當作家具或停靠目標 |
| L 形地板、斜放的桌子、門窗 | 量測門寬與桌角位置，對照 2D、3D 與存檔重開結果，記錄公分誤差。檢查凹角、鏡像、軸向與重複旋轉 |
| 掃描後關門或搬動椅子 | 確認舊標籤仍代表掃描紀錄，路徑檢查不會把過時的門況或未觀測區視為可通行 |
| 手持掃描後改用車載高度 | 從同位置、不同方向、不同照明及錯誤房間分別冷啟動，記錄定位耗時與失敗次數。未匹配時不得顯示已定位的車身 |
| 相鄰房間與中途重啟 | 分別測連續追蹤、載入世界地圖後續掃及獨立重設。比對共牆與門洞是否重合，確認獨立重設的結果不會自動疊圖 |
| 大量標籤、舊圖、無 LiDAR | 以 Instruments 比較有無標籤的主執行緒時間、記憶體峰值、掉幀與溫度。另驗證舊圖可讀、缺少 RoomPlan 檔仍能顯示基本布局、不支援掃描時有提示 |

模擬器適合測試轉換、缺值與畫面。上述空間精度、車載視角重新定位、溫升及辨識品質，需記錄實機型號、iOS 版本與場景後才能下結論。
