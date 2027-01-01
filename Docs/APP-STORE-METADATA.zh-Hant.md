# Pal Again — App Store (繁體中文)

## 宣傳文字 (Promotional text)

讓舊的 iPhone、iPad 或 iPod touch 變身 Muse AI 專屬裝置：支援即時通話、Hey Muse、健康、家庭、聊天與動態頭像。無廣告、無訂閱。

## 副標題 (Subtitle)

`SDK client Muse AI`

## 關鍵字 (Keywords)

`語音通話,視訊通話,聊天助理,舊機再利用,桌面助理,智慧家庭,小工具`

## 描述

Pal Again 讓舊的 iPhone、iPad 或 iPod touch 獲得新任務：成為配備螢幕、麥克風、喇叭、相機與感測器的 Muse 實體小裝置。

這是什麼應用程式

Muse 可與實體小裝置協作，而開源的 Muse Gadget SDK 定義了它們的連線方式。SDK 內含適用於 ESP32 與 Linux 的用戶端。Pal Again 則是針對 iOS 與 iPadOS 的獨立實作，採用相同的配對方式、連線流程與指令協定。不必焊接、不必開終端機，直接用你手邊既有的裝置即可。

Pal Again 僅為用戶端。你的助理、帳號與對話記錄都保存在 Muse 中；本 App 為助理提供一個能在裝置上「看、聽、說」的空間。

主要功能

• 顯示助理專屬外觀與名稱的動態頭像，會隨聆聽、思考與說話自然變化
• 與 Muse 進行即時語音與視訊通話（Beta）：全雙工對話，聊天室即時顯示字幕
• 主畫面本機喚醒詞「Hey Muse」— 完全於裝置端辨識處理
• 文字聊天、照片、PDF 與語音訊息
• 透過裝置喇叭播放語音
• 螢幕卡片、字幕，以及支援所有尺寸的主畫面小工具
• Apple 健康（讀取與寫入）、Apple 家庭（iOS/iPadOS 16.2+）、行事曆、提醒事項與智慧計時器
• 供 Muse 使用的指令：相機、定位、動作感測器、震動、手電筒、螢幕亮度與裝置狀態
• Apple 捷徑與區域網路裝置，每項操作皆需在裝置上點擊允許
• 明確的指令清單。iOS 沒有 shell，Muse 無法執行任意程式碼或讀取任意檔案
• 選用的 DockKit 控制，需相容的電動支架。在支援的 iPhone 上，Muse 可依請求透過 TrueDepth 相機測量裝置正前方表面的距離。

語音與視訊通話需使用已開通通話功能的 Muse 帳號。若 Muse App 沒有通話按鈕，Pal Again 也無法通話；其他功能仍可使用。

使用前你需要

• 另一支安裝 Muse App 並開啟「開發者模式」的手機（執行 Muse 的手機無法當作自己的小裝置）
• 前往 gadgets.muse.ai 取得的個人 SDK Token（Pal Again 不內建 Token）
• 使用一般小裝置功能時請保持 App 顯示於螢幕上。iOS 可能在背景暫停連線，回到 App 後會自動重新連線。建議搭配支架與充電器。

已於我們手上最舊的測試裝置 iPhone 6s（iOS 15.8.8）與 iPad 第 6 代（iPadOS 17.7.11）實測確認。可安裝於 iOS/iPadOS 15 以上之 iPhone、iPad 與 iPod touch，支援 11 種語言。

你的資料與隱私

Pal Again 無須註冊，沒有廣告 SDK，也不進行跨 App 追蹤。如同 SDK 實體小裝置，App 會直接與你的 Muse 通訊，只有在你或 Muse 使用功能時才會傳送相關資料。所有權限均由 iOS 事前詢問，未授權前維持關閉。你的 Token 安全儲存於 iOS 鑰匙圈。

配對後，App 會詢問一次是否傳送匿名測試統計與 Apple MetricKit 當機/當滯報告；內容絕不包含聊天文字、通話逐字稿、Token、名稱、檔案、照片或音訊，並可隨時於「設定」中關閉。

為何需要付費

一次性買斷，無訂閱、無廣告、無 App 內購買。原始碼依儲存庫的授權條款公開（Pal Again 原創部分採 Pal Again Noncommercial and No AI License 1.0，上游與第三方元件保留各自的授權）。可依相關條款自行編譯與簽署。費用用於現成可安裝的 App Store 版本，涵蓋 Apple Developer Program 年費、簽署建置、舊裝置測試與持續維護更新。

原始碼與支援

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

遇到問題？請使用「設定」中的「傳送報告」，或來信 support@exrector.com。

Pal Again 為獨立社群專案。Muse 及相關商標歸各自權利人所有。

## 最新功能 (2.2 / App Store)

• 新增繁體中文、韓文、德文、法文、巴西葡萄牙文與義大利文，介面現支援 11 種語言。
• 改善通話介面與對話中的狀態顯示。
• Classic 與 Modern 兩種介面，全螢幕模式可選擇顯示來自伺服器的通話字幕。
