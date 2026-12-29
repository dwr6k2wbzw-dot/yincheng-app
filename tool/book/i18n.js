// 訂位頁多語系（老闆 2026-10-17：客人可選中文／英文／日文；確認信照客人選的語言寄）
// 語言：網址 ?lang=en|ja|zh ＞ 英文靜態頁 book/<店>/en/（html 上有 data-lang）＞ 上次選的（localStorage）＞ 手機語言 ＞ 中文
(function () {
  const LANGS = ['zh', 'en', 'ja'];
  let lang = new URLSearchParams(location.search).get('lang');
  if (!LANGS.includes(lang)) lang = document.documentElement.dataset.lang;
  if (!LANGS.includes(lang)) {
    try { lang = localStorage.getItem('yc_lang'); } catch (_) { lang = null; }
  }
  if (!LANGS.includes(lang)) {
    const n = (navigator.language || '').toLowerCase();
    lang = n.startsWith('ja') ? 'ja' : n.startsWith('zh') ? 'zh' : n ? 'en' : 'zh';
  }
  const D = {
    zh: {
      htmlLang: 'zh-Hant-TW', booking: '線上訂位', loading: '載入中…', myBooking: '我的訂位',
      date: '1. 日期', time: '2. 時間', party: '3. 人數', contact: '4. 聯絡資料',
      less: '減少', more: '增加', name: '姓名', namePh: '例如：王', titles: '稱謂', nameReq: '姓名、稱謂（必填）', mr: '先生', ms: '小姐',
      phone: '手機（必填）', email: 'Email（必填，確認信會寄到這裡）', note: '備註（選填）',
      submit: '確認訂位', submitWith: (w, n) => '確認訂位・' + w + '・' + n + ' 位', sending: '送出中…',
      privacy: '送出後，店家會用這些資料處理您的訂位。活動、優惠要寄給您，會另外問過您。',
      // 個資說明：個人資料保護法第 8 條要告知的事（誰、目的、類別、方式、對象、地區、期間、權利、不填的影響），改了三種語言一起改
      privacyMore: '個資說明', privacyHow: '「掌燈」怎麼保管這些資料',
      privacyRows: (o) => [
        ['誰在蒐集', o.name || '這家店'],
        ['做什麼用', '確認、聯絡和安排您的訂位，下次來時認得您，以及做不含個人資料的統計。'],
        ['哪些資料', '您填的姓名、稱謂、電話、Email、日期時間、人數和備註，之後有沒有到店的紀錄，和店家自己加的標籤、備註。備註請不要寫身分證字號或病歷這類資料。'],
        ['怎麼用', '存在訂位系統裡，給店裡的人查詢和安排；店家請 AI 幫忙整理時，會把需要的部分交給 AI。'],
        ['誰會用到', o.saas ? '店裡的人，和替店家處理資料的廠商：訂位系統「掌燈」和它的雲端主機、寄信、備份、AI 服務，以及店家用的 LINE。' : '店裡的人，和替店家處理資料的雲端主機、寄信、備份、AI、LINE 服務。'],
        ['在哪裡用', (o.saas ? '台灣、日本、美國' : '台灣、韓國、日本、美國') + '，和這些廠商設有機房的其他地方。'],
        ['用多久', '訂位結束後，店家會留著紀錄，方便您下次來和處理問題，不再需要時刪除。您也可以隨時請店家刪除。'],
        ['您的權利', '可以向店家要求查詢、閱覽、給您一份複本、補充、更正、停止使用或刪除。' + (o.tel ? '請打 ' + o.tel + '。' : '請直接聯絡店家。')],
        ['不填的話', '必填的沒填，就沒辦法在這裡訂位，請直接聯絡店家；選填的不填沒關係。'],
        ...(o.ga ? [['流量統計', '這一頁用 Google Analytics 看有多少人來，不會送出您的姓名、電話、Email 和訂位內容。']] : []),
      ],
      powered: '由「掌燈」提供的訂位頁',
      paused: '目前暫停線上訂位，請直接聯絡店家。', noDays: '目前沒有可以訂的日期。',
      partyNote: (n) => '線上訂位一組最多 ' + n + ' 位；更多人數或包場請直接聯絡店家。',
      address: '地址', tel: '電話', minSpend: '低消', minAmount: (amt) => '每人 ' + amt + ' 元',
      prevMonth: '上個月', nextMonth: '下個月', monthTitle: (y, m) => y + '年' + m + '月',
      week: ['日', '一', '二', '三', '四', '五', '六'],
      window: (n) => '僅開放' + (n === 7 ? '一週' : n + '日') + '內訂位',
      closed: '公休', full: '已滿', today: '（今日）', pickDate: '請選日期',
      dsel: (d) => (d.getMonth() + 1) + '月' + d.getDate() + '日 週' + D.zh.week[d.getDay()],
      dateLabel: (d) => (d.getMonth() + 1) + '/' + d.getDate() + '（週' + D.zh.week[d.getDay()] + '）',
      noSlots: '這天沒有開放的時段',
      altTitle: '這天還可以訂我們的另一家店', altPaused: '我們的另一家店可以線上訂位', altGo: (n) => '改訂' + n,
      dayFull: '這天的訂位已滿，請選別天或直接來電。',
      dayLeft: (n) => '這天只剩 ' + n + ' 位，請調整人數或選別天。',
      largeFull: (n) => '這天 ' + n + ' 位以上的訂位已滿，請選別天或直接來電。',
      fewLeft: (n) => '這天還剩 ' + n + ' 位。',
      needDateTime: '請先選日期和時間', needTime: '請先選時間', needTitle: '請選先生或小姐',
      captchaNeed: '請先完成上方「我不是機器人」的驗證，再按確認訂位。', captchaOff: '這家店的線上訂位還沒設定完成，請直接聯絡店家。',
      booked: '訂位成功 ✓', guests: (n) => n + ' 位',
      hold: '訂位座位保留 15 分鐘，逾時未抵達將自動取消訂位，敬請見諒。',
      // ops 0219（公版）：保留幾分鐘照店家設定；沒開自動標未到就請客人晚到先來電
      holdN: (n) => '訂位座位保留 ' + n + ' 分鐘，晚到請先來電告知店家；超過時間還沒到，店家會跟您確認，座位可能讓給其他客人。',
      holdCall: '請準時抵達，晚到請先來電告知店家。',
      // BIZ-1218 #13：店家沒填電話時不叫客人來電
      holdNNoTel: (n) => '訂位座位保留 ' + n + ' 分鐘；超過時間還沒到，店家會跟您確認，座位可能讓給其他客人。',
      holdCallNoTel: '請準時抵達。',
      telIs: (p) => '店家電話 ' + p + '。',
      dayFullNoTel: '這天的訂位已滿，請選別天。',
      largeFullNoTel: (n) => '這天 ' + n + ' 位以上的訂位已滿，請選別天。',
      slotFull: '已滿',
      // BIZ-1218 #04：早上 6 點前的時段是這天晚上之後的凌晨
      lateNight: (md) => md + ' 凌晨',
      // 第 5 批 B-01：過半夜的時段另起一行，寫客人真的要來的那一天
      afterMidnight: (d) => '過了半夜・' + (d.getMonth() + 1) + '/' + d.getDate() + '（' + D.zh.week[d.getDay()] + '）凌晨',
      // 第 5 批 B-32：送出時最後的名額剛好被訂走
      dayJustFull: '剛剛被訂滿了，這天沒有位子了。請選別天，或直接來電。', dayJustFullNoTel: '剛剛被訂滿了，這天沒有位子了，請選別天。',
      todayPaused: (p) => '今天不再收線上訂位' + (p ? '，今天要來請直接來電 ' + p : '，今天要來請直接聯絡店家') + '。',
      todayClosed: (t, p) => '今天的線上訂位已在 ' + t + ' 截止' + (p ? '，今天要來請直接來電 ' + p : '，今天要來請直接聯絡店家') + '。',
      mailing: '正在寄確認信…',
      mailSent: (e) => '確認信已寄到 ' + e + '（沒收到請看垃圾郵件）',
      mailSoon: (e) => '確認信正在寄到 ' + e + '，幾分鐘內會收到（沒收到請看垃圾郵件）',
      mailLate: '確認信寄送延遲，訂位已成功，請保留這個畫面。',
      manageHint: (url) => '要改時間、改人數或取消，請點確認信裡的連結，或<a href="' + url + '">點這裡</a>（改人數需經店家確認）。',
      status: { confirmed: '已確認', cancelled: '已取消', arrived: '已到店', no_show: '未到' }, statusLabel: '狀態：',
      pending: (n) => '已申請改為 ' + n + ' 位，等待店家確認（確認後會寄信通知您）。',
      approved: (n) => '店家已確認改為 ' + n + ' 位。',
      rejected: (req, n) => '上次申請改為 ' + req + ' 位，店家無法調整，維持 ' + n + ' 位。',
      // 第 6 批 B-27：客人自己改日期、時間
      moveTitle: '改日期或時間', moveBtn: '改日期、時間', moveNote: '選好新的時間就直接改，不用等店家確認。', movePick: '先選新的日期和時間', moveTo: (w) => '改成 ' + w, moveKeep: '先不改',
      moveNow: '現在', moved: '改好了 ✓ 新的時間會寄信給您。', moveWas: (w) => '原本是 ' + w, moveNone: '最近都訂滿了，要改時間請直接來電。', moveNoneNoTel: '最近都訂滿了，要改時間請直接聯絡店家。',
      moveChanged: '店家剛剛改過這筆訂位，下面是最新的內容。還要改時間的話請再選一次。', moveRetry: '網路不穩，不確定剛剛有沒有送到。請再按一次，不會改兩次。', rebook: '重新訂位',
      noticeNote: (m) => '要提早 ' + D.zh.dur(m) + '訂', dur: (m) => (m < 60 ? m + ' 分鐘' : m % 1440 === 0 ? m / 1440 + ' 天' : m / 60 + ' 小時'),
      changeParty: '更改人數', changeNote: (n) => '臨時增減人數需經店家確認；確認前仍以原本 ' + n + ' 位保留。',
      sendChange: '送出更改申請', editChange: '修改申請', withdrawn: '已撤回更改申請。', changedReload: '店家剛剛改過這筆訂位，下面是最新的內容。還要取消的話請再按一次。', withdrawBtn: (n) => '撤回申請，維持 ' + n + ' 位',
      cancelBtn: '取消這筆訂位', cancelling: '取消中…', cancelConfirm: '確定要取消這筆訂位嗎？', cancelAsk: (w) => '確定要取消 ' + w + ' 的訂位嗎？取消後名額會釋出，不能復原。', cancelKeep: '不要取消', cancelYes: '確定取消', cancelled: '已取消，名額已釋出。',
      badLink: '連結不完整，請從確認信重新點開', notFound: '找不到這筆訂位，請從確認信重新點開',
      passed: '訂位時間已經過了，要取消或更改請直接來電。', passedNoTel: '訂位時間已經過了，要取消或更改請直接聯絡店家。',
      netErr: '連線失敗，請稍後再試',
      arrivalChanged: '到店日期有變，請確認日期並重新選擇時段。',
      checkMail: '訂位結果尚未確認，請先檢查確認信或聯絡店家。',
      partyChanged: '申請已變更或處理完畢，未撤回。請確認最新內容。',
      withdrawUnavailable: '無法確認撤回結果，請重新整理或聯絡店家。',
      netRetry: '網路不穩，不確定剛剛有沒有送到。請再按一次「確認訂位」，不會重複訂位。',
      // 訂位頁打不開（網址錯了、店家換了網址；試用報告 2026-12-02）：照語言說明，給客人出路
      notFoundTitle: '找不到這個訂位頁', notFoundBody: '網址可能少打了一段，或是店家換了網址。請確認網址，或直接聯絡店家訂位。',
      goBack: '回上一頁', retry: '重新整理',
    },
    en: {
      htmlLang: 'en', booking: 'Reservation', loading: 'Loading…', myBooking: 'My Reservation',
      date: '1. Date', time: '2. Time', party: '3. Guests', contact: '4. Contact',
      less: 'Fewer', more: 'More', name: 'Name', namePh: 'e.g. Smith', titles: 'Title', nameReq: 'Name and title (required)', mr: 'Mr.', ms: 'Ms.',
      phone: 'Mobile (optional)', email: 'Email (required, confirmation will be sent here)', note: 'Notes (optional)',
      submit: 'Confirm reservation', submitWith: (w, n) => 'Confirm · ' + w + ' · ' + n + (n === 1 ? ' guest' : ' guests'), sending: 'Sending…',
      privacy: 'The venue uses these details to handle your booking. It will ask you separately before sending any offers.',
      privacyMore: 'How your data is handled', privacyHow: 'How Zhangdeng protects this data (in Chinese)',
      privacyRows: (o) => [
        ['Who collects it', o.name || 'This venue'],
        ['What it is for', 'To confirm, contact you about and arrange your booking, to recognise you next time, and for statistics that contain no personal data.'],
        ['What is collected', 'The name, title, phone, email, date, time, party size and notes you enter, whether you came, and tags or notes the venue adds. Please do not write ID numbers or medical records in the notes.'],
        ['How it is used', 'It is kept in the booking system for the venue’s staff to look up and arrange tables. When the venue asks AI for help, the parts it needs are passed to the AI.'],
        ['Who uses it', o.saas ? 'The venue’s staff, and the providers that process data for the venue: the booking system Zhangdeng with its cloud hosting, email, backup and AI services, and LINE if the venue uses it.' : 'The venue’s staff, and the cloud hosting, email, backup, AI and LINE services that process data for the venue.'],
        ['Where', (o.saas ? 'Taiwan, Japan, the United States' : 'Taiwan, South Korea, Japan, the United States') + ' and other places where these providers run data centers.'],
        ['How long', 'After your booking, the venue keeps the record for your next visit and to sort out any problems, and deletes it when it is no longer needed. You can ask the venue to delete it at any time.'],
        ['Your rights', 'You can ask the venue to let you see or copy your data, add to it, correct it, stop using it or delete it. ' + (o.tel ? 'Please call ' + o.tel + '.' : 'Please contact the venue directly.')],
        ['If you leave it blank', 'Without the required fields you cannot book here; please contact the venue directly. Optional fields can be left empty.'],
        ...(o.ga ? [['Visitor statistics', 'This page uses Google Analytics to count visits. Your name, phone, email and booking details are not sent to it.']] : []),
      ],
      powered: 'Booking page by Zhangdeng',
      paused: 'Online reservations are paused. Please contact us directly.', noDays: 'No dates are available right now.',
      partyNote: (n) => 'Online reservations are for up to ' + n + ' guests. For larger groups or private events, please contact us.',
      address: 'Address', tel: 'Phone', minSpend: 'Minimum', minAmount: (amt) => 'NT$' + amt + ' per person.',
      prevMonth: 'Previous month', nextMonth: 'Next month', monthTitle: (y, m) => ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][m - 1] + ' ' + y,
      week: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'],
      window: (n) => 'Bookings open up to ' + (n === 7 ? 'one week' : n + ' days') + ' ahead',
      closed: 'Closed', full: 'Full', today: ' (Today)', pickDate: 'Please choose a date',
      dsel: (d) => D.en.week[d.getDay()] + ', ' + ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.getMonth()] + ' ' + d.getDate(),
      dateLabel: (d) => D.en.week[d.getDay()] + ' ' + (d.getMonth() + 1) + '/' + d.getDate(),
      noSlots: 'No times available on this day',
      altTitle: 'Our sister bar still has seats on this day', altPaused: 'You can book our sister venue online', altGo: (n) => 'Book ' + n,
      dayFull: 'This day is fully booked. Please choose another day or call us.',
      dayLeft: (n) => 'Only ' + n + ' seats left on this day. Please adjust the party size or choose another day.',
      largeFull: (n) => 'Reservations for ' + n + ' or more guests are full on this day. Please choose another day or call us.',
      fewLeft: (n) => 'Only ' + n + ' seats left on this day.',
      needDateTime: 'Please choose a date and time first', needTime: 'Please choose a time first', needTitle: 'Please choose Mr. or Ms.',
      captchaNeed: 'Please complete the "I am human" check above, then confirm.', captchaOff: 'Online booking for this venue is not set up yet. Please contact the venue directly.',
      booked: 'Reservation confirmed ✓', guests: (n) => n + (n === 1 ? ' guest' : ' guests'),
      hold: 'Your table will be held for 15 minutes. If you have not arrived by then, the reservation will be cancelled automatically. Thank you for your understanding.',
      holdN: (n) => 'Your table will be held for ' + n + ' minutes. If you are running late, please call us. If you have not arrived by then, the restaurant will contact you and may give the table to other guests.',
      holdCall: 'Please arrive on time, and call us if you are running late.',
      holdNNoTel: (n) => 'Your table will be held for ' + n + ' minutes. If you have not arrived by then, the restaurant will contact you and may give the table to other guests.',
      holdCallNoTel: 'Please arrive on time.',
      telIs: (p) => 'Phone: ' + p + '.',
      dayFullNoTel: 'This day is fully booked. Please choose another day.',
      largeFullNoTel: (n) => 'Reservations for ' + n + ' or more guests are full on this day. Please choose another day.',
      slotFull: 'Full',
      lateNight: (md) => 'early ' + md,
      afterMidnight: (d) => 'After midnight · early ' + D.en.week[d.getDay()] + ' ' + (d.getMonth() + 1) + '/' + d.getDate(),
      dayJustFull: 'The last seats on this day were just taken. Please choose another day or call us.', dayJustFullNoTel: 'The last seats on this day were just taken. Please choose another day.',
      todayPaused: (p) => 'We are not taking online bookings for today. ' + (p ? 'To come today, please call ' + p + '.' : 'To come today, please contact us directly.'),
      todayClosed: (t, p) => 'Online booking for today closed at ' + t + '. ' + (p ? 'To come today, please call ' + p + '.' : 'To come today, please contact us directly.'),
      mailing: 'Sending confirmation email…',
      mailSent: (e) => 'Confirmation sent to ' + e + ' (please check your spam folder if you don’t see it).',
      mailSoon: (e) => 'Your confirmation is on its way to ' + e + ' and should arrive in a few minutes (please check your spam folder if you don’t see it).',
      mailLate: 'The confirmation email is delayed, but your reservation is confirmed. Please keep this screen.',
      manageHint: (url) => 'To change the time or party size, or to cancel, use the link in the confirmation email, or <a href="' + url + '">tap here</a> (party size changes need our confirmation).',
      status: { confirmed: 'Confirmed', cancelled: 'Cancelled', arrived: 'Arrived', no_show: 'No-show' }, statusLabel: 'Status: ',
      pending: (n) => 'You asked to change to ' + n + ' guests. Waiting for our confirmation (we’ll email you).',
      approved: (n) => 'Confirmed: party size changed to ' + n + '.',
      rejected: (req, n) => 'We couldn’t change to ' + req + ' guests; your reservation stays at ' + n + '.',
      moveTitle: 'Change date or time', moveBtn: 'Change date or time', moveNote: 'Pick a new time and it is changed right away. No need to wait for us.', movePick: 'Choose a new date and time', moveTo: (w) => 'Change to ' + w, moveKeep: 'Keep the current time',
      moveNow: 'Now', moved: 'Done ✓ We will email you the new time.', moveWas: (w) => 'Previously ' + w, moveNone: 'We are fully booked for now. Please call us to change the time.', moveNoneNoTel: 'We are fully booked for now. Please contact us to change the time.',
      moveChanged: 'The restaurant just updated this booking. Here are the latest details. Please choose again if you still want to change the time.', moveRetry: 'The connection dropped, so we are not sure it arrived. Please press again; it will not be changed twice.', rebook: 'Book again',
      noticeNote: (m) => 'Book at least ' + D.en.dur(m) + ' ahead', dur: (m) => { const [n, u] = m < 60 ? [m, 'minute'] : m % 1440 === 0 ? [m / 1440, 'day'] : [m / 60, 'hour']; return n + ' ' + u + (n === 1 ? '' : 's'); },
      changeParty: 'Change party size', changeNote: (n) => 'Changes need our confirmation. Until then, your table stays reserved for ' + n + '.',
      sendChange: 'Send change request', editChange: 'Update request', withdrawn: 'Change request withdrawn.', changedReload: 'The restaurant just updated this booking. Here are the latest details. Press cancel again if you still want to cancel.', withdrawBtn: (n) => 'Withdraw request (keep ' + n + ')',
      cancelBtn: 'Cancel this reservation', cancelling: 'Cancelling…', cancelConfirm: 'Cancel this reservation?', cancelAsk: (w) => 'Cancel your reservation for ' + w + '? This can\'t be undone.', cancelKeep: 'Keep it', cancelYes: 'Yes, cancel', cancelled: 'Cancelled. Thank you for letting us know.',
      passed: 'Your reservation time has passed. Please call us to cancel or make changes.', passedNoTel: 'Your reservation time has passed. Please contact us directly to cancel or make changes.',
      badLink: 'This link is incomplete. Please open it again from the confirmation email.', notFound: 'Reservation not found. Please open the link again from the confirmation email.',
      netErr: 'Connection failed. Please try again later.',
      arrivalChanged: 'The arrival date has changed. Please check the date and choose a time again.',
      checkMail: 'Please check your confirmation email or contact the restaurant before booking again.',
      partyChanged: 'This request was changed or processed. Nothing was withdrawn. Please check the latest details.',
      withdrawUnavailable: 'Unable to verify the withdrawal. Please refresh or contact the restaurant.',
      netRetry: 'The connection dropped, so we are not sure your request arrived. Please press “Confirm” again to check. You will not be booked twice.',
      notFoundTitle: 'Booking page not found', notFoundBody: 'The link may be incomplete, or the venue may have changed it. Please check the link, or contact the venue directly to book.',
      goBack: 'Go back', retry: 'Try again',
    },
    ja: {
      htmlLang: 'ja', booking: 'オンライン予約', loading: '読み込み中…', myBooking: 'ご予約内容',
      date: '1. 日付', time: '2. 時間', party: '3. 人数', contact: '4. ご連絡先',
      less: '減らす', more: '増やす', name: 'お名前', namePh: '例：山田', titles: '敬称', nameReq: 'お名前・敬称（必須）', mr: '男性', ms: '女性',
      phone: '携帯電話（任意）', email: 'メール（必須・確認メールをお送りします）', note: '備考（任意）',
      submit: '予約を確定する', submitWith: (w, n) => '予約を確定・' + w + '・' + n + ' 名', sending: '送信中…',
      privacy: 'ご入力の情報は、ご予約の対応に使用します。イベントなどのご案内をお送りする場合は、別途おうかがいします。',
      privacyMore: '個人情報の取り扱い', privacyHow: '「掌燈」のデータ管理について（中国語）',
      privacyRows: (o) => [
        ['取得者', o.name || 'このお店'],
        ['利用目的', 'ご予約の確認・ご連絡・お席の手配、次回ご来店時の確認、個人を特定しない統計のため。'],
        ['取得する情報', 'ご入力いただいたお名前・敬称・電話番号・メール・日時・人数・備考、ご来店の有無、お店が付けるタグやメモ。備考に身分証番号や病歴などは書かないでください。'],
        ['利用方法', '予約システムに保存し、お店のスタッフが確認やお席の手配に使います。お店が AI に整理を頼むときは、必要な部分を AI に渡します。'],
        ['利用する人', o.saas ? 'お店のスタッフと、お店に代わってデータを扱う事業者（予約システム「掌燈」とそのクラウド・メール送信・バックアップ・AI サービス、お店が使う LINE）。' : 'お店のスタッフと、お店に代わってデータを扱うクラウド・メール送信・バックアップ・AI・LINE の各サービス。'],
        ['利用する地域', (o.saas ? '台湾、日本、アメリカ' : '台湾、韓国、日本、アメリカ') + '、および上記の事業者がデータセンターを置くその他の地域。'],
        ['利用期間', 'ご予約の後も、次回のご来店や問題の対応のためにお店が記録を保管し、不要になったら削除します。いつでもお店に削除を依頼できます。'],
        ['お客様の権利', 'お店に対して、閲覧・写しの交付・追加・訂正・利用停止・削除を求めることができます。' + (o.tel ? o.tel + ' までお電話ください。' : '直接お店にご連絡ください。')],
        ['未入力の場合', '必須項目が未入力の場合、こちらではご予約いただけません。直接お店にご連絡ください。任意の項目は空欄でかまいません。'],
        ...(o.ga ? [['アクセス解析', 'このページは Google アナリティクスで訪問数を確認しています。お名前・電話番号・メール・予約内容は送信しません。']] : []),
      ],
      powered: '予約ページ提供：掌燈',
      paused: '現在オンライン予約を停止しています。直接お店にご連絡ください。', noDays: '現在予約できる日付がありません。',
      partyNote: (n) => 'オンライン予約は1組 ' + n + ' 名様までです。それ以上の人数や貸切は直接お店にご連絡ください。',
      address: '住所', tel: '電話', minSpend: '最低消費', minAmount: (amt) => 'お一人様 ' + amt + ' 元',
      prevMonth: '前の月', nextMonth: '次の月', monthTitle: (y, m) => y + '年' + m + '月',
      week: ['日', '月', '火', '水', '木', '金', '土'],
      window: (n) => 'ご予約は' + (n === 7 ? '1週間' : n + '日') + '先まで',
      closed: '定休日', full: '満席', today: '（今日）', pickDate: '日付を選んでください',
      dsel: (d) => (d.getMonth() + 1) + '月' + d.getDate() + '日（' + D.ja.week[d.getDay()] + '）',
      dateLabel: (d) => (d.getMonth() + 1) + '/' + d.getDate() + '（' + D.ja.week[d.getDay()] + '）',
      noSlots: 'この日は予約できる時間がありません',
      altTitle: 'この日は姉妹店にまだお席があります', altPaused: '姉妹店はオンラインで予約できます', altGo: (n) => n + 'を予約する',
      dayFull: 'この日は満席です。別の日を選ぶか、お電話ください。',
      dayLeft: (n) => 'この日は残り ' + n + ' 席です。人数を調整するか、別の日をお選びください。',
      largeFull: (n) => 'この日は ' + n + ' 名様以上のご予約が満席です。別の日を選ぶか、お電話ください。',
      fewLeft: (n) => 'この日は残り ' + n + ' 席です。',
      needDateTime: '先に日付と時間を選んでください', needTime: '先に時間を選んでください', needTitle: '敬称を選んでください',
      captchaNeed: '上の「ロボットではありません」の確認を済ませてから、予約を確定してください。', captchaOff: 'このお店のオンライン予約はまだ準備中です。お店に直接ご連絡ください。',
      booked: 'ご予約が完了しました ✓', guests: (n) => n + ' 名様',
      hold: 'お席はご予約時間から15分間お取り置きいたします。15分を過ぎてもご来店がない場合は自動的にキャンセルとなります。あらかじめご了承ください。',
      holdN: (n) => 'お席はご予約時間から' + n + '分間お取り置きいたします。遅れる場合はお電話でお知らせください。' + n + '分を過ぎてもご来店がない場合は、店舗よりご確認のうえ、お席を他のお客様にご案内することがあります。',
      holdCall: '時間どおりにお越しください。遅れる場合はお電話でお知らせください。',
      holdNNoTel: (n) => 'お席はご予約時間から' + n + '分間お取り置きいたします。過ぎてもご来店がない場合は、店舗からご連絡し、お席を他のお客様にご案内することがあります。',
      holdCallNoTel: '時間どおりにお越しください。',
      telIs: (p) => 'お電話：' + p + '。',
      dayFullNoTel: 'この日は満席です。別の日をお選びください。',
      largeFullNoTel: (n) => 'この日は ' + n + ' 名様以上のご予約が満席です。別の日をお選びください。',
      slotFull: '満席',
      lateNight: (md) => md + ' 深夜',
      afterMidnight: (d) => '深夜 0 時以降・' + (d.getMonth() + 1) + '/' + d.getDate() + '（' + D.ja.week[d.getDay()] + '）',
      dayJustFull: 'たった今、この日の最後のお席が埋まりました。別の日を選ぶか、お電話ください。', dayJustFullNoTel: 'たった今、この日の最後のお席が埋まりました。別の日をお選びください。',
      todayPaused: (p) => '本日分のオンライン予約は受け付けておりません。本日ご来店の場合は' + (p ? ' ' + p + ' までお電話ください。' : 'お店に直接ご連絡ください。'),
      todayClosed: (t, p) => '本日分のオンライン予約は ' + t + ' に締め切りました。本日ご来店の場合は' + (p ? ' ' + p + ' までお電話ください。' : 'お店に直接ご連絡ください。'),
      mailing: '確認メールを送信中…',
      mailSent: (e) => '確認メールを ' + e + ' に送信しました（届かない場合は迷惑メールフォルダをご確認ください）。',
      mailSoon: (e) => '確認メールを ' + e + ' に送信中です。数分以内に届きます（届かない場合は迷惑メールフォルダをご確認ください）。',
      mailLate: '確認メールの送信が遅れていますが、ご予約は完了しています。この画面を保存してください。',
      manageHint: (url) => '日時・人数の変更やキャンセルは、確認メールのリンクまたは<a href="' + url + '">こちら</a>から（人数変更はお店の確認が必要です）。',
      status: { confirmed: '予約確定', cancelled: 'キャンセル済み', arrived: 'ご来店済み', no_show: '未来店' }, statusLabel: '状態：',
      pending: (n) => n + ' 名様への変更を申請中です。お店の確認後、メールでお知らせします。',
      approved: (n) => 'お店が確認しました。' + n + ' 名様に変更されました。',
      rejected: (req, n) => req + ' 名様への変更はお受けできませんでした。' + n + ' 名様のままです。',
      moveTitle: '日時の変更', moveBtn: '日付・時間を変更', moveNote: '新しい時間を選ぶとすぐに変更されます。お店の確認は不要です。', movePick: '新しい日付と時間を選んでください', moveTo: (w) => w + ' に変更する', moveKeep: '変更しない',
      moveNow: '現在', moved: '変更しました ✓ 新しい日時をメールでお知らせします。', moveWas: (w) => '変更前：' + w, moveNone: '現在、満席です。日時の変更はお電話ください。', moveNoneNoTel: '現在、満席です。日時の変更はお店に直接ご連絡ください。',
      moveChanged: 'お店が予約内容を変更しました。最新の内容をご確認のうえ、必要であればもう一度お選びください。', moveRetry: '通信が不安定で、送信できたか確認できませんでした。もう一度押してください。二重に変更されることはありません。', rebook: 'もう一度予約する',
      noticeNote: (m) => D.ja.dur(m) + '前までに予約', dur: (m) => (m < 60 ? m + '分' : m % 1440 === 0 ? m / 1440 + '日' : m / 60 + '時間'),
      changeParty: '人数の変更', changeNote: (n) => '人数の変更はお店の確認が必要です。確認までは ' + n + ' 名様でお席をお取りしています。',
      sendChange: '変更を申請する', editChange: '申請を修正する', withdrawn: '変更申請を取り消しました。', changedReload: 'お店が予約内容を変更しました。最新の内容をご確認のうえ、キャンセルする場合はもう一度押してください。', withdrawBtn: (n) => '申請を取り消す（' + n + ' 名様のまま）',
      cancelBtn: 'この予約をキャンセル', cancelling: 'キャンセル中…', cancelConfirm: 'この予約をキャンセルしますか？', cancelAsk: (w) => w + ' のご予約をキャンセルしますか？元に戻せません。', cancelKeep: 'キャンセルしない', cancelYes: 'キャンセルする', cancelled: 'キャンセルしました。',
      passed: 'ご予約の時間を過ぎています。キャンセルや変更はお電話でご連絡ください。', passedNoTel: 'ご予約の時間を過ぎています。キャンセルや変更はお店に直接ご連絡ください。',
      badLink: 'リンクが不完全です。確認メールからもう一度開いてください。', notFound: 'ご予約が見つかりません。確認メールからもう一度開いてください。',
      netErr: '接続に失敗しました。しばらくしてからもう一度お試しください。',
      arrivalChanged: 'ご来店日が変わりました。日付をご確認の上、時間を選び直してください。',
      checkMail: '予約結果を確認できません。確認メールをご覧いただくか、お店にご連絡ください。',
      partyChanged: '申請は変更または処理済みのため、取り消されませんでした。最新の内容をご確認ください。',
      withdrawUnavailable: '取り消しを確認できません。ページを更新するか、お店にご連絡ください。',
      netRetry: '通信が不安定で、送信できたか確認できませんでした。もう一度「予約を確定」を押して確認してください。二重予約にはなりません。',
      notFoundTitle: '予約ページが見つかりません', notFoundBody: 'URL が途中で切れているか、店舗が URL を変更した可能性があります。URL をご確認いただくか、店舗へ直接ご連絡ください。',
      goBack: '前のページへ戻る', retry: '再読み込み',
    },
  };
  // 資料庫回來的錯誤（中文）→ 英文／日文（對不到就附原文）
  const ERR = [
    [/這天的訂位已滿/, { en: 'This day is fully booked. Please choose another day or call us.', ja: 'この日は満席です。別の日を選ぶか、お電話ください。' }],
    [/時段已經訂滿/, { en: 'This time is fully booked. Please choose another time or call us.', ja: 'この時間は満席です。別の時間を選ぶか、お電話ください。' }],
    [/這天只剩 (\d+) 位/, { en: (m) => 'Only ' + m[1] + ' seats left on this day. Please adjust the party size or choose another day.', ja: (m) => 'この日は残り ' + m[1] + ' 席です。人数を調整するか、別の日をお選びください。' }],
    [/(\d+) 位以上的訂位已滿/, { en: (m) => 'Reservations for ' + m[1] + ' or more guests are full on this day.', ja: (m) => 'この日は ' + m[1] + ' 名様以上のご予約が満席です。' }],
    [/電話有未到紀錄/, { en: 'Online reservations are unavailable for this phone number. Please call us.', ja: 'この電話番号ではオンライン予約できません。お電話ください。' }],
    [/正確的電話/, { en: 'Please enter a valid phone number.', ja: '正しい電話番号を入力してください。' }],
    [/正確的 Email/, { en: 'Please enter a valid email address.', ja: '正しいメールアドレスを入力してください。' }],
    [/請填寫姓名/, { en: 'Please enter your name (up to 40 characters).', ja: 'お名前を入力してください（40文字以内）。' }],
    [/備註請在/, { en: 'Notes must be 200 characters or fewer.', ja: '備考は200文字以内でご入力ください。' }],
    [/這個時段已經有你的訂位/, { en: 'You already have a reservation at this time. To change the party size, use the link in your confirmation email or contact us.', ja: 'この時間にはすでにご予約があります。人数の変更は確認メールのリンクから、またはお店に直接ご連絡ください。' }],
    [/已有 2 筆訂位/, { en: 'This phone or email already has 2 reservations. Please cancel one first or call us.', ja: 'この電話番号またはメールですでに2件のご予約があります。先にキャンセルするか、お電話ください。' }],
    [/時段不開放|請選擇日期與時段/, { en: 'This time is not available. Please choose another.', ja: 'この時間は予約できません。別の時間をお選びください。' }],
    [/今天不再收線上訂位/, { en: 'We are not taking online bookings for today. Please contact us directly.', ja: '本日分のオンライン予約は受け付けておりません。お店に直接ご連絡ください。' }], // ops 0364
    // ops 0365：至少幾小時前、客人自己改時間
    [/時段要提早 ([\d.]+) (分鐘|小時|天)訂/, { en: (m) => 'This time must be booked at least ' + m[1] + ' ' + { 分鐘: 'minute', 小時: 'hour', 天: 'day' }[m[2]] + (m[1] === '1' ? '' : 's') + ' ahead. Please choose another time or call us.',
      ja: (m) => 'この時間は' + m[1] + { 分鐘: '分', 小時: '時間', 天: '日' }[m[2]] + '前までのご予約が必要です。別の時間を選ぶか、お電話ください。' }],
    [/訂位時間已經過了/, { en: D.en.passedNoTel, ja: D.ja.passedNoTel }],  // ops 0369
    [/時段已經過了/, { en: 'This time has already passed. Please choose another time or call us.', ja: 'この時間はすでに過ぎています。別の時間を選ぶか、お電話ください。' }],
    [/不能改時間/, { en: 'This booking can no longer be changed (it may be cancelled, or the time has passed).', ja: 'このご予約の日時は変更できません（キャンセル済み、または時間が過ぎています）。' }],
    [/改過很多次/, { en: 'This booking has been changed several times already. Please contact us directly.', ja: 'すでに何度も変更されています。お店に直接ご連絡ください。' }],
    [/這組人數比較多/, { en: 'For larger groups, please contact us directly to change the time.', ja: '人数の多いご予約の日時変更は、お店に直接ご連絡ください。' }],
    [/另一筆訂位/, { en: 'You already have another booking at this time. Please choose another time.', ja: 'この時間には別のご予約があります。別の時間をお選びください。' }],
    [/以後不接受當天訂位/, { en: 'Same-day online reservations are closed. Please call us.', ja: '本日分のオンライン予約は締め切りました。お電話ください。' }],
    [/只能訂 (\d+) 天內/, { en: (m) => 'Reservations can be made up to ' + m[1] + ' days ahead.', ja: (m) => 'ご予約は ' + m[1] + ' 日先まで可能です。' }],
    [/一組最多 (\d+) 位/, { en: (m) => 'Online reservations are for up to ' + m[1] + ' guests. Please call us for larger groups.', ja: (m) => 'オンライン予約は1組 ' + m[1] + ' 名様までです。それ以上はお電話ください。' }],
    [/這天不開放線上訂位/, { en: 'Online reservations are not available on this day.', ja: 'この日はオンライン予約を受け付けていません。' }],
    [/暫停線上訂位/, { en: D.en.paused, ja: D.ja.paused }],
    [/訂位的人很多/, { en: 'We are busy right now. Please try again shortly or call us.', ja: 'ただいま混み合っています。しばらくしてからお試しいただくか、お電話ください。' }],
    [/找不到可以取消的訂位/, { en: 'This reservation can no longer be cancelled (already cancelled or past).', ja: 'このご予約はキャンセルできません（キャンセル済みまたは過去の日付）。' }],
    [/不能更改/, { en: 'This reservation can no longer be changed.', ja: 'このご予約は変更できません。' }],
    [/更改次數太多/, { en: 'Too many change requests. Please call us.', ja: '変更の申請回数が上限に達しました。お電話ください。' }],
    [/人數請選|人數和目前一樣/, { en: 'Please choose a different number of guests (1–30).', ja: '別の人数（1〜30名）をお選びください。' }],
    [/頁面的資料過期了|已經取消或處理過了/, { en: 'This page is out of date. Please refresh and book again.', ja: 'ページの情報が古くなっています。再読み込みして、もう一度ご予約ください。' }],
    [/連線失敗/, { en: D.en.netErr, ja: D.ja.netErr }],
    [/找不到這家店的訂位頁/, { en: D.en.notFoundBody, ja: D.ja.notFoundBody }],
  ];
  window.YCI = {
    lang, langs: LANGS,
    t(key, ...a) { const v = D[lang][key] ?? D.zh[key]; return typeof v === 'function' ? v(...a) : v; },
    err(msg) {
      if (lang === 'zh' || !msg) return msg;
      for (const [re, tr] of ERR) {
        const m = String(msg).match(re);
        if (m) { const v = tr[lang]; return typeof v === 'function' ? v(m) : v; }
      }
      return (lang === 'ja' ? 'エラー：' : 'Error: ') + msg;
    },
    set(l) {
      try { localStorage.setItem('yc_lang', l); } catch (_) {}
      const u = new URL(location.href); u.searchParams.set('lang', l);
      // 各店專屬網址有英文靜態頁 book/<店>/en/（2026-11-10）：切換語言時連網址一起換
      const slug = document.documentElement.dataset.slug;
      if (slug) u.pathname = new URL(slug + '/' + (l === 'en' ? 'en/' : ''), document.baseURI).pathname;
      location.replace(u.toString());
    },
    // 顯示姓名：資料庫存「王 先生／小姐」；英文顯示 Mr./Ms. 王、日文顯示 王 様
    name(n) {
      const m = String(n || '').match(/^(.*?)\s*(先生|小姐)$/);
      if (!m || lang === 'zh') return n;
      return lang === 'en' ? (m[2] === '先生' ? 'Mr. ' : 'Ms. ') + m[1] : m[1] + ' 様';
    },
    // 語言切換列（放在頁面最上方）
    switcher() {
      const names = { zh: '中文', en: 'English', ja: '日本語' };
      return '<nav class="langs" aria-label="Language">' + LANGS.map(l =>
        '<button type="button" data-lang="' + l + '"' + (l === lang ? ' class="on" aria-current="true"' : '') + '>' + names[l] + '</button>').join('') + '</nav>';
    },
    // 店家只開放部分語言（訂位頁資料 langs，0135）：切換列只留那幾個（只剩一個就不顯示）；
    // 客人目前的語言不在裡面就改用中文（不重新整理）。有換語言回傳 true。
    restrict(allowed) {
      const ok = Array.isArray(allowed) ? LANGS.filter((l) => allowed.includes(l)) : LANGS;
      if (!ok.length) return false;
      let changed = false;
      if (!ok.includes(lang)) {
        lang = ok.includes('zh') ? 'zh' : ok[0]; this.lang = lang; changed = true;
        if (window.YC) YC.week = D[lang].week;
        this.apply();
      }
      const nav = document.querySelector('nav.langs');
      if (nav) {
        nav.hidden = ok.length < 2;
        nav.querySelectorAll('button[data-lang]').forEach((b) => {
          b.hidden = !ok.includes(b.dataset.lang);
          const on = b.dataset.lang === lang; b.classList.toggle('on', on);
          if (on) b.setAttribute('aria-current', 'true'); else b.removeAttribute('aria-current');
        });
      }
      return changed;
    },
    mountSwitcher() {
      const box = document.createElement('div');
      box.innerHTML = this.switcher();
      const nav = box.firstChild;
      nav.onclick = (e) => { const b = e.target.closest('button[data-lang]'); if (b && b.dataset.lang !== lang) YCI.set(b.dataset.lang); };
      document.body.prepend(nav);
    },
    // 有 data-i18n 的元素換成目前語言
    apply(root) {
      document.documentElement.lang = this.t('htmlLang');
      (root || document).querySelectorAll('[data-i18n]').forEach(el => { el.textContent = this.t(el.dataset.i18n); });
      (root || document).querySelectorAll('[data-i18n-ph]').forEach(el => { el.placeholder = this.t(el.dataset.i18nPh); });
      (root || document).querySelectorAll('[data-i18n-aria]').forEach(el => { el.setAttribute('aria-label', this.t(el.dataset.i18nAria)); });
    },
  };
  // 日期格式、星期照語言
  if (window.YC) {
    YC.week = D[lang].week;
    YC.dateLabel = (iso) => D[lang].dateLabel(new Date(iso + 'T00:00:00'));
  }
})();
