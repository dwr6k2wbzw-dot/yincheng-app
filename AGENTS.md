# 給 Codex（和其他 AI 助手）的規則 — yincheng-app

這是隱城、小城外兩家店和「掌櫃」（公版，給其他店家用的付費版本）的 Flutter web App，還有客人訂位頁（`tool/book/`）。
完整交接說明在這裡的 `CLAUDE.md`，資料庫和整體規則在私人 repo `dwr6k2wbzw-dot/yincheng-ops` 的 `CLAUDE.md`。`CLAUDE.md` 很長，**用 grep 找你要的段落再讀**。

老闆 Eason 只用手機、沒有電腦。PR 說明、留言一律用**繁體中文、台灣用語、口語**，講結果，不要堆技術名詞。

## 一定要遵守
- **這個 repo 是公開的**：不能放真實營收、帳務、客人或員工資料，不能放任何密鑰（Supabase publishable key 可以）。
- **不能推到 main、不能自己合併 PR。** 開分支、開 PR。老闆要先看到預覽、說核准才上線。
- **`cr/` 開頭的 PR 是 App 裡「功能許願」派的工，不要動、不要合併。**
- 要改資料庫（新表、新函式、權限）不在這裡改，要到 `yincheng-ops` 新增 migration；App 要能在資料庫還沒更新時照常開（查不到新函式就當沒有）。
- 改到 `.github/workflows/` 要特別小心，老闆沒要求不要動。

## 兩家店和公版是同一份程式
- 公版建置時加 `--dart-define=SELF_SIGNUP=true`（`AppConfig.selfSignup`）。只在公版的功能要用這個判斷。
- 功能開關看資料庫（`StoreFeatures.ofStore(店的 id)`），**不要用店名判斷功能，也不要拿店名當鍵**（不同老闆的店可以同名）。
- 改一筆既有資料要帶「打開畫面時看到的版本」，被別人改過要擋下來（見 `CLAUDE.md`「多人同時操作」）。
- **公版不能有兩家店的痕跡**（店名、地址、品名、員工、廠商、網域、圖檔）：建置時 `tool/saas_check.py` 會擋。訂位頁裡兩家店專用的程式用 `兩家店專用 ↓`／`兩家店專用 ↑` 包起來。
- 公版畫面不要寫「準備中」「下一批」「公版」這類內部用語。

## 寫畫面的習慣（細節在 `CLAUDE.md`）
- 顏色一律從 `AppColors` 讀，不要寫死深色底、黑字、米白字（有淺色模式）。
- 金額 `ntd()`、日期 `dateText()`、人數 `countText()`（`lib/widgets/format.dart`）；只收數字的欄位用 `NumberField`。
- 改了沒存就離開的表單用 `UnsavedGuard`；存了會改到總覽數字的寫入要叫 `markOverviewDataChanged()`。
- 匯出 Excel 用 `excel.encode()`，不要用 `save()`。
- 新增介面文字後，內建中文字型要重新產生（`tool/subset_cjk_font.py`）。
- 品牌外觀：深色底 #0A0A09、現代黑體搭配字重對比、古銅金點綴、一句話說明。文案不要提到王家衛。

## 測試
- `flutter test`（瀏覽器測試要 `--platform chrome`）；訂位頁的檢查在 `tool/book_check/`。PR 上的檢查一定要綠。
- 每個改動都要有測試；改帳務、權限、訂位核心的，PR 要請 `@codex review`。

## 審查（@codex review）看什麼
優先找會出事的：公開 repo 外洩資料或密鑰、公版出現兩家店的東西、權限（不該看到的人看得到）、帳務數字算錯、訂位流程壞掉、資料庫還沒更新時 App 打不開。純文字、排版的小事不用提。
