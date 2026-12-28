# Dumb Cat Security Module（dumbcat-guard）

**繁體中文（台灣用語）** ｜ [English](README.en.md) ｜ [Français (Québec)](README.fr-CA.md)

一個通用 Magisk 模組，全部只在本機 `127.0.0.1` 運作。
介面語言：**繁體中文（台灣用語）／English／Français（Québec）**。

## 功能

- **鎖屏守衛**：螢幕鎖定時自動關閉 ADB / USB 資料，只保留已授權的電腦；解鎖後自動恢復。
- **孤島模式（Cast Away）**：一鍵切斷行動網路（無服務）、Wi‑Fi、熱點、藍牙與無線 ADB，USB 僅充電；手動重開 Wi‑Fi／藍牙會被立刻關回，關閉模式後才全部恢復。
- **本機面板 127.0.0.1:8098**：Material 3 Expressive 介面，跟隨系統明暗與桌布動態配色（Android 12+）。
  - USB 資料徹底切斷與定時自動恢復
  - 無線 ADB 一鍵開關
  - 孤島模式開關
  - 信任的 ADB 電腦管理、螢幕關閉時的 ADB 權限授權
  - 救援與恢復步驟說明
  - 修改瀏覽器登入帳號密碼（App 內建原生視窗；App 本身免登入）
- **X SIM 隱藏**：只讓 X（Twitter）以為 SIM 卡是新加坡 **Singtel**（`52501`）；面板可一鍵開啟／關閉，切換後自動重新啟動 X。需要裝置上有 Vector（或 LSPosed 類框架）且 X 正在執行。
- **節日主題與圖示**：14 個節日的小動畫與標題小圖示、節日總開關與逐項開關、即時預覽；7 種桌面圖示顏色（僅限在殼 App 內切換）。
- **殼 App（Dumb Cat Security Module）**：把本機面板包成獨立 App，內建登入憑證、原生改帳號密碼視窗，並讓面板跟隨系統動態配色。
- **多語系與多解析度**：繁體中文（台灣用語）、English、Français（Québec）；手機、平板、橫向與桌面寬度都自適應。

## 注意

- 需要 Magisk（Android 8 以上）；部分功能（孤島斷網、廠商 ROM 行為）依裝置與 ROM 而異。
- X SIM 隱藏需要 Vector（`zygisk_vector`）或 LSPosed，且僅作用於 `com.twitter.android`。
- 桌面圖示切換只能在殼 App 內使用；用瀏覽器直接開 8098 時仍可看節日特效，但不能換圖示。

## 聲明

2023 年我把駕考搞砸了之後，我最高的學歷就只剩駕訓班肄業而已；電腦這種東西我完全不懂，這裡全部的東西都是 AI 弄出來的，有錯的話拜託原諒一下。

## 授權

[Unlicense](LICENSE)（公有領域）— 無任何條件，可自由使用、修改、再發佈。
