import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/polling.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../later.dart' as later;
import '../theme.dart';
import '../widgets/common.dart';
import 'change_requests_screen.dart';
import 'attendance_manage_screen.dart';
import 'payables_screen.dart';
import 'platform_wishes_screen.dart';
import 'payroll_screen.dart';
import 'cloud_links_screen.dart';
import 'store_docs_screen.dart';
import 'store_owner_screen.dart';
import 'open_api_screen.dart';
import 'handover_screen.dart';
import 'reservations_screen.dart';

/// 標題列的小鈴鐺（老闆 2026-10-12）：新訂位、取消訂位、新交接、新提醒、班表修改時顯示紅色數字。
/// （App 有新版本不再提醒：打開時自己換成新版，老闆 2026-12-16）
/// 打開 App、回到 App、之後每 2 分鐘檢查一次。自己做的事不提醒自己。
class NotificationBell extends StatefulWidget {
  const NotificationBell({super.key, required this.membership, this.onOpenSchedule, this.labeled = false});
  final Membership membership;
  /// 公版：圖示下面加「通知」兩個字（修改清單 #31）
  final bool labeled;
  final VoidCallback? onOpenSchedule; // 點班表通知 → 切到班表分頁
  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> with WidgetsBindingObserver {
  final _feed = StampedLoad<NotificationFeed>();
  Timer? _timer;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(minutes: 2), (_) => _refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final repo = AppScope.of(context).repo, store = widget.membership.storeId;
    var changed = false;
    try {
      changed = await _feed.refresh(() => repo.notificationStamp(store), () => repo.notifications(store));
    } catch (_) {
      // 沒網路時保留上一次的數字
    }
    if (!mounted || !changed) return;
    // 收尾清單 #1：讀到比上次新的訂位通知（新訂位、取消、改人數）→ 訂位頁馬上重讀
    final newest = _feed.value!.items.where((n) => n.kind == 'reservation').fold<int?>(null, (a, n) => a == null || n.id > a ? n.id : a);
    if (newest != null && _lastReservationId != null && newest > _lastReservationId!) reservationsChanged.value++;
    if (newest != null) _lastReservationId = newest;
    setState(() {});
  }

  int? _lastReservationId;

  Future<void> _open() async {
    final action = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => later.notificationsScreen(membership: widget.membership),
    ));
    if (action == 'schedule') widget.onOpenSchedule?.call();
    if (action != null && (action == 'owner' || action.startsWith('ledger')) && mounted) AppScope.of(context).tabRequest.value = 'push:$action';
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final n = _feed.value?.unreadCount ?? 0;
    // 公版：數字用朱紅，跟旁邊「交接」一樣（老闆 2026-12-23「鈴鐺的提醒通知改成紅色的」；12/17 原本用中性色），圖示一律線條。兩家店照舊
    final icon = CountBadge(n, child: Icon(n > 0 && !AppConfig.selfSignup ? Icons.notifications : Icons.notifications_outlined));
    if (widget.labeled) {
      return LabeledIconButton(icon: icon, label: '通知', onPressed: _open, semanticLabel: n > 0 ? '通知，$n 則未讀' : '通知');
    }
    return IconButton(tooltip: '通知', onPressed: _open, icon: icon);
  }
}

