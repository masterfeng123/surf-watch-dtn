# 09 · 衝浪者遠端手錶 AI 助理（DTN 架構）

## 概述
專為衝浪者設計的智慧手錶 AI 助理。海面上很容易斷線，所以不做「即時語音對話」，改用 DTN（延遲容忍網路）的非同步架構。

## 流程
1. Apple Watch 錄下短指令，先存在本機
2. 出水空檔時分片批次上傳，交給岸上的 iPhone 和 AI Agent 處理
3. 回覆壓縮成 1～2 KB 的文字摘要傳回來，用序號去重，加上 SACK 確認
4. 等到安全空檔（坐在板上），手錶先強震動，再用本機 TTS 一次播報

## 內容
| 路徑 | 說明 |
|---|---|
| `index.html` | 網頁版斷線模擬器（Watch ↔ Phone ↔ Agent 動畫、封包檢視器、與即時通話的比較、協定規格） |
| `app/` | 實機版 App：watchOS「衝浪助理」＋ iOS「衝浪中繼」 |

### App 架構
- `app/Shared/` 兩端共用的 DTN 協定
  - `DTNFrame.swift`：封包編解碼（標頭 13 B ＋ CRC16）、SACK 點陣圖
  - `DTNEndpoint.swift`：分片（512 B）、指數退避重傳（RTO 3→16 秒）、序號去重、保管轉移、寫檔持久化
  - `PeerLink.swift`：WatchConnectivity 傳輸，另外內建「海況模擬」（丟包率、落水斷線）
- `app/WatchApp/`：錄音（AAC 16 kbps）、安全空檔偵測（CoreMotion）、震動和 zh-TW 語音播報
- `app/iOSApp/`：語音辨識（Speech，zh-TW）、Claude（`claude-opus-5-6` ＋ 網路搜尋查即時浪況）、回覆壓縮、岸上安全警報推播

## 在 Mac 上安裝到 Apple Watch（免費 Apple ID 就可以）
1. 把 `app/` 資料夾複製到 Mac
2. `brew install xcodegen`，在 `app/` 裡執行 `xcodegen`，會產生 `SurfDTN.xcodeproj`
   - 先把 `project.yml` 裡的三個 `com.CHANGEME` 換成你自己的前綴，例如 `com.justin`（免費帳號的 Bundle ID 必須全球唯一）
3. 用 Xcode 打開專案，在 Settings → Accounts 登入 Apple ID
4. 兩個 target（SurfRelay、SurfWatch）的 Signing & Capabilities 都選你的 Personal Team
5. iPhone 用線接上 Mac，Watch 和那支 iPhone 配對好，兩邊都開啟「開發者模式」
6. Scheme 選 **SurfWatch**、目的地選你的 Apple Watch，按 Run；再選 **SurfRelay** 裝到 iPhone
7. 第一次執行時，到 iPhone「設定 → 一般 → VPN 與裝置管理」信任你的開發者憑證
8. 免費帳號簽的 App **7 天後會失效**，重新 Run 一次就好

> 如果 XcodeGen 沒有幫你嵌入 Watch App：用 Xcode 新建「iOS App with Watch App」專案，再把 `Shared/`（兩個 target 都勾）、`iOSApp/`、`WatchApp/` 拖進去即可。

## Demo 步驟
1. iPhone 打開「衝浪中繼」，在 AI 設定貼上 Anthropic API 金鑰（存在 Keychain）。沒有金鑰也能跑，會用離線示範模式
2. 手錶打開「衝浪助理」，按麥克風說「下一組浪多久？」，說完再按一次
3. 在「海況模擬」選「大浪 45%」或開啟「模擬落水斷線」，可以看到待送一直累積、重傳次數增加；關掉後會自動補送
4. 手腕靜止 3 秒，會判定為安全空檔，手錶先震動再唸出回覆
5. 在 iPhone 按「送出安全警報」，手錶會立刻連續強震動

## 已知限制（POC）
- 手錶 App 要開在前景（之後可以用 HKWorkoutSession 衝浪運動模式讓它在背景持續跑）
- WatchConnectivity 走藍牙或 Wi-Fi，真正在海上要用 LTE 錶款，走 URLSession 直連雲端中繼，協定可以照用
- Claude API 金鑰存在手機裡，正式版應該改成自己的後端代理
- 程式碼是在 Windows 上寫的，還沒在 Xcode 編譯過，第一次編譯可能需要修一些小錯誤
