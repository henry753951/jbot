# JBot 找人與找物的模型選擇

建議先在伺服器離線比較，iPhone 保留相機姿態、短期追蹤與決策。每段軌跡挑幾張清楚、角度不同的影像，依查詢方式選模型。**只有經同意登錄、通過開放集門檻的人臉才顯示姓名**。背影、衣著和文字只用來找候選人，失去目標時允許回報「找不到」。

## 哪些結果可以比較

下表是作者公布的百分比，尚未在 JBot 實測。每列只比較同一資料集、同一指標的結果。Rank-1／R@1 衡量第一名命中率，mAP 衡量整體排序品質。兩者都無法單獨說明目標不在場時會不會誤認。

| 使用情境 | 建議先測 | 公開基準與解讀 |
| --- | --- | --- |
| 用已登錄的臉，在多人中找某人 | ArcFace 作基準，與 SFace 比較。先做臉部對齊，模糊或過小就暫緩判定。 | [SFace 表 IX](https://arxiv.org/pdf/2205.12010#page=10) 在 IJB-C 1:N、MS1MV2、ResNet-100，固定陌生查詢誤報率 FPIR 為 1%，ArcFace 辨識率 **90.32%**、SFace **92.41%**。這是同一研究重訓的結果，不能套用到同名輕量模型。 |
| 拿全身照找穿同套衣服的人 | 單支移動相機先用 CLIP-ReID ViT-B/16，避免依賴訓練場地的相機編號。 | [CLIP-ReID 原論文](https://arxiv.org/pdf/2211.13977#page=6) 在 MSMT17 的 mAP／Rank-1 為 **73.4／88.7%**，加相機資訊與重疊切片（SIE＋OLP）為 **75.8／89.7%**。[DiffReID](https://github.com/AWangYQ/DiffReID) 報告 **79.0／91.2%**，但作者的權重下載欄仍列為待發布，先保留作比較。 |
| 輸入「穿白帽 T、背黑色斜背包的人」 | 用 ViSeLA 的多語文字與行人影像編碼器，先快取全身裁圖特徵。 | [ViSeLA 表 2](https://github.com/Flame-Chasers/ViSeLA#multilingual-retrieval-table-2) 的 CUHK-PEDES(M) 中文 R@1／mAP，ViSeLA 為 **77.29／69.72%**，Bi-IRRA 為 **76.55／68.05%**，兩者預訓練資料不同。[公開的 baseline router](https://github.com/Flame-Chasers/ViSeLA#released-checkpoints) 只報四語平均 **76.78／68.67%**，繁體中文短句須另測。 |
| 拿照片找特定背包或杯子 | 先測 DINOv2 ViT-B/14，以多視角登錄裁圖比對。若延遲過高，再測 S/14。 | [DINOv2 表 9](https://arxiv.org/pdf/2304.07193#page=14) 的 Oxford Hard／Paris Hard 地標檢索 mAP，B/14 為 **49.5／78.6%**，S/14 為 **43.2／68.5%**。家用品要另測同款不同件，沒有可見差異時保留多個候選。 |

## 部署與驗證

- **權重授權**需逐一核對。[InsightFace](https://github.com/deepinsight/insightface#license) 提供的預訓練模型限非商業研究，其他用途需另洽授權。[CLIP-ReID](https://github.com/Syliz517/CLIP-ReID) 與 [ViSeLA](https://github.com/Flame-Chasers/ViSeLA#contributing-and-license) 原始碼採 MIT，下載權重和資料集仍要核對個別條款。[標準 DINOv2](https://github.com/facebookresearch/dinov2#license) 的程式與權重採 Apache-2.0。
- **場測要包含找不到的情況**。分開拍攝登錄、驗證和測試影片，避免相鄰影格跨組。加入背光、低角度、遮擋、同衣不同人、同人換衣與相似物件。用驗證組設定每個模型的拒答門檻，再固定門檻測試。不要直接平均不同模型的原始相似度。
- **以一次搜尋為單位**，分別記錄目標在場時正確報出第一名的比例、目標缺席時仍回報候選的比例，以及從取像到顯示結果的第 95 百分位延遲。附上登錄規模與查詢數。若評估手機端推論，另測持續運作時的溫度和掉幀。
