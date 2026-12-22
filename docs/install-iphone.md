# 用 AltStore 安裝 JBot

JBot 沒有上架 App Store。Release 裡的 `JBot.ipa` 沒有簽章，要用你自己的 Apple
帳號簽章後才能安裝，AltStore 會代為處理。免費帳號就可以。

## 需要準備

- iPhone，iOS 26 以上。掃描房間需要 LiDAR，也就是 Pro 機型；其他機型可以安裝，但不能掃描。
- 一台 Mac（macOS 11 以上）或 Windows 電腦，以及傳輸線。
- 一個 Apple 帳號。介意的話可以另外申請一個專門用來側載。

請裝 **AltStore Classic**。AltStore PAL 是歐盟等地區用的另一個版本，不適用這份教學。

## 1. 在電腦安裝 AltServer

**Mac**

1. 下載 [AltServer](https://cdn.altstore.io/file/altstore/altserver.zip)，把 `AltServer.app` 放進「應用程式」。
2. 打開它，選單列會出現圖示。
3. 用線接上 iPhone，解鎖並信任這台電腦。
4. 在 Finder 選你的 iPhone，勾選「連接 Wi-Fi 時顯示此 iPhone」。

**Windows**

1. 從 Microsoft Store 安裝 [iTunes](https://apps.microsoft.com/detail/9pb2mz1zmb1s)。
2. 下載 [AltServer](https://cdn.altstore.io/file/altstore/altinstaller.zip)，解壓縮後執行 `Setup.exe`。
3. 以系統管理員身分執行 AltServer，防火牆詢問時允許私人網路。圖示在右下角工作列。
4. 用線接上 iPhone，解鎖並信任這台電腦。在 iTunes 登入，並開啟 Wi-Fi 同步。

## 2. 把 AltStore 裝到 iPhone

1. 點 AltServer 圖示，選 **Install AltStore**，再選你的 iPhone。
2. 輸入 Apple 帳號。AltStore 官方說明帳號密碼只會送給 Apple。
3. 等通知顯示安裝完成。
4. iPhone 到「設定 → 一般 → VPN 與裝置管理」，點你的 Apple 帳號並信任。
5. 到「設定 → 隱私權與安全性 → 開發者模式」打開，手機會重新開機。

## 3. 安裝 JBot

1. 用 iPhone 的 Safari 打開這個專案的 Releases 頁面，下載 `JBot.ipa`。
2. 確認電腦上的 AltServer 開著，而且手機和電腦在同一個 Wi-Fi，或用線接著。
3. 打開 AltStore，到 **My Apps**，點左上角的 **+**，選剛下載的 `JBot.ipa`。
4. 第一次開啟 JBot 時，允許相機和區域網路。

## 4. 連到你的 hub

App 需要一個 hub 才能連到車子和 Dashboard。

1. 在電腦上照 [README](../README.md) 執行 `just up`，終端機會印出存取密碼。
2. 手機和電腦連同一個 Wi-Fi。
3. JBot 裡到 Settings → Hub → Access Token，貼上密碼並儲存。

每個人請用自己的 hub。一個 hub 只接受一台車。

## 免費帳號的限制

- App **7 天後過期**，到期前在 AltStore 的 My Apps 按 **Refresh All**。這時 AltServer 要開著，手機和電腦在同一個 Wi-Fi。
- 一支手機最多同時有 3 個側載的 App，AltStore 自己也算一個。

## 裝不起來的話

| 狀況 | 處理 |
| --- | --- |
| 找不到 AltServer | 確認同一個 Wi-Fi，或改用線接。校園 Wi-Fi 常會擋裝置互連，可改用手機熱點 |
| 「不受信任的開發者」 | 重做第 2 步的信任 |
| 打開就說需要開發者模式 | 重做第 2 步的開發者模式 |
| App 打不開，之前可以 | 多半是過了 7 天，Refresh 一次 |
| 找不到 hub | 確認已允許區域網路（設定 → App → JBot），並確認密碼正確 |

其他問題見 [AltStore 官方疑難排解](https://faq.altstore.io/altstore-classic/troubleshooting-guide)。
步驟依據官方的 [Mac](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) 與
[Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) 安裝說明。