/// 通知清單：依時間排列；打開即全部標為已讀（未讀的這次仍標示）。
/// 老闆 2026-12-11 中午：改回「點進來就算已讀」（ZG-03 的逐則已讀拿掉）
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late Future<NotificationFeed> _future;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _future = _load();
    }
  }

  Future<NotificationFeed> _load() async {
    final repo = AppScope.of(context).repo;
    final f = await repo.notifications(widget.membership.storeId);
    // 訂位通知照訂位現在的狀態改寫（核准、婉拒、取消了；實測 1210 #7）；讀不到照原本的字
    final days = [for (final n in f.items) if (n.kind == 'reservation' && n.refId != null && n.refMonth != null) n.refMonth!];
    var resv = <String, Reservation>{};
    if (days.isNotEmpty) {
      days.sort();
      try {
        final list = await repo.reservations(widget.membership.storeId, days.first, days.last);
        resv = {for (final r in list) r.id: r};
      } catch (_) {}
    }
    // 提醒通知照提醒現在的樣子改寫：刪掉的寫已刪除、改過名的寫新名字（GPT63D-15：刪掉了還像新任務，點開是空的）；讀不到照原本的字
    Map<String, String>? reminders;
    if (f.items.any((n) => n.kind == 'reminder' && n.refId != null)) {
      try {
        final b = await repo.handoverBoard(widget.membership.storeId);
        reminders = {for (final r in b.reminders) r.id: r.title};
      } catch (_) {}
    }
    // 第一次打開時是未讀的，這次一直標著（重讀之後資料庫已經記成看過，不能拿新的來判斷）；點過的拿掉
    _unread ??= {for (final n in f.items) if (f.isUnread(n)) n.id};
    // 看過就標已讀；失敗（例如沒網路）不影響顯示
    repo.markNotificationsSeen(widget.membership.storeId).catchError((_) {});
    if (mounted) setState(() {
      _resv = resv;
      _reminders = reminders;
    });
    return f;
  }

  var _resv = <String, Reservation>{};
  Map<String, String>? _reminders; // 提醒 id → 現在的名字（null＝沒讀到，照原本的字）
  String? _body(AppNotification n) {
    if (n.kind == 'reservation' && n.refId != null) return reservationNoticeBody(n.title, n.body, _resv[n.refId], requestSeq: n.partyRequestSeq);
    if (n.kind == 'reminder' && n.refId != null && _reminders != null) return reminderNoticeBody(n.body, _reminders![n.refId]);
    return n.body;
  }

  /// 點過的通知：馬上當成已讀（紅點、粗體拿掉），回來時重讀清單、訂位頁也重讀
  /// （兩份實測 12/9：從通知點進訂位、同意改人數後返回，清單還寫待確認、紅點還在）
  final _opened = <int>{};
  Set<int>? _unread;
  bool _isUnread(AppNotification n) => (_unread?.contains(n.id) ?? false) && !_opened.contains(n.id);

  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _tap(AppNotification n) async {
    setState(() => _opened.add(n.id));
    await _go(n);
    if (!mounted) return;
    if (n.kind == 'reservation') reservationsChanged.value++;
    _reload();
  }

  Future<void> _go(AppNotification n) async {
    switch (n.kind) {
      case 'handover':
      case 'reminder':
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => HandoverScreen(membership: widget.membership, initialTab: n.kind == 'reminder' ? 1 : 0),
        ));
      case 'schedule':
        Navigator.of(context).pop('schedule');
      case 'vendor_check':
        // 核對過的月結廠商進貨金額變了（ops 0342）：到帳務那個月重新打勾
        Navigator.of(context).pop(n.refMonth == null ? 'ledger' : 'ledger:${DateFormat('yyyy-MM-dd').format(n.refMonth!)}');
      case 'reservation':
        // 改人數申請（0056）：直接打開那一天的訂位
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ReservationsScreen(membership: widget.membership, initialDay: n.refMonth),
        ));
      case 'change_request':
        // 功能許願（0069）：修改好了、等核准、退回、已上線
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChangeRequestsScreen(membership: widget.membership),
        ));
      case 'document':
        // 文件到期提醒（ops 0176）：打開資料庫（最上面「快到期」）
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => StoreDocsScreen(membership: widget.membership),
        ));
      case 'cloud':
        // 雲端備份連續失敗（ops 0225）：打開信箱與雲端
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CloudLinksScreen(membership: widget.membership),
        ));
      case 'payables':
        // 待匯款快到期（ops 0224）：打開待匯款（一打開就是上個月的帳）
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PayablesScreen(membership: widget.membership),
        ));
      case 'payslip':
        // 薪資單發布了（ops 0367）：打開我的薪資單
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MyPayslipsScreen(membership: widget.membership)));
      case 'attendance':
        // 補登、加班等你核准（ops 0367）：打開出勤管理那一頁
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AttendanceInboxScreen(membership: widget.membership, overtime: n.title.startsWith('加班'))));
      case 'account':
        // 店的帳號（ops 0372）：金鑰快到期 → 開放平台；加老闆、移交有人回覆 → 老闆與移交；
        // 店長看到的是別人邀他接手：回主畫面再問一次（按過「晚點再說」也問）
        final m = widget.membership;
        if (m.role != Role.owner) {
          Navigator.of(context).pop('owner');
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (c) => n.title.startsWith('開放平台')
                ? OpenApiScreen(membership: m, client: AppScope.of(c).openApiFor(m))
                : StoreOwnerScreen(membership: m)));
      case 'platform_wish':
        // 需求單（ops 0267，公版）：平台回覆了，打開那一張
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PlatformWishesScreen(membership: widget.membership, openId: n.refId)));
    }
  }

  static IconData _icon(String kind) => switch (kind) {
        'handover' => Icons.edit_note,
        'reminder' => Icons.alarm,
        'schedule' => Icons.calendar_month_outlined,
        'reservation' => Icons.event_seat_outlined,
        'change_request' => Icons.auto_awesome,
        'platform_wish' => Icons.assignment_outlined,
        'document' => Icons.event_note_outlined,
        'payables' => Icons.payments_outlined,
        'payslip' => Icons.request_quote_outlined,
        'attendance' => Icons.fact_check_outlined,
        'vendor_check' => Icons.fact_check_outlined,
        'cloud' => Icons.cloud_off_outlined,
        'account' => Icons.manage_accounts_outlined,
        _ => Icons.notifications_outlined,
      };

  static String _when(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '剛剛';
    if (d.inMinutes < 60) return '${d.inMinutes} 分鐘前';
    if (d.inHours < 24) return '${d.inHours} 小時前';
    return DateFormat('M/d HH:mm').format(t);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('通知')),
        body: FutureBuilder<NotificationFeed>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorView(message: friendlyError(snap.error!), onRetry: () => _reload());
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final f = snap.data!;
            return RefreshIndicator(
              onRefresh: () async => _reload(),
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                if (f.items.isEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: 64),
                    child: Text('最近 30 天沒有新通知', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                  ),
                if (f.items.isNotEmpty)
                  SectionCard(
                    padding: EdgeInsets.zero,
                    // 點一下的水波紋要畫在卡片上，不然被卡片的底色蓋住
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(children: [
                      for (final n in f.items)
                        ListTile(
                          leading: Icon(_icon(n.kind), color: _isUnread(n) ? AppColors.primary : AppColors.muted),
                          title: Text(
                            // 「客人改時間」標題已經有客人、「加班等你核准」內文開頭就是他，不用再寫一次；
                            // 「薪資單可以看了」後面接名字會像是那個人的薪資單
                            n.actorName.isEmpty ||
                                    n.kind == 'payslip' ||
                                    n.title.contains(n.actorName) ||
                                    (_body(n) ?? '').startsWith(n.actorName)
                                ? n.title
                                : '${n.title}・${n.actorName}',
                            style: TextStyle(fontWeight: _isUnread(n) ? FontWeight.w700 : FontWeight.w400),
                          ),
                          subtitle: Text(
                            [if ((_body(n) ?? '').isNotEmpty) _body(n)!, _when(n.createdAt)].join('\n'),
                            maxLines: n.kind == 'vendor_check' ? 8 : 3, // 哪幾家、從多少變多少要看得完
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: AppType.small),
                          ),
                          trailing: _isUnread(n)
                              ? Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(color: AppColors.bad, shape: BoxShape.circle))
                              : null,
                          onTap: () => _tap(n),
                        ),
                    ]),
                    ),
                  ),
                const SizedBox(height: 12),
                // 店裡的公用帳號（平板）收不到薪資單、待匯款那些，不寫（GPT 驗收 2026-12-28）
                InfoLine(
                  icon: null,
                  text:
                      '${posStoreOf(context) ? '' : '訂位、'}交接、提醒、班表${AppScope.of(context).kiosk != null ? '' : '、薪資單、補登加班、文件到期、待匯款'}會通知',
                  detail: AppScope.of(context).kiosk != null
                      ? '這台自己做的不會通知。打開這一頁就算看過了。'
                      : '自己做的不會通知自己。待匯款只通知老闆。打開這一頁就算看過了。',
                ),
              ]),
            );
          },
        ),
      );
}
