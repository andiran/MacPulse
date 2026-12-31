# Mac 脈動（MacPulse）

> MacPulse is a lightweight system monitor for Apple Silicon Macs (macOS 14+), built with Swift, SwiftUI and AppKit. The interface is in Traditional Chinese only.

輕量的 macOS 系統監控工具。用桌面面板和選單列顯示 CPU、記憶體與磁碟用量，也把平常要翻好幾層「系統設定」才看得到的本機資訊放在同一個視窗。

以 Swift、SwiftUI 與 AppKit 寫成，沒有第三方套件，介面為繁體中文。

![Mac 脈動的即時頁與電池頁](docs/screenshot.png)

## 功能

| 分頁 | 內容 |
|---|---|
| 即時 | CPU 與記憶體使用率、記憶體壓力、最近 60 秒趨勢、磁碟用量 |
| 本機 | 型號、晶片、核心、記憶體、螢幕、電腦名稱、序號、連續運行時間 |
| 系統 | macOS 版本、安裝日期、可用更新、自動更新設定 |
| 電池 | 電量、預估時間、功率、最大容量、循環次數、變壓器 |
| 網路 | 連線方式、IP、路由器、DNS、Wi-Fi 速率與訊號、MAC 位址 |
| 安全 | FileVault、防火牆、系統完整性保護、Gatekeeper、XProtect 版本 |

- 桌面面板可拖曳、置頂、隱藏，並記住位置與上次停留的分頁。
- 選單列即時顯示 CPU 與記憶體，點一下開啟相同的面板。
- 點一下內容即可複製，各頁可直接開啟對應的系統設定。
- 看不到面板時不重畫，螢幕關閉時停止取樣，以減少耗電。

## 系統需求

- Apple Silicon Mac，macOS 14 或以上。
- 建置需要 Xcode Command Line Tools（開發時使用 Swift 6.2）。

目前只在 macOS 27.3 的 M4 MacBook Air 實測過。自動測試另在 macOS 26 通過，但尚未在 macOS 14 與 15 實際執行。不支援 Intel Mac。

## 建置與安裝

目前沒有提供已編譯的下載檔，請自行建置。在專案根目錄執行：

```bash
bash src/build.sh "$PWD/build/Mac 脈動.app"
```

```bash
open build
```

把「Mac 脈動」拖到「應用程式」資料夾再開啟。若已安裝舊版，請先從選單結束它。

App 只有本機臨時簽章，沒有經過 Apple 公證，複製到其他 Mac 時可能會被 Gatekeeper 擋下。

想在登入後自動啟動，到「系統設定 → 一般 → 登入項目」加入「Mac 脈動」。

## 使用方式

- **移動面板**：拖曳標題旁的空白處。
- **開啟選單列面板**：左鍵按選單列的數值。
- **找回隱藏的面板**：右鍵按選單列的數值，選「顯示桌面面板」，或再次開啟 App。
- **顯示序號或 MAC 位址**：按該列的眼睛圖示。換頁或看不到面板後會恢復遮蔽。
- **結束**：右鍵按選單列的數值，選「結束 Mac 脈動」。

## 隱私

- 不連線到任何伺服器，也不蒐集使用資料。
- 取樣與本機資訊只留在記憶體，磁碟上只儲存面板位置、分頁、置頂與隱藏等偏好。
- 不需要管理員權限，也不要求任何隱私授權。Wi-Fi 名稱需要定位權限才能讀取，因此不顯示。
- 序號與 MAC 位址預設遮蔽，但電腦名稱與 IP 會直接顯示，分享截圖前請留意。

## 數值說明

- **記憶體**百分比是估算值。判斷記憶體是否吃緊，請看旁邊由 macOS 判定的壓力狀態。
- **磁碟可用空間**不含可清除空間，可能與 Finder 不同。
- **電池最大容量**由電池回報的容量換算，可能與系統設定略有差異。
- **可用更新**是 macOS 上次檢查的結果，App 不會主動檢查。

計算方式見 [src/README.md](src/README.md)。

## 開發

```bash
bash dev.sh test
bash dev.sh check
bash dev.sh run
```

- `test`：執行單元測試並建置開發版。
- `check`：在桌面上執行約 25 秒的自我檢查，並輸出各分頁截圖。截圖含電腦名稱與 IP，請勿直接公開。
- `run`：開啟開發版，選單列文字以 `DEV` 開頭，偏好與正式版分開。

數值計算方式見 [src/README.md](src/README.md)，版本變更見 [CHANGELOG.md](CHANGELOG.md)。

資安問題請依 [SECURITY.md](SECURITY.md) 的方式私下回報，不要直接公開細節。

## 授權

採用 [MIT 授權](LICENSE)。
