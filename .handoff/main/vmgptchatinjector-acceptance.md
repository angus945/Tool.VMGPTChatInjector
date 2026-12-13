# Tool.VMGPTChatInjector｜驗收收尾紀錄

## 1. 最終判定

**整體驗收：PARTIAL**

核心單向 Prompt 注入 E2E：**PASS**

本次已證實 Windows 本機 Agent 可透過 CLI 將繁體中文、多行 UTF-8 Prompt 貼入 Debian WSL2 中的 Firefox ChatGPT Composer。貼入不會自動送出，也不會讀取 ChatGPT 回覆。

整體仍為 PARTIAL，原因是 Debian setup 完整 sudo 流程未取得成功完成證據，且兩項負向案例尚未實測。

## 2. Repo 與版本

- Repository：angus945/Tool.VMGPTChatInjector
- Branch：main
- 最終 HEAD：e59ae6cd75601c83ec97a5a033373484667d6e04
- 本機路徑：W:/Tool.VMGPTChatInjector
- 本機工作目錄：乾淨
- 本次驗收修正已推送至 remote main。
- CI / GitHub Actions：未執行。

修正提交：
https://github.com/angus945/Tool.VMGPTChatInjector/commit/e59ae6cd75601c83ec97a5a033373484667d6e04

## 3. 已通過項目

| 項目 | 結果 | 證據 |
|---|---|---|
| 本機 main 同步 | PASS | fast-forward 至 e59ae6cd，工作目錄乾淨 |
| Guest 基礎環境 | PASS | Debian 13 / WSL2；六項 Debian 套件已確認存在 |
| Xvfb | PASS | DISPLAY :99，1366x768 |
| Configure calibrate --begin | PASS | 回傳 exit 0、awaiting_manual_calibration |
| Configure calibrate --capture | PASS | 第二次保存座標 (447, 393) |
| Configure status | PASS | 設定有效，Prompt 上限 262144 bytes |
| 正式 Start | PASS | Guest running、VNC view-only、Server running |
| Local Server | PASS | 綁定 127.0.0.1:17841 |
| 中文多行注入 | PASS | CLI exit 0，回傳 paste_dispatched |
| 人工畫面確認 | PASS | 繁體中文、多行及換行顯示正確 |
| 不自動送出 | PASS | submitted=false；人工確認訊息仍留在 Composer |
| Prompt 不寫入 Server Log | PASS | Log 未出現測試標記 |
| 測試草稿清理 | PASS | 使用者確認已清除 |
| 最終環境狀態 | PASS | 已恢復 View Only；Server 執行中；target ready |

## 4. 中文多行 E2E 收據

測試使用原始 UTF-8 stdin 傳送，預期大小 206 bytes。

CLI 回傳：

~~~json
{
  "ok": true,
  "request_id": "ba024ac128e4411fac583b3ec0df9db4",
  "status": "paste_dispatched",
  "input_bytes": 206,
  "clipboard_written": true,
  "paste_key_sent": true,
  "submitted": false,
  "visually_verified": false
}
~~~

使用者人工確認：
- 繁體中文正確。
- 多行內容及換行正確。
- 文字貼入 ChatGPT Composer。
- 沒有自動送出。
- 測試草稿後續已由使用者清除。

此結果是核心 E2E PASS 的主要依據。visually_verified=false 是程式回報的預期值；畫面正確性由使用者人工確認，不由 Injector 讀取頁面驗證。

## 5. 驗收期間發現與修正

### 5.1 PowerShell 原生程序輸出與 Exit Code 型別

首次執行 configure setup 時，WSL 安裝程序等待 Debian sudo 密碼。當時非互動呼叫無法提供密碼：

- wsl.exe -d Debian -- sudo -n true 回傳 1。
- stderr：sudo: a password is required。
- apt-get 尚未啟動。
- 等待中的 sudo 程序已終止。
- 六項 Debian 套件後續確認已安裝，但沒有取得完整 setup 成功回應。

驗收期間另發現原生程序輸出與 PowerShell pipeline 混合時，CLI 的 exit_code 可能變成包含進度字串及數值的陣列，呼叫端無法按整數處理。

### 5.2 Composer 座標解析的 CRLF

第一次 Capture 曾保存 (1365, 582)。雖在螢幕範圍內，但 X=1365 位於最右側一欄，因此沒有進行注入；重新校準後保存 (447, 393)，並通過設定狀態驗證。

### 5.3 已推送修正

Commit e59ae6cd75601c83ec97a5a033373484667d6e04，修改：

- scripts/Cli.ps1
  - Invoke-ChildPowerShell 的原生程序輸出導向 Out-Host。
  - Invoke-GuestSetup 的 WSL setup 輸出導向 Out-Host。
  - 保留並回傳整數 LASTEXITCODE。
- scripts/Configure-InputTarget.ps1
  - Capture 的 X/Y regex 接受 CRLF 行尾。

修正已推送至 remote main。校準 Begin / Capture 與正式注入後續通過；但完整 sudo setup 尚未在可輸入 Debian 密碼的互動式終端重新跑完，因此不能將 setup 完整流程標為 PASS。

## 6. 最終運行狀態

收尾時已確認：

- Guest：running
- VNC：view-only
- Local Injector Server：running
- Bind：127.0.0.1:17841
- Composer target：ready
- Composer coordinate：(447, 393)
- Prompt size limit：262144 bytes
- 自動送出：停用
- 回覆擷取：停用
- 測試草稿：已清除

## 7. 尚未完成的驗收

整體維持 PARTIAL，剩餘項目：

1. **完整 setup 驗收**：在可輸入 Debian sudo 密碼的 Windows 終端重新執行 configure setup，確認 apt 流程完成及最終成功回應。
2. **無效設定負向案例**：驗證缺少、格式錯誤或超出範圍的 Composer 設定會在任何 Guest 點擊或貼上前被拒絕。
3. **Guest 不可用負向案例**：驗證 Firefox 或 X display 不可用時，CLI 回報失敗，不會誤報 paste_dispatched。

上述項目未完成前，不提升整體驗收為 PASS。

## 8. 後續操作

目前不需要重做已通過的中文多行 E2E，也不需要重新校準座標。

日常啟動：

~~~powershell
.\vmgpt.cmd start
~~~

注入 Prompt：

~~~powershell
.\vmgpt.cmd inject --stdin
~~~

停止：

~~~powershell
.\vmgpt.cmd stop
~~~

若日後要補齊 PARTIAL 項目，先完成 setup 的互動式 sudo 驗收，再執行兩項負向案例。不要為了補驗收而重構已通過的輸入路徑。

## 9. 範圍界線

本工具維持單向 Prompt Injector：

- Windows Agent → Local CLI / Server → Debian WSL2 → Guest X11 Clipboard → xdotool → Firefox Composer。
- 不按 Enter、不提交 Prompt。
- 不建立或切換 ChatGPT 對話。
- 不讀取 DOM、Accessibility Tree、OCR、截圖或 ChatGPT 回覆。
- 不把 Prompt 寫入檔案或 Server Log。
- 不加入雙向通訊或回覆擷取。
