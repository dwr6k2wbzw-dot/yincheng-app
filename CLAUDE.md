# 隱城營運 App（Flutter web）
完整交接說明在私人 repo `dwr6k2wbzw-dot/yincheng-ops` 的 `CLAUDE.md`，接手前先讀那份。
- 這個 repo 是公開的：**不可放真實營收或帳務資料**、不可放任何密鑰（publishable key 可以）。
- push 到 main → `.github/workflows/deploy.yml` 建置並發佈到 https://dwr6k2wbzw-dot.github.io/yincheng-app/
- **老闆核准後自動合併（2026-12-06，`.github/workflows/auto-merge.yml`＋`.github/scripts/auto_merge.py`，ops 也有同一份）**：PR 加標籤「老闆核准」→ 最新提交的所有檢查（PR 檢查、ui/** 分支的畫面截圖檢查）通過就自動 squash 合併並留言合併時間；有一項失敗／取消就不合併、留言寫哪一項；加標籤後再推新提交會等新提交的檢查；沒標籤不動；草稿先貼標籤，轉成正式 PR 時也會判斷。內建權杖合併不會觸發 push，所以合併後由腳本 workflow_dispatch `deploy.yml`。要等哪些檢查寫在 auto-merge.yml 的 `REQUIRED_WORKFLOWS`（**新增會在 PR 上跑的檢查時要加進去**；push 觸發的要寫 `"event": "push"`），還沒出現也會等；只算替這個 PR 跑的那次（PR 編號、目標分支要對，push 的看來源分支），同一個提交在別的 PR 跑過的不算（成功不放行、失敗也不擋）；同一個分支的自動合併排隊跑，不會同時合併或重複觸發。合併後觸發失敗會重試 3 次（每次先用合併提交查下游有沒有已經跑起來，逾時不會重送），還是失敗就留言，到 Actions 對那次執行按 Re-run jobs 補觸發（一樣先查下游，只補自動合併的 PR）。**改到 `.github/workflows/` 的 PR 內建權杖合併不了**，會留言請人手動合併。判斷測試：`python3 .github/scripts/auto_merge_test.py`。
- 客人訂位頁的正式網址是 https://booking.barcitynorth.com/xcw/ 、/yincheng/（2026-11-24）：deploy.yml 的 `booking` 工作把 `book/` 推到 repo `dwr6k2wbzw-dot/yincheng-booking`（GitHub Pages 掛這個網域，DNS 在 Cloudflare、只做 DNS），不要直接改那個 repo。舊網址 …/yincheng-app/book/ 照樣保留（Google 商家、IG、舊的確認信還連著），2026-11-30 起打開會自動轉到新網址（`index.html`、`cancel.html` 開頭的程式，只在舊網域動作；網址參數照帶，沒有 ref 時先照來源網址補上），檢查：`tool/book_check/redirect_check.cjs`。員工 App 網址不變。
- 客人訂位頁的 Google Analytics 4（2026-11-24，官網執行計畫 B5）：repo 變數 `BOOKING_GA4_ID`（G- 開頭）有填，部署時 `tool/book/ga.py` 才把 GA4 放進訂位頁；沒填就什麼都不載入、不送。訂位成功送 `booking_complete`，**只帶人數、分店 `store`（citynorth＝小城外、hidden-city＝隱城，跟官網 booking_click 一樣）、來源 `booking_ref`（2026-11-30）**，不送姓名、電話、Email、日期時間等任何訂位內容；取消頁（網址帶取消碼）不放；送出的網址只留 `s`、`lang`、`ref`、`gclid`、`utm_*`，來源網址同網站清理、外站只留網域；清理過的網址要用 `gtag('set')` 在 `js` 之前給，給在 `config` 會被正式的評估 ID 略過（2026-11-24 正式站實測，假 ID 測不出來，所以檢查用正式 ID、請求全攔下）。跨網域和官網 barcitynorth.com 同一個資料串流。檢查：`tool/book_check/ga_check.cjs`。
- 每家店的功能開關（班表分頁、以日報表為準、營收四項、銷貨單、班別代碼、logo）在資料庫 `store_features`（0116），App 用 `StoreFeatures.of(店名)` 讀（`lib/data/store_features.dart`）；**不要再用店名判斷功能**。班表可用的記號、班別時數也只看資料庫（功能開關 `shiftCodes`＋`shift_mark_options`，見 `lib/data/shift_marks.dart`），App 不內建任何一家店的班別表。
- 訂位頁上每家店自己的內容（logo、封面照、大標、介紹、外語地址、低消、資訊卡的列、姊妹店）在資料庫 `booking_profiles`（ops 0135），訂位頁讀 `reservation_availability` 回的 `profile`；**不要再寫死在 `tool/book/`**。`stores.json` 的 `profile` 是部署時的快照（第一個畫面、搜尋引擎看的靜態資訊卡），以資料庫為準。檢查：`tool/book_check/profile_check.cjs`。
- 訂位頁的樣子（公版階段 2 第 2、3 步，ops 0145，2026-11-27）：訂位設定 → 「訂位頁的樣子」（`lib/screens/booking_page_screen.dart`，只有老闆）改 logo、封面照（含取景）、語言、大標、簡稱、介紹、外語地址與交通、低消金額與說明、資訊卡的列、姊妹店；上面有即時預覽。選圖用 `ycPickBrandImage`（`tool/patch_index.py`：logo 長邊 800 存 PNG 保留透明、封面照長邊 2400 存 JPEG，壓到 2.8MB 以內），存檔時才上傳到公開檔案區 `booking-assets`（`{店的 id}/logo-xxxx.png`，每次新檔名），存好後刪掉換掉的舊上傳圖。訂位頁 `YC.asset()` 看到 `{uuid}/…` 就換成公開檔案區網址（`tool/book_check/profile_check.cjs` 有檢查）。測試：`test/booking_profile_test.dart`、`test/booking_page_screen_test.dart`（要 `--platform chrome`）。
- 訂位頁的機器人驗證（公版階段 2 第 4 步，ops 0146，2026-11-27）：資料庫 `reservation_availability` 回 `captcha`（只有打開 `store_features.booking_captcha` 的店；隱城、小城外沒打開）才載入 Cloudflare Turnstile；送出前用 token 跟 Edge Function `booking-captcha` 換通行證（`YC.captcha`），`book_reservation` 帶 `p_captcha`。沒打開的店什麼都不載入、流程不變。檢查：`tool/book_check/captcha_check.cjs`。
- 其他店家資訊照語言（ops 0173，2026-11-29）：訂位設定「其他店家資訊」下面多了英文、日文兩格（`reservation_settings.contact_note_i18n`，只放 en/ja，各 300 字）。訂位頁大標下面那段、取消頁、確認信照客人的語言顯示，沒填用中文。資料庫還沒有這一欄時 App 不顯示這兩格、存檔也不送（`ReservationSettings.contactNoteI18n` 是 null）。檢查：`tool/book_check/note_i18n_check.cjs`（可用 `PORT=` 指定埠號）；測試：`test/reservation_contact_i18n_test.dart`。
- 用講的改訂位設定（公版階段 2 第 7 步，ops 0147，2026-11-27）：訂位設定 →「用講的改訂位設定（AI）」（`lib/screens/booking_assistant_screen.dart`，只有老闆）。Edge Function `booking-assistant` 只提出建議（改前 → 改後），老闆按確認才呼叫 `booking_assist_apply`；右上角「最近的修改」可以整筆改回去。模型在 `lib/data/booking_assist.dart`。示範版不連 AI，只認得幾種說法。測試：`test/booking_assistant_test.dart`（要 `--platform chrome`）。
- 資料庫（文件庫，ops 0176，2026-11-30）：⋯ 選單「資料庫」，兩家店、所有成員都有（`lib/screens/store_docs_screen.dart`、`store_doc_detail_screen.dart`、`store_doc_ask_screen.dart`、`store_doc_compare_screen.dart`；資料與比價 `lib/data/store_docs.dart`）。老闆、店長上傳合約、報價單、保固、保險、證照（私有檔案區 `store-docs`，每份設誰看得到：只有老闆／老闆店長／正職以上／所有成員），Edge Function `doc-read` 在背景讓 AI 讀出重點、提醒日期、報價品項；`doc-ask` 用使用者自己的身分找他看得到的文件回答、附出處；比價對照最近一次進貨（`purchaseQuoteLines`）。語音：`lib/services/voice.dart`（JS `ycListen`／`ycSpeak` 在 `tool/patch_index.py`，瀏覽器語音辨識＋手機內建語音朗讀，免費）。選檔 `pickFile(accept, maxMb: 20)`。測試：`test/store_docs_test.dart`。
- 自助註冊（ops 0119，2026-11-17）：只有公版那一份 App 才有，建置時加 `--dart-define=SELF_SIGNUP=true`（`AppConfig.selfSignup`）。登入頁可以不用邀請碼建立帳號（「我要開店／我有邀請碼」），登入後沒有任何店 → `lib/screens/create_store_screen.dart` 幫店取名字 → `signup_create_store`。**隱城／小城外這一份不加這個參數**（資料庫的開關也是關的）。公版的產品名稱、標誌還沒決定，登入頁先放中性的圖示。畫面預覽：`--dart-define=DEMO=true --dart-define=SELF_SIGNUP=true`，網址 `?auto=1&as=new@demo`（示範帳號含 new＝還沒有任何店）。
- 下方分頁「點到才載入」（2026-11-30 健檢）：`HomeShell` 用 `LazyIndexedStack`（`lib/widgets/lazy_indexed_stack.dart`），每個分頁第一次顯示才建立、開始讀資料；看過的留著，換店家重新算。**不要假設別的分頁已經在背景載入好了**，也不要改回一打開全部載入（原本一台裝置一分鐘 100 多個請求，資料庫要排隊）。總覽的本月＋前 3 個月用 `monthlySummaries` 一次查。測試：`test/lazy_indexed_stack_test.dart`。
- 示範版（`…/demo/`，公版畫面＋內建假資料）與公版預覽（`saas-preview.yml`：`ui/` 開頭的分支建到 `…/preview/ui-<名稱>/`）共用 `tool/build_demo.sh`。示範版也有客人訂位頁 `…/demo/book/?s=<代號>`：同一套 `tool/book/`，連線換成 `tool/book_demo/demo.js`（不連資料庫；店家設定由示範版 App 寫在瀏覽器 localStorage，帶著「這一次打開示範版」的代號，重新整理就重來；送出時照正式 book_reservation 的規則再檢查），檢查 `node tool/book_check/demo_session_check.cjs`、測試 `test/demo_web_booking_test.dart`。**公版的示範資料不放兩家店的店名、logo、照片、廠商、人名**：`AppConfig.selfSignup` 時範例店叫「示範酒吧」「示範咖啡館」（`DemoRepository._ycName／_xcName`），兩家店自己的示範（測試、截圖）照舊（公版試用報告 2026-12-02，老闆決定）。
- 營收分類與收款方式、店型（公版試用報告第二批，ops 0185，2026-12-03 上線）：建店選的店型在功能開關 `storeKind`（`StoreFeatures`），進貨類別、損益科目、訂位時段照店型帶入。公版的店用自己的收款方式／營收分類（`RevenueLineSet`，`lib/data/revenue_lines.dart`；畫面 `lib/screens/revenue_lines_screen.dart`，只有老闆、只在公版、照日報表的店沒有）：營收存 `lines`（`{"<id>": 金額}`），固定欄位由資料庫算；**兩家店沒有分類、照舊用固定欄位，不要對兩家店送 lines**。「酒水／餐食」的說法照店型（`costGroupNames`：咖啡廳＝飲品／餐點，餐廳＝飲料／餐點，沒有店型＝酒水／餐食）。營收組成顏色在 `lib/widgets/revenue_parts.dart`（資料層不能 import dart:ui）。測試：`test/revenue_lines_test.dart`。
- 總覽只在需要時重讀：營收、進貨在 App 存好、刪掉、匯入之後呼叫 `markOverviewDataChanged()`（`lib/data/data_changes.dart`），總覽在畫面上就重讀、不在就等切回來；**之後新增會改到總覽數字的寫入，記得呼叫它**。不要改成每次切回總覽都重讀（請求會變多）。
- 數字欄、提示條、浮動按鈕（公版第三批，2026-12-03）：只收數字的欄位一律用 `NumberField`（`lib/widgets/number_field.dart`）：負號、字母、小數點（`decimals: false`）打了不收，欄位下面說原因 4 秒；存檔時不會拿掉逗號的欄位加 `grouping: false`。有浮動按鈕的清單頁用 `ScrollHidesFab`（往下捲收起來，往上捲、到頂又出來）。提示條要避開頁面底部的主要按鈕：`showMessage(..., above: 那個按鈕的 GlobalKey)`；營收、進貨、庫存分頁的提示條自動抬高到浮動按鈕上面（`home_shell.dart`）。測試：`test/number_field_test.dart`。
- 公版那一份不能有兩家店的痕跡：建置時 `tool/saas_check.py` 檢查 App、訂位頁、index.html、manifest.json（店名、地址、品名、員工、廠商、網域、圖檔；網址路徑的 `/yincheng-app/` 不算），找到就發佈失敗。訂位頁裡兩家店專用的程式用 `兩家店專用 ↓`／`兩家店專用 ↑` 註記包起來，公版建置時拿掉；之後在 `tool/book/` 加兩家店才有的東西，記得一起包。示範版 AI 助理的「今天」測試可以換成固定日子（`DemoRepository.assistantToday`）。
- 公版第四批（2026-12-03，#280）：開店設定第 1 件「線上訂位」分兩頁，標「1／3・線上訂位（第 N／2 頁）」，先略過整件跳過；完成頁和總覽的「開始使用」（`lib/data/start_actions.dart`）點了先回主畫面、切分頁，營收、進貨再由 `AppState.actionRequest`（`revenue.new`／`purchases.new`）直接打開新增表單。複製按鈕一律用 `CopyButton`（`lib/widgets/copy_button.dart`：按鈕本身變「已複製」，不用提示條，對話框的遮罩會蓋住提示條）。頁首標題用 `pageTitle(頁名, 店名)`（`lib/widgets/format.dart`：公版只寫頁名，兩家店照舊帶店名）。整數欄打了小數點，4 秒內接著打的數字也不收（`NumberInputGuard`）；`ScrollHidesFab` 在清單變短、變空時把按鈕叫回來。低消說明編輯時顯示〔金額〕（`minTextForEdit`／`minTextForSave`，存的還是 `{amount}`）。示範訂位頁的說明條有 `data-i18n`，店家只開中文時跟著頁面換回中文。打卡要不要對應帳號，各畫面都是同一句：店裡平板用密碼打卡不用對應，對應之後手機才看得到自己的出勤、薪資單（改的話一起改）。
- 公版第五批（2026-12-03，#285）：金額一律用 `ntd()`（負號放錢字號前：`−$174,200`，四捨五入後是 0 不帶負號）、要扣掉的用 `ntdLess()`、百分比 `pct()` 同一種負號；單獨出現的日期用 `dateText()`（「1 月 2 日」，不是今年加年份），人數用 `countText()`（都在 `lib/widgets/format.dart`）。匯出 Excel 一律 `excel.encode()`，**不要用 `save()`**（網頁會自己多下載一個 FlutterExcel.xlsx；`test/excel_no_auto_download_test.dart` 會擋）。公版的必填提示寫在欄位下面（`errorText` 或 `FieldNote`，`lib/widgets/common.dart`）、一次列出、捲到第一個；兩家店照舊用提示條（老闆 12/3 選維持原樣，「我的下一班」「班表格子加大」也一樣只在公版）。公版用語：缺憑→沒單據（`_noReceiptWord`）、租金／人事基底→每月金額、業態→店型；店型卡片寫幾點到幾點，不寫班別代號（時間中間放 U+2060 不斷行）。我的下一班：老闆 12/7 晚上說公版也拿掉（卡片和 `lib/data/next_shift.dart` 都刪了）。公版載入畫面：`tool/saas_boot.py`（deploy.yml 公版那一步與 `tool/build_demo.sh` 共用；文字會進 index.html，不寫店名）。新增介面文字後，內建中文字型要重新產生：`python3 tool/subset_cjk_font.py <NotoSansTC[wght].ttf>`（這個容器抓得到 `https://raw.githubusercontent.com/google/fonts/main/ofl/notosanstc/NotoSansTC%5Bwght%5D.ttf`），PR 檢查會用 `--check` 提醒少了哪些字（只提醒、不擋）。
- 試用與帳號狀態、條款（ops 0188，2026-12-04，#287；**只在公版**）：資料庫的 `subscription_status`、`terms_pending`、`terms_accept` → `lib/data/subscription.dart`（`SubscriptionStatus`、`subscriptionBanner`、`subscriptionFormula`、`TermsDoc`）。`AppState.sub`（目前這家店，`loadSubscription`）、`AppState.termsPending`（`loadTerms`／`acceptTerms`）；兩家店與資料庫還沒更新時一律 `SubscriptionStatus.none`、沒有要同意的。標題列下面一條 `_SubscriptionBanner`（`home_shell.dart`）、⋯「方案與付款」`lib/screens/plan_screen.dart`（只有老闆；付款「準備中」，下一批接綠界）、建店頁的同意勾選與條款改版畫面 `lib/widgets/terms_consent.dart`（只送畫面上看到的版本；版本換了要重新勾；打卡平板不擋）。試用結束只能看：資料庫擋下來的訊息開頭 `READONLY：`、條款 `TERMS_STALE：`，`friendlyError` 會拿掉。條款草稿頁 `tool/legal/`（公版、示範版都發佈到 `legal/`；`tool/saas_check.py legal` 只准出現收款公司名稱「無镹不歡有限公司」，其他兩家店的痕跡照擋）。示範版：`?trial=ended`、`?trial=3`、`?terms=1`（2026-12-08 起只能看時寫入照正式版擋，見下面「掌櫃全 10 情境重測」）。測試：`test/subscription_test.dart`。
- 新增分店、最低工資提醒（ops 0189，2026-12-04，#290；**只在公版**）：店名選單最下面、⋯「方案與付款」都有「新增分店」（只有老闆；範例店、只能看的時候不出現），`lib/screens/add_branch_screen.dart` 呼叫 `store_add_branch`（建好先把新分店記成上次的店 `last_store_id`，店家清單讀不到重試 3 次）；月費照 990＋690×分店數。最低工資 `lib/data/min_wage.dart`：**勞動部每年公告後在 `minWageTable` 加一列**（2026 月 29,500／時 196；2027-01-01 起月 30,900／時 205）；員工資料、薪資視窗、每月薪資會提醒、不擋存檔，日薪、兼職的月薪不比。
- 刪除店家、刪除帳號（ops 0190，2026-12-04，#291，修改清單 #13；**只在公版**）：⋯「方案與付款」最下面「刪除店家…」（對話框打完整店名才按得下去；整個帳號底下的店一起，保留 90 天，期間只能看、可以匯出或按「恢復，繼續使用」）。`SubscriptionStatus.closing／deleteAfter`，標題列那條寫哪天刪（老闆可以恢復、員工只能看）；只能看的時候店名選單不出現「新增分店」。⋯「刪除帳號」（打卡平板沒有；還沒有店的建店頁也有）`lib/screens/delete_account_screen.dart`、`lib/data/account_delete.dart`：先問 `accountDeleteCheck`（還在當老闆、打卡平板擋下，講清楚怎麼辦），打「刪除帳號」才按得下去，雲端程式 `delete-account` 刪完自動登出。示範版只改畫面上的狀態，刪帳號只說明。測試：`test/account_delete_test.dart`、`test/subscription_test.dart`。
- 自動排班照班別設人數（ops 0191，2026-12-04，#292，修改清單 #19；**照班別設人數的畫面只在公版**）：用班別代碼的店，排班條件的「每天需要幾個人」改成每個班別各幾人（`_markStaffCodes`／`_markStaffCard`，`lib/screens/shift_plan_screen.dart`）；存在 `shift_staffing.mark_need`（`{"L":2,"D":2}`，資料庫照加總算 need；只改總人數的寫法——舊 App、AI 排班助理——資料庫照原本比例分）。排班引擎 `lib/data/shift_planner.dart`：`markNeedByDay`＋`codeTimes`（兼職的時段算進最像的班別 `markSlotOf`）、特別日子照星期的比例分 `scaleMarkNeed`、還沒照班別存過先把總人數分給前兩個班別 `defaultMarkNeed`；一天的班別分配用最小成本流（缺人分散在各班別）。**缺人、缺正職的分數改成平方（兩家店也是）**：同樣少幾個人，分散在幾天比集中在同一天好（兩位正職不會同一天休）；排正職下限時先排正職少的日子，所以兩家店排出來的班可能跟之前不一樣（照樣要排滿、守條件，`shift_plan_check` 的兩店設定會擋）。結果頁草稿放最上面、缺人收成一句、問題清單收在草稿下面（老闆 12/4：兩家店也換；點問題清單會先把草稿捲回畫面上，再左右捲到那一天）。範本（`lib/data/shift_templates.dart` 的 `marks`）跟資料庫 `app.shift_template` 要一起改。檢查：`tool/shift_plan_check.dart`（餐廳範本、兼職分班、錯開休）。
- 修改清單（三份報告統整，2026-12-04～05；清單 https://claude.ai/artifact/73i6xsq3WPtViSaBpsyFZo ）：
  - **0192**（#237，公版）：自助註冊的店只有老闆、店長能刪營收；試用結束 14 天、扣款失敗 21 天、停權當下、取消後 14 天暫停線上訂位（`app.booking_pause_at`，方案頁與標題列那條寫哪天）；`handover_line_on` 交接頁決定 LINE 那一行怎麼寫。
  - **0193**（#238）：營收搬家可以「用檔案取代」App 手動登記的那天（`revenue_import` 多 `p_replace`；日報表、iCHEF、之前匯入的不蓋），整批復原放回原本那筆。POS（iCHEF 日結報表）讀法在 `lib/data/revenue_import.dart`。
  - **0194**（#239）：內建 AI 每家店每月 600 次（所有 AI 功能一起算，LINE 群組助理不算；`app.platform_config.ai_month_limit`），接自己的 AI 不受限；方案頁、AI 設定看得到用了幾次（`AiMonthUsage`）。
  - **0195**（#240）：營業稅預估 `store_settings.sales_tax_mode`（一般 5%／小規模 1%／免稅；`lib/data/sales_tax.dart`），總覽本月損益可切含稅／未稅。
  - 公版用語 `lib/data/saas_words.dart` 的 `sw()`（核銷→已付款、對應帳號→連結手機帳號…）；之後公版畫面新寫的字照這份。
  - **0196**（#241／#305）：班別代碼照舊，另外加中文名稱 `shift_mark_options.label`（1～8 字）；店型範本帶名稱（`app.shift_template_labels`，App `shift_templates.dart` 的 `labels` 同一份）。公版畫面用 `storeCodeLabels()` 顯示名稱，兩家店一律回空的。
  - 新手待辦（#306，#29）：`lib/data/start_todo.dart`＋`lib/screens/start_todo.dart`，取代總覽的開店設定卡片和「開始使用」；先問最想先解決什麼（記在手機 `start_focus_<店>`）、略過 `start_skip_<店>`、收起來 `start_todo_hidden_<店>`；老闆的 ⋯「開店設定」「打卡開始使用」換成「新手待辦」（店長照舊有打卡開始使用）。存排班人力、套範本、AI 改排班後要 `markOverviewDataChanged()`。
  - **0197**（#242／#307，#33）：日結差額 `daily_revenue.gap_reason`（60 字）、`gap_pending`；只有公版讀寫（`RevenueEntry.gapValues()`），寫了原因或標待核對存檔前不再問差額，列表寫「差額待核對」「差額：原因」。
  - #40（#308）：公版按鈕至少 64×44（`theme.dart`）；班表格子有讀螢幕軟體念的「人名，日期，班別」；公版班表人員長按拖曳排序（`_reorder`，正職一定在前，存的時候不能再拖、不能點人）。
  - 說明（#309，#41）：`lib/data/help_topics.dart` 五段三步驟＋常見問題＋搜尋；寫的是畫面上的按鈕名字，改按鈕記得一起改。
  - #37（公休、營業時間設一次共用）老闆 12/5 選先跳過。
  - #42（#311，公版）：交接頁的 LINE 卡平常收成一行，點開才看設定；「打卡設定」「打卡開始使用」合成一頁 `AttendanceHubScreen`（分頁「開始使用」「規則」；兩個畫面多 `embedded`）。公版 ⋯ 選單只剩「打卡」。
  - #39 剩下那項（#312，公版）：存好的提示放畫面上方（`showMessage(..., top: true)` → `_showTopToast`，蓋在標題列下面、點得穿、3 秒），不蓋住剛存的那一筆；錯誤照舊用下方提示條。營收、進貨、訂位存好時用。
  - #44：量過繪圖引擎（2026-12-05）：Google 那份 br 壓縮 2.29MB／1.57MB，放自己網域（GitHub Pages gzip）2.95MB／2.09MB，老闆選照舊用 Google 的。
  - #47（#314）：預覽版標示改成畫面最上面 14px 的細條（`tool/change_request/mark_preview.py`），只在預覽網址。
  - #45 營運實測（2026-12-05，公版測試環境、測試帳號；報告 https://claude.ai/artifact/KPyF8qPbfs1HnsXMjNDXGX ）：24 項 22 項第一次就對。修了兩個（#313）：時間軸同一桌、還沒入座的兩組開始差不到一小時（`_clashMin`）＝撞在一起，兩組都紅框、往下一層畫（那張桌的列加高）、上面列出來；下一組已入座不算、併桌那組遇到撞在一起不合成一塊（Codex P2）；色塊最窄 44。公版的營收匯出多「客單」。
  - 兩家店的營收匯出（#315，老闆 12/5「開給兩家店」）：兩家店的老闆、店長在營收頁多「營收匯出成 Excel（含客單）」，只開匯出、不開匯入；匯出多客單欄（小城外叫「客單（酒吧）」＝酒吧收入 ÷ 來客數，跟清單、總覽一樣）。
- 班表頁優化盤點（2026-12-05，#317～#319、#322；細節在 ops CLAUDE.md「班表頁優化盤點」）：班表頁打開看營業日那個月用 `bizMonth()`（`lib/data/models.dart`），不要改回 `DateTime.now()` 的月份；連點同一格要照順序寫進資料庫用 `SerialWrites`（`lib/data/serial_writes.dart`）；「填下個月指休」入口 `nextMonthRequestHint`、打卡卡片的標題與說明 `attendanceCardTitle`／`attendanceCardHint`、薪資帶入班表 `scheduleFill` 都已經兩家店也開（不再帶 selfSignup 參數）。班別名稱（`storeCodeLabels`、排班引擎的 `markLabels`）、班的時間就地設照舊只在公版。老闆店長替正職填指休是點日子跳出選單（`_pickRequest`，`request-pick-*` key），員工自己填照舊點一下換下一種。
- 公版的客人訂位頁、我的訂位頁最下面「由「掌櫃」提供的訂位頁」（#320，修改清單 #58）：只有公版、示範版建置設 `window.YC_SAAS` 才顯示，兩家店的 HTML 裡沒有「掌櫃」（`tool/book_check/powered_check.cjs`）。
- 淺色模式、電腦版面、訂位頁配色（修改清單 #54、#55，ops 0214，2026-12-07；電腦版面、訂位頁配色**只在公版**，兩家店照舊下方分頁）：外觀「跟手機設定／深色／淺色」記在這台裝置（`lib/services/theme_pref.dart`；公版：更多 → 帳號 → 外觀；**兩家店也有**（老闆 12/7「兩家店也開」）：⋯ → 外觀，沒選過照舊深色 `defaultThemeChoice`；淺色時隱城 logo 換古銅色 `assets/logos/yincheng_light.png`、載入畫面跟著換 `tool/patch_index.py` 的 `yc-theme`，公版建置時 `tool/saas_boot.py` 拿掉），配色由 `paletteFor()` 決定（`StorePalette.light`：米白底、古銅金，字都過 WCAG AA，`test/theme_light_test.dart` 會算對比）。顏色一律從 `AppColors` 讀，**不要寫死深色底、黑字、米白字**（淺色時會看不到）；換配色時 main.dart 整棵重畫（`_repaintAll`）。掌櫃 logo 淺色用 `assets/brand/zhanggui_light.png`（放 brand/ 才不會被公版建置只留 zhanggui.png 的設定拿掉）；載入畫面、手機網址列顏色 `tool/saas_boot.py` 的 `ycThemeColor`。電腦版面：螢幕 ≥ 1024 寬（`isDesktop()`，`lib/widgets/content_width_limit.dart`）主畫面改左側導覽 `_SideNav`、內容最寬 1120；另外開的頁面置中 880（`pageWrap`）；總覽、訂位（時間軸／平面圖）在電腦上兩欄。訂位頁配色 `booking_profiles.theme`（dark 黑金／light 米白／forest 墨綠／wine 酒紅）：`html` 加 `bt-light`／`bt-forest`／`bt-wine`（`YC.applyTheme`，記在客人瀏覽器 `yc_bt:<代號>`），`tool/book/style.css` 最後那段用變數蓋掉寫死的顏色；App 的小預覽 `_bookingLook` 要一起改。檢查 `tool/book_check/theme_check.cjs`；瀏覽器測試 `test/light_desktop_test.dart`。
- 班表週檢視（修改清單 #52，2026-12-07，**只在公版**）：班表頁「月／週」切換（`schedule-view`），週檢視一週從週日開始、跨月也排滿七天（`lib/data/schedule_week.dart`），另一個月的班表讀在 `_spill`，點那幾天的格子先把那個月換成主要月份再照原本流程改；記在手機 `schedule_week_view`。老闆 12/7 決定複製上週、請假申請、換班申請先不做。測試 `test/schedule_week_test.dart`、`test/schedule_week_view_test.dart`（瀏覽器）。
- 換班（ops 0200，#324，2026-12-06 上線，兩家店和公版都有）：班表頁點一格 →「換班：跟另一格對調」（`shift-swap-start`）→ 上面出現橫條（`shift-swap-banner`）→ 再點另一格（可以換別週、換別人）→ 確認才寫 `swapShift`（rpc `shift_swap`，帶兩格畫面上的記號，被別人改過回 `SHIFT_CHANGED`）。先檢查用 `swapIssues`（`lib/data/schedule_health.dart`）：指休、特休、另一家店有班＝不能換；自訂規則只看「失去上班」的那一天。測試 `test/shift_swap_test.dart`。
- 交接「給誰、哪一班」（ops 0199，#323，修改清單 #53）：做好了，老闆 12/5 先不上線，看 PR。
- `/saas/` 最後 6 項收尾（2026-12-07）：訂位頁看下方分頁 `shownTab`（`data_changes.dart`，HomeShell 切頁時設）—切回訂位就重讀、切走時不自動重讀、看得到時 30 秒一次；通知鈴鐺讀到比上次新的訂位通知 → `reservationsChanged` → 訂位頁馬上重讀（AutoRefresh 多 `refreshNow`、`autoRefreshPaused`）。登入頁：切換登入／建立帳號清掉紅字和密碼（Email 留著）、登入先驗 Email 格式、兩個密碼欄各自顯示；公版登入、建立帳號下面有《服務條款》《隱私權政策》。員工改完名單先換、其他資料一起讀。薪資缺漏名單寫全名（ops 0216）。
- 營業時間與公休（ops 0215，修改清單 #37，只在公版）：設定 →「營業時間與公休」（`store_hours_screen.dart`，只有老闆能改），公休跟訂位設定的每週公休同一個（資料庫同步）。自動排班、班表缺人提醒用 `shiftPlanSetupWithHours`（`lib/data/store_hours.dart`）把公休那天當 0 人；**排班條件頁編輯人數不要用它**（會把 0 存回去）。
- 手機推播（ops 0212，修改清單 #56，2026-12-07；**只在公版**）：「更多 → 手機通知」（`lib/screens/push_settings_screen.dart`，每支手機各自開；iPhone 要先加到主畫面）；只推「班表公布」「我的班被換了」（資料庫 `shift_entry_log` 觸發器排、Edge Function `push-send` 送）。瀏覽器那一段 JS 在 `tool/patch_index.py` 的 `yc-push`，收推播、點通知在 `tool/sw.js`；點通知打開 `?open=schedule&sid=<店的 id>` 切到那家店的班表（`lib/data/push_open.dart`、`AppState._applyPushOpen`）。沒有公開金鑰（環境還沒按「公版環境：產生推播金鑰」）顯示準備中；示範版只說明。登出時這支手機的通知一起關。測試：`test/push_open_test.dart`、`test/push_settings_screen_test.dart`（瀏覽器）。
- 第五份報告（12/7 八種使用者實測，老闆勾 5 項）：遲到的訂位 `reservationLateMinutes`（`lib/data/reservation_models.dart`；還沒入座、過訂位時間 15 分鐘～6 小時，早上 6 點前的時段算隔天凌晨，傳 `taipeiNow()`）清單、時間軸標橘色「晚 N 分鐘」，**兩家店也有**；以下只在公版：標題列那條按鈕 `subscriptionBannerAction`（只能看＝「付款繼續使用」）、方案頁試用到期時間線 `trialTimeline`、只能看時付款卡片有「寫許願單」；進貨選廠商搜尋找不到那一列寫「新增『XX』」點了直接用；開店設定標題改「第 N／4 步」一頁一格；建店頁沒勾同意的錯誤寫在按鈕下面、勾選框看得到就不捲；訂位網址結尾 `SlugInputGuard`（`lib/widgets/slug_input.dart`）打中文會說原因；營業時間的時間選擇一打開是兩格數字（24 小時）。測試 `test/report5_test.dart`。
- ChatGPT 報告（12/7 晚上，ZG-01～14，老闆勾 6 項）：班表打卡卡片的薪資按鈕寫幾月 `payrollEntryLabel`（`payroll_screen.dart`，薪資頁預設上個月 `payrollDefaultMonth`，兩家店也是）；公版營收分類一個都沒填寫「未填分類」、不標橘色、存檔前不問（`_RevenueTile` 的 `noLines`）；自動排班結論下面寫幾位還沒填可以上的日子（`plan-loose-note`，兩家店也是）；開店設定公休寫「自動排班也不排人」、邀請那步寫班表上幾人／App 加入幾人；說明搜尋認得同義說法 `helpSynonyms`（`lib/data/help_topics.dart`，多了「兩個人要換班怎麼辦？」）；訂位頁列表／時間軸／座位圖記在這台裝置（`reservations_view`，兩家店也是）。公版「我的下一班」老闆 12/7 晚上說拿掉。
- 預覽不放進網站的規則（2026-12-08）：GitHub Pages 整個網站上限 1GB，ui/ 預覽分支合併後一直沒刪，網站長到 857MB、發佈連續逾時。`tool/change_request/live_previews.sh` 現在也跳過「PR 都已經關閉」的 ui/ 分支（`closed_ui_branches.py` 用 GH_TOKEN 查 PR；查不到就照舊全部留著），所以 deploy、saas-preview、claude-change 組網站的那一步要給 `GH_TOKEN` 和 `pull-requests: read`。分支本身沒刪（Claude 的連線刪不了分支），之後開預覽分支照舊。
- AI 助理只留一個入口（2026-12-08，**只在公版**）：公版只有標題列右上角的「AI 助理」（「更多 → 進階功能」那一格拿掉）。原本訂位設定、排班條件裡的「用講的改」也收進來：`StoreDocAskScreen(saas:)` 送 `routes: ['booking','shift']`＋`help: helpForAi()`（`lib/data/help_topics.dart`，整份說明），後台 `assistant` 判斷要改設定就回 `kind`＋改前改後（`DocAnswer.proposal／target`），老闆按確認才 `applyBookingAssist`／`applyShiftAssist`；訂位只有老闆、排班老闆店長；右上角「最近的修改」把兩種放一起（`AssistHistorySheet`）。問「怎麼用 App」照說明的按鈕名字回答——**改說明（help_topics.dart）的按鈕名字，AI 也跟著換**。兩家店照舊：訂位設定的「用講的改訂位設定」留著（`BookingAssistantScreen`），AI 助理不帶 routes、help。測試：`test/ai_assistant_settings_test.dart`（瀏覽器）、`test/ai_assistant_test.dart`。
- 12/7 程式審查修正（2026-12-08）：公版的外觀、訂位頁檢視記在 `saas_theme_choice`／`saas_reservations_view`（跟兩家店同一個網域，瀏覽器記錄共用；兩家店照舊 `theme_choice`、`reservations_view`；載入畫面 `tool/saas_boot.py` 讀同一個名字）。訂位頁自動重讀公版 30 秒、兩家店 1 分鐘。所有登出按鈕用 `signOutWithCleanup`（`push_settings_screen.dart`，公版順便關通知）。週檢視跨月、班表卡片「填下個月」也用 `shiftPlanSetupWithHours`。開店設定線上訂位那一頁先帶入「營業時間與公休」的公休（ops 0217 資料庫也擋一層）；邀請同事發過邀請才打勾。
- 掌櫃功能邏輯測試（2026-12-08，報告 https://claude.ai/artifact/7fimEfwy81r5jAstNdGpXH ，ops 0219）：訂位設定「每個時段最多幾組」（`maxGroupsPerSlot`，兩家店也看得到，空白＝不限）；公版「超過幾分鐘還沒到，自動標未到」（`autoNoshowMinutes`，預設 15，自動標的寫「未到（自動）」`reservationStatusText`、不算進未到次數）；總覽「下一組」只算時間還沒到的（`upcomingReservations`、`reservationAt`）。訂位頁：時段滿了寫「已滿」、過了當天截止寫「今天已截止，請來電」（`today_closed_at`）、公版成功頁照 `hold_minutes` 寫保留幾分鐘（`holdText()`）。示範訂位頁 `tool/book_demo/demo.js` 跟著正式版檢查電話、Email、時段名額、改人數上限、今天截止（`tool/book_check/demo_session_check.cjs`）。
- 掌櫃功能邏輯測試（2026-12-08，報告 https://claude.ai/artifact/7fimEfwy81r5jAstNdGpXH ）其他項目：總覽「較上月同星期」照星期幾比 `sameWeekdayDelta`（`lib/data/weekday_compare.dart`，兩家店也是）；公版租金沒填先沿用上個月（`rentCarriedFrom`）、打平自動算前幾個月沒記到的租金人事用這個月的（`breakevenAuto` 的 `fallbackRent／fallbackPayroll`）；月結廠商要選廠商；薪資：打卡比班表少很多標出來 `attendanceShortNote`、支出比收入多說清楚；營收比最近 60 天平常一天多 10 倍以上多問一句（`_hugeNote`）；改了沒存就按返回先問 `UnsavedGuard`（`lib/widgets/unsaved_guard.dart`：新增訂位、訂位設定、薪資修改；盤點是「已盤 N 項還沒送出」）；**之後新增會改資料的表單頁，改了沒存要離開也用它**。公版訂位頁的營業時間由資料庫照「營業時間與公休」寫（ops 0221），App 同一套寫法 `bookingHoursText`／`syncHoursRow`（`lib/data/store_hours.dart`，示範版用）。示範資料對齊：薪資建立的天數、時數照班表（`_schedPay`）、出勤比對照範例班表、漏打下班是阿明那筆。
- 加到手機桌面（2026-12-08，老闆「公版和兩家店都做」）：`tool/patch_index.py` 的 `yc-install` 接住 Android 的安裝提示（`beforeinstallprompt`）、判斷這台手機怎麼加（`ycInstallInfo`：installed／prompt／ios／ios-other／line／inapp／android／desktop），網址上的 `openExternalBrowser=1` 一進來就拿掉。App：`lib/data/install_hint.dart`（步驟、要不要跳）、`lib/services/install_app.dart`、`lib/widgets/install_app.dart`（`showInstallSheet`：Android 一顆「安裝到手機桌面」、iPhone 照步驟從分享選單加（Safari 不給網站跳安裝框）、LINE 裡「改用手機瀏覽器打開」＋複製網址）。每台裝置登入後自動跳一次（`install_hint_seen`，等 4 秒、上面有別的畫面就不跳；示範版、電腦不跳），之後在 ⋯（兩家店）／更多（公版）的「加到手機桌面」；登入頁在 LINE、IG、FB 裡打開時最上面提醒（`InAppBrowserNotice`）。邀請訊息的網址都帶 `openExternalBrowser=1`（LINE 官方參數，點了改用手機瀏覽器）。iPhone 從桌面打開第一次要再登入（主畫面 App 的資料跟 Safari 分開）。測試 `test/install_app_test.dart`。
- 錯誤框（`tool/patch_index.py` 的 `boot-js`）：App 打開之後，別的網站載入的程式出錯只給「Script error.」、沒有檔名的，不跳出來，記在 `ycQuietErrors`（⋯ → 載入速度看得到次數；老闆 2026-12-08，公版登入前的機器人驗證、iPhone 切回 App 時常跳）。打開途中的錯誤、有檔名的錯誤照樣顯示。
- 自動更新（2026-12-08，老闆「不要手動按更新」；兩家店和公版，示範版／預覽沒有）：`lib/widgets/auto_updater.dart`（包在 MaterialApp 的 builder 外面）每 2 分鐘、從背景切回來時問有沒有新版（`checkAppUpdate`，一分鐘內問過就用上次的答案，小鈴鐺共用），等不會打斷人才自己重新載入：只有主畫面（`navigatorKey` 的 `canPop()` 是 false：沒有另外開的頁面、對話框、選單）、游標不在輸入框、`autoUpdateBlockers` 都說沒填東西（登入、建店、強制改密碼這種不在另外開的頁面裡的表單要登記，`lib/data/auto_update.dart`）、2 分鐘沒碰（從背景切回來先等 2 秒、這 2 秒沒人碰）。重新載入前記下分頁（`shownTab`），載入後切回那一頁、上面提示「已更新到最新版」（`ycMarkUpdated`／`ycTakeUpdated`，sessionStorage）；同一個新版 30 分鐘內只自動換一次（`ycAutoReload`，localStorage），載回來還是舊版就交給小鈴鐺，不會一直重新整理。**之後在主畫面（不是另外開的頁面）放可以打字的表單，記得登記 `autoUpdateBlockers`。** 測試 `test/auto_update_test.dart`。
- 掌櫃全 10 情境重測（2026-12-08，ops 0222，細節 ops `docs/handover/功能紀錄.md`）：示範版「只能看」（`?trial=ended`、申請刪除後）寫入跟正式版一樣擋 `READONLY：`——**示範版新增寫入方法，開頭要叫 `_roGuard()`**（`DemoRepository.debugReadOnly` 給測試用）；公版提示條看到只能看的訊息（`isReadOnlyMessage`，`lib/data/subscription.dart`）老闆多一顆「方案與付款」（`openPlanFromMessage`）。示範版登入的人照身分：`_myUid`（老闆 demo-user／店長 u2／正職 u3）、`_mePid`（阿明 f0／阿凱 p1／阿哲 f2）——**示範版「我的」資料一律用 `_mePid`，不要寫死 f0**。新手待辦「設好排班人力」要存過排班條件才打勾（`markStaffingConfirmed`）；自動排班「問題清單（N）・提醒（M）」`issuesTitle`；名冊狀態 `rosterStatus`。測試 `test/report10_test.dart`。
- 掌櫃功能邏輯測試第二輪（2026-12-08，ops 0223）：薪資「N 班沒設時間」只算時薪的人（`PayrollEstimate.untimed`）；存營業時間時，訂位時段在營業時間外會問要不要一起拿掉（`slotsOutsideHours`／`slotsWithout`，`lib/data/store_hours.dart`）；特殊日期設成不開放、那天已經有訂位，先列名單可以直接打電話；不是今天（營業日 `isSameBizDay`）的訂位按入座先問；公版開店設定多「每個時段最多幾組」（建議值 `suggestedSlotGroups`）；同一支電話同一個時段只收一筆（ops 0223，訂位頁英日文翻譯、示範訂位頁同一套）；自動標的未到不算進客人的「未到 N 次」；交接什麼都沒寫按送出，提示寫在面板裡；新增進貨填到一半按返回先問（留著／不要了／留下來，草稿機制照舊）；示範版：換身分進來從第一家店開始、阿明漏打下班落在他有上班的日子（`_mingMissDay`）、新訂位通知的日期跟著範例訂位。測試 `test/logic_round2_test.dart`。
- 信箱與雲端（ops 0225，2026-12-08，兩家店和公版，**只有老闆**）：⋯（兩家店）／更多（公版）「信箱與雲端」→ `lib/screens/cloud_links_screen.dart`（資料 `lib/data/cloud_links.dart`）。連結 Google（Gmail 只讀＋雲端硬碟 `drive.file`）、Dropbox：`cloudLinkStartUrl` 拿一次性代號、`goTo()`（`lib/services/open_external.dart`，同一個分頁）轉去 Edge Function `cloud-link` → 同意畫面 → 回到 App `?cloud=linked|cancel|error&provider=&cs=店`（`cloudReturnOf`，主畫面讀到就切店、打開這頁跳結果、`dropCloudParams()` 清網址）。每天凌晨 4 點資料庫叫 `cloud-backup` 把每日營收、進貨、品項、訂位、班表、員工名冊做成一個 Excel 傳上去（不放身分證、銀行帳號；全部留著）；「立即備份」`cloudBackupNow`。服務設好沒有看 `cloud-link?op=providers`（`CloudProviders`，沒部署＝都「準備中」）。只能看的店照樣能備份（備份＝匯出，示範版不擋）。小鈴鐺 kind `cloud`（連續 2 天備份失敗）點了打開這頁。示範版按連結直接當成連好了。測試 `test/cloud_links_test.dart`。
- 整月待匯款（ops 0224，2026-12-08，兩家店和公版，**只有老闆**）：⋯（兩家店）／更多（公版）「待匯款」→ `lib/screens/payables_screen.dart`（資料 `lib/data/payables.dart`）。看的是某個月的帳、下個月付，一打開是上個月；四段：員工薪資（實發−領現）、月結廠商（已核銷＝已付款，自動打勾）、租金、固定支出；每筆勾「已匯款」（`payableMark`）、到期日、完整帳號（`CopyButton` 複製）；租金、固定支出的收款帳號在這頁填（`savePayablePayee`）；右上角改每月幾號付。小鈴鐺 kind `payables` 點了打開這頁。示範版照示範資料算、存在記憶體；示範版的寫入方法開頭都有 `_roGuard()`。**上面分頁 廠商／薪資／租金／其他**（`payableTabs`、`payablesInTab`；老闆 12/8「像公版的帳務那樣分類」，兩家店也是），其他＝固定支出＋**手動加的**（ops 0226，`PayableManual`、`savePayableManual`／`stopPayableManual`：只有這個月／每個月都有，「從這個月起不用了」；key `man:<id>`）。測試 `test/payables_test.dart`。
- 帳務分頁、進貨與庫存（ops 0227，2026-12-08，**兩家店**）：下方分頁改成 總覽、營收、**帳務**（老闆、店長；`lib/screens/store_ledger_screen.dart`）、**進貨與庫存**（`LedgerScreen(segments: ['進貨', '庫存'])`，`_stockSeg`；`_go('進貨'／'庫存')` 會切到這一頁再切分段）、班表；兼職照舊只有庫存。帳務一次看一個月（一打開上個月）：薪資卡（`payrollReport`，小城外店長看不到薪資的照 `payrollAccess`）、月結廠商卡（`monthPurchases` 照廠商加總）各有「X 月已校對完」開關（`setPayableConfirm`／`payableConfirms`，資料庫 `payable_confirms`），打開那個月的才列進待匯款；老闆另外有待匯款卡（點了打開 `PayablesScreen(initialMonth:)`）和其他支出明細（`DashboardScreen(expensesMonth:)`：總覽同一套程式只畫支出明細，改了叫總覽重讀；兩家店的總覽不再放支出明細）。⋯ 選單的待匯款拿掉。待匯款：租金、固定支出不再自動列，「手動加一筆」多了分類（`PayableManual.category`：租金→租金分頁、其他）；薪資、廠商分頁上面也有校對完的開關（公版老闆在這裡按）。測試 `test/payables_test.dart`。
- 公版：加到手機桌面用店家自己的名字和 logo（2026-12-08，老闆「像小城外這樣」，**只在公版**）：`tool/saas_boot.py` 的 `ycSetHomeIcon(店名, logo 網址)` 換 title、`apple-mobile-web-app-title`、`apple-touch-icon`、`icon`，manifest 換成產生的（Blob；start_url／scope 用絕對網址）；logo 用 canvas 畫（180／192／512）：四個角不透明的 logo 用邊緣的顏色當底、整張放滿（老闆 12/8「滿版不要黑邊」），透明的 logo 畫在深色底、放大到 84%。Dart `lib/services/home_icon.dart` 的 `syncHomeIcon`：主畫面選到店、改店名時（`home_shell.dart`）、「訂位頁的樣子」換 logo 存好時呼叫；登出（`signOutWithCleanup`）回到掌櫃。logo 只用店家自己上傳的（`homeIconLogoUrl`，內建圖不用），沒有就只換名字。已經加到桌面的要刪掉重加才會換（加到桌面的說明 `homeIconNote` 有寫）。測試 `test/home_icon_test.dart`。
- 公版兼職的「交接」分頁（2026-12-08，老闆：店裡平板的公用帳號）：第一個分頁直接是 `HandoverScreen(embedded: true)`（沒有標題、返回鍵，只留交接／提醒兩個分頁），不再放今日訂位卡和兼職說明；兩家店的兼職照舊。測試 `test/saas_nav_test.dart`。
- 上新版後打開不用等（2026-12-09，老闆「公版載入很慢」；兩家店和公版）：`tool/sw.js` 的 `versioned`：啟動檔 `flutter_bootstrap.js?v=新版` 手機裡沒有、但有上一版的成對檔案，就先用上一版打開，新版啟動檔＋主程式在背景下載（`refreshPair`，兩個都存好才算、最多留兩版），存好後送 `yc-stale` → 畫面把 `window.ycBuild` 設成 stale → 自動更新等沒人操作時重新載入。啟動檔和主程式一定成對（Flutter 版本沒有固定，新啟動檔配舊主程式可能壞）。全新的手機照舊要下載一次。**2026-12-09 第二次（公版還是慢）**：字型、圖示、資產清單（`assets/`、`icons/`、`manifest.json`）原本每次打開都先上網問（App 要等字型回來才開始跑），改成手機裡有就直接用（`assetCached`，每次部署存一份 key 帶 `yc_av`，換版後先用上一版的、背景下載新的）；App 網頁本身也是手機裡有就直接打開、背景更新（`pageCached`），按更新重新載入（網址帶 `u=`）才先上網；條款頁（legal/）不再蓋掉 App 的網頁。檢查 `node tool/book_check/sw_check.cjs`。
- 指定日期的提醒到那天主動通知（ops 0228，2026-12-09，兩家店和公版）：提醒的「一次」改名「指定日期」，選了日期下面寫 `reminderDueNote`（下午 3 點通知）。資料庫每天台北 15:00 發小鈴鐺「今天要做」，LINE 照「提醒」那格（`line_notify_events.dart` 說明已改）；公版推播網址 `?open=reminders&sid=`：`pushOpenTargets`／`pushOpenTab`（`lib/data/push_open.dart`），`AppState` 把 `tabRequest` 設「提醒」，`HomeShell._onTabRequest` 打開 `HandoverScreen(initialTab: 1)`。手機通知頁多「今天要做」。測試 `test/reminder_due_test.dart`、`test/push_open_test.dart`。
- 帳務的月結廠商卡照類別分段（ops 0229，2026-12-09，兩家店）：跟「進貨與庫存」的月結廠商同一套——類別照 `costCategories` 的順序、舊類別照 `displayAs` 合併，廠商用 `vendorGroupName`（`lib/data/vendor_rules.dart`：廠商欄空白看備註、去括號、照廠商名稱設定合併，都沒有＝「未填廠商」）；點類別 `openVendorCategory`（`purchases_screen.dart`）打開進貨頁同一個明細，回來重讀。待匯款資料庫用 `app.vendor_group_name` 同一套。測試 `test/vendor_group_name_test.dart`。
- 公版版面跟兩家店一樣（2026-12-09，老闆）：公版下方分頁也是 總覽、營收、帳務（`StoreLedgerScreen`）、進貨與庫存、班表；訂位從總覽的今日訂位卡進；原本「更多」分頁收回右上角「⋯」（`MoreMenuButton`，`lib/screens/more_screen.dart`，key `more-<項目>`）；公版其他支出明細也搬到帳務。公版兼職照舊 交接、訂位、班表、庫存。說明、提示裡的「更多 →」「班表與人事 →」都改成「右上角 ⋯ →」「班表 →」。帳務的月結廠商：名稱和金額中間點點線（`LeaderRow`／`DotLeader`，`lib/widgets/dot_leader.dart`；進貨頁的廠商分組標題也用），整家扣完是負的（只有退貨、二店轉出）不列、不算進合計（待匯款資料庫本來就只列正的），同一家有退貨照扣。測試 `test/saas_nav_test.dart`、`test/store_ledger_negative_test.dart`。
- 待匯款的月結廠商（ops 0230，2026-12-09，兩家店和公版）：打勾＝已匯款、預設不勾（原本核銷過自動勾）；金額＝這家這個月全部月結進貨（退貨照扣），同一家不分類別合併一行；每行「看各類別明細」（`vendorCategoryBreakdown`，`lib/data/payables.dart`，跟帳務同一套類別、廠商認法）。帳務的月結廠商卡照舊照類別分。測試 `test/payables_test.dart`。排序（老闆 12/9）：類別一律 酒水 → 餐食 → 雜項（`categoryOrder`，照 costGroup，不照設定順序），帳務月結廠商卡、待匯款、看各類別明細同一套；待匯款的廠商照主要類別分段（`vendorPayableGroups`：同一家跨類別放金額多的那類），各段、薪資都金額從高到低（`payablesInTab`）。
- App 內「功能許願」（2026-10-27）：`.github/workflows/claude-change.yml` 由 Supabase Edge Function 派工，Claude 依 `tool/change_request/prompt.md` 修改，結果放 `cr/<代號>` 分支＋PR＋預覽 `…/preview/<代號>/`；只有老闆在 App 按「上線」才合併。**不要直接在 GitHub 合併 cr/ 開頭的 PR。**

## UI UX Pro Max（只在本專案）
- `.claude/skills/ui-ux-pro-max/` 是 UI UX Pro Max skill（MIT，來源 nextlevelbuilder/ui-ux-pro-max-skill，版本記在 `skills-lock.json`），只裝在這個 repo，不影響官網與活動頁。
- **只用它的易用性規則**：觸控大小、表單與錯誤提示、導覽、無障礙、載入狀態、圖表選擇、Flutter 實作（`--stack flutter`）。
- **不要用它挑風格、配色、字體**：品牌外觀一律沿用 App 現有設計（深色底 #0A0A09、現代黑體搭配字重對比、一句話說明），兩者衝突時以現有設計為準。

## Claudex Loop（Claude 寫計畫、Codex 挑毛病，只在本專案）
- `.claude/skills/` 下的 `claudex-loop`、`codex-review`、`codex-build`、`claudex-route`，來源 chaseai-yt/claudex-loop（MIT，commit 53cddc4，2026-11-04 加入）。
- **只用在大功能**：POS 結帳、訂金／金流、權限、資料庫結構、訂位核心流程這類一出錯就影響營收或客人的改動；先跑 claudex-loop 把計畫審到 Codex 同意，再動手。改文字、顏色、小 UI 不要用。
- 需要能執行 Codex CLI 且已 `codex login` 的環境（老闆的 Mac）；沒有 Codex 時不要硬跑，照一般流程做並說明。
- **「功能許願」自動派工（`claude-change.yml`）不要使用這四個 skill。**

## 寫程式守則（Karpathy 四原則）
- 來源：multica-ai/andrej-karpathy-skills（MIT），2026-11-04 加入；整理自 Andrej Karpathy 對 AI 寫程式常見毛病的觀察（不是他本人寫的）。
- 和本檔其他規則衝突時，以本專案規則為準。
- 無人在場時（例如「功能許願」自動派工）：不要停下來等人回答，把假設和取捨寫進 PR 說明。

**Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

### 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:
- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

### 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

### 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:
- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:
- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

### 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:
```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.

---

**These guidelines are working if:** fewer unnecessary changes in diffs, fewer rewrites due to overcomplication, and clarifying questions come before implementation rather than after mistakes.
