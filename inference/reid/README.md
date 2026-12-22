# 離線 ReID 評估

從專案根目錄執行。範例使用手寫分數，不需模型、照片或運行中的 hub。

```sh
cd inference
uv run --locked python -m jbot_inference.reid_eval reid/synthetic.csv --max-fpir 0.01
uv run --locked pytest -q tests/test_reid_eval.py
```

若只要試跑 CLI，可在 inference 直接執行 `uv run --no-project --python 3.12 src/jbot_inference/reid_eval.py reid/synthetic.csv`，只用標準函式庫。

## 準備資料

沿用 [synthetic.csv](synthetic.csv) 的欄位順序。每列是一條查詢軌跡與一條圖庫軌跡的配對，每個 split 都要列出完整配對，包含無分數的列。

- `split` 填 `val` 或 `test`。兩組各需已知與未知查詢。以不同拍攝場次切分，避免相鄰畫格外洩。
- `query`、`gallery` 是全域唯一的軌跡代號，不能跨角色或跨組重用。`identity` 是圖庫身分，可對應多條軌跡。`truth` 是查詢的正確身分，圖庫沒有此人或物時留白。
- `face,body,text,object` 是已彙整至軌跡層級、可互相比較的相似度，範圍 0 到 1，越高越相似。缺值留白，0 是有效分數。人與物分檔評估。工具不負責從影像提取特徵。

## 解讀 JSON

`fused` 對每對軌跡可用的分數取等權平均。只採用驗證集曾出現的訊號，另列各單項與移除單項的結果。沒有分數的候選不參與排名，全缺時拒認。分數相同時依圖庫軌跡代號升冪排序。

各組合分別用驗證集未知查詢的最高分，選出符合 FPIR 上限的最低非負浮點門檻。最高分達門檻即接受，邊界同分整組處理。測試沿用門檻，可能超過目標誤認率。

- Rank-1、Rank-5 計算已知查詢前一、前五條軌跡命中率。mAP 對每個已知查詢的平均精確率取平均，分母包含缺分的正確軌跡。三者均在套用門檻前計算。
- FPIR 是未知查詢被接受的比例。TPIR 是已知查詢第一名正確且被接受的比例。

合成範例的融合測試結果為 Rank-1、Rank-5 各 100%，mAP 約 91.67%，FPIR、TPIR 各 50%。驗證集只有一筆未知查詢，只供核對計算，無法證明模型達到 1% 誤認率。

## 用照片產生真實 face 分數

在 `inference/` 執行。本機已將 [YuNet](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet) 與 [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) 放在 Git 忽略的 `var/reid/`。換機後可用以下命令取得相同檔案，腳本會核對 SHA-256。使用既有環境中隨 Ultralytics 安裝的 OpenCV。

```sh
mkdir -p var/reid
for model in face_detection_yunet/face_detection_yunet_2023mar.onnx face_recognition_sface/face_recognition_sface_2021dec.onnx
do
  curl -fLsS "https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/$model" -o "var/reid/${model##*/}"
done
uv run --locked python reid/photos.py --smoke
```

用已同意的單人照片建立 `var/reid/manifest.csv`，路徑相對於清單。以下是最小格式，每條軌跡取一張代表照。實驗需更多不同人物，且查詢和圖庫要不同場次。未知查詢的 identity 留空。不要把照片或輸出加入 Git。

```csv
split,role,track,identity,path
val,gallery,g01,A,day1/a.jpg
val,query,q01,A,day2/a.jpg
val,query,q02,,day2/b.jpg
test,gallery,g02,C,day3/c.jpg
test,query,q03,C,day4/c.jpg
test,query,q04,,day4/d.jpg
```

```sh
uv run --locked python reid/photos.py --manifest var/reid/manifest.csv > var/reid/pairs.csv
uv run --locked python -m jbot_inference.reid_eval var/reid/pairs.csv --max-fpir 0.01
```

每張圖恰好偵測一張臉才對齊、編碼。無臉或多人保留缺值，避免選錯人。向量只留在記憶體。輸出為 (1 + cosine) / 2，並非機率。完全相同的檔案會被拒絕，近重複與錯誤標註需人工檢查。`--smoke` 用 Ultralytics 範例照片裁切兩張臉，檢查同圖鏡像的分數高於另一張臉。計時包含翻轉、偵測、對齊和編碼，不含載入、影像解碼或傳輸。
