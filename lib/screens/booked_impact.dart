import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/booked_impact.dart';
import '../data/booking_assist.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_hours.dart' show dayRunsText;
import '../services/clock.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';

export '../data/booked_impact.dart';

/// 店家的改動讓已經訂好的客人落空（改公休、縮短營業時間、刪時段、包場；2026-12-23 測試報告 B-14、B-22）：
/// 列出是哪幾組，選「全部取消、通知客人」或「訂位留著」。
class BookedChoice {
  const BookedChoice([this.cancel = const [], this.note, this.asked = const {}]);

  /// 要取消的（空的＝訂位都留著）
  final List<Reservation> cancel;

  /// 想跟客人說的話（寫進信裡）
  final String? note;

  /// 問的時候列出來的是哪幾組；null＝那時候讀不到訂位
  final Set<String>? asked;
}

/// 改之前、之後的規則比一比，有客人會落空才問。回 null＝店家按了「回去」，不要存。
/// 讀不到訂位時講清楚再讓他決定（不能默默當成沒有；GPT CR-BK-32）。
/// [was]＝剛剛已經問過的（存的時候別台又改了設定，要再算一次）：會落空的還是那幾組就照剛剛選的，名單變了再問一次（Codex P1）
Future<BookedChoice?> askBookedImpact(BuildContext context, Repository repo, String storeId,
    {required OpenPlan before, required OpenPlan after, required String what, BookedChoice? was}) async {
  final today = bizToday();
  final List<Reservation> hit;
  final bool dayOff;
  try {
    final to = today.add(const Duration(days: 366));
    final r = await Future.wait<dynamic>([repo.reservations(storeId, today, to), repo.specialDays(storeId, today, to)]);
    final special = r[1] as List<ReservationSpecialDay>;
    hit = bookedImpact(r[0] as List<Reservation>, before: before, after: after, special: special, taipeiWallNow: taipeiNow());
    dayOff = hit.any((x) => after.closed.contains(x.date.weekday) && !special.any((d) => sameDay(d.day, x.date)));
  } catch (_) {
    if (was != null && was.asked == null) return was;
    if (!context.mounted) return null;
    return await askUnknownBookings(context, what: what) ? const BookedChoice([], null, null) : null;
  }
  if (hit.isEmpty) return const BookedChoice();
  final ids = {for (final r in hit) r.id};
  if (was?.asked case final a? when a.length == ids.length && a.containsAll(ids)) return was;
  if (!context.mounted) return null;
  final c = await askBooked(context, hit, what: was == null ? what : '剛剛別台也改了設定，會影響的客人不一樣了。$what', dayOff: dayOff);
  return c == null ? null : BookedChoice(c.cancel, c.note, ids);
}

/// 這幾天要設成不開放：那幾天已經訂好的全部都算。[why]＝「不開放訂位」「公休」。
/// 只關幾個時段的（第 6 批 B-26）：[text]＝整句話，[only]＝哪幾筆才算，[dayOff]＝有沒有整天不開放的
Future<BookedChoice?> askBookedDays(BuildContext context, Repository repo, String storeId, List<DateTime> days,
    {String why = '不開放訂位', String? text, bool Function(Reservation)? only, bool dayOff = true}) async {
  String what() => text ?? '${dayRunsText(days)}$why';
  final List<Reservation> hit;
  try {
    final r = await Future.wait([for (final d in days) repo.reservations(storeId, d, d)]);
    hit = [for (final x in comingBookings(r.expand((x) => x), taipeiNow())) if (only == null || only(x)) x];
  } catch (_) {
    if (!context.mounted) return null;
    return await askUnknownBookings(context, what: what()) ? const BookedChoice() : null;
  }
  if (hit.isEmpty) return const BookedChoice();
  if (!context.mounted) return null;
  return askBooked(context, hit, what: what(), dayOff: dayOff);
}

/// 套用 AI 建議的訂位設定（小燈、兩家店「用講的改」）：要設成不開放的那幾天已經有客人訂了，先問怎麼處理。
/// 回 false＝按了「回去」，沒有套用
Future<bool> applyBookingChanges(BuildContext context, Repository repo, String storeId, String request, List<AssistChange> changes) async {
  final days = [for (final c in changes) if (c.closesDay case final d?) d]..sort();
  final booked = days.isEmpty ? const BookedChoice() : await askBookedDays(context, repo, storeId, days);
  if (booked == null) return false;
  await repo.applyBookingAssist(storeId, request, changes);
  if (booked.cancel.isNotEmpty && context.mounted) await cancelBooked(context, repo, storeId, booked, saved: '改好了');
  return true;
}

/// 讀不到有沒有客人已經訂了
Future<bool> askUnknownBookings(BuildContext context, {required String what}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('booked-unknown'),
        title: const Text('讀不到訂位'),
        content: Text('現在連不上，不知道有沒有客人已經訂了。$what之後，已經訂的不會自動取消，要自己通知客人。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('booked-unknown-go'), onPressed: () => Navigator.pop(c, true), child: const Text('還是要存')),
        ],
      ),
    ) ??
    false;

/// 有清單的視窗在手機上寬一點，電話才放得下一行
const _listInset = EdgeInsets.symmetric(horizontal: 24, vertical: 24);

/// 一串訂位：同一天的放在一起，一組一列，右邊打電話。[why]＝為什麼列出來（沒帶的話，沒留 Email 的會寫）；
/// 有給 [onPick]＝左邊可以勾，沒勾的放 [off]
class BookedList extends StatelessWidget {
  const BookedList(this.list, {super.key, this.why = const {}, this.off = const {}, this.onPick});
  final List<Reservation> list;
  final Map<String, String> why;
  final Set<String> off;
  final void Function(String id)? onPick;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, r) in list.indexed) ...[
        if (i == 0 || !sameDay(list[i - 1].date, r.date))
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 4 : 12),
            child: Text(DateFormat('M/d（E）', 'zh_TW').format(r.date), style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: tabular)),
          ),
        Row(key: Key('booked-${r.id}'), children: [
          Expanded(
            child: _row(
              r,
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r.time}　${r.name}・${r.party} 位'.replaceAll(' ', '\u00a0'), style: const TextStyle(fontFeatures: tabular)), // 稱呼不要拆成兩行
                Text(
                    [
                      if (afterMidnightTag(r.date, r.time) case final t?) t,
                      if (why[r.id] case final w?) w else if ((r.email ?? '').isEmpty) '沒有 Email',
                      r.phone.trim().isEmpty ? '沒留電話' : phoneLabel(r.phone),
                    ].join('・'),
                    style: muted),
              ]),
            ),
          ),
          if (r.phone.trim().isNotEmpty)
            IconButton(
              tooltip: '打電話給 ${r.name}',
              icon: Icon(Icons.call_outlined, color: AppColors.primary),
              onPressed: () => openExternal(phoneTelUrl(r.phone)),
            ),
        ]),
      ],
    ]);
  }

  Widget _row(Reservation r, Widget text) {
    final padded = Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: text);
    if (onPick == null) return padded;
    return _TickRow(key: Key('booked-pick-${r.id}'), value: !off.contains(r.id), onTap: () => onPick!(r.id), child: padded);
  }
}

/// 一列勾選：整列都按得到，勾勾靠左對齊（CheckboxListTile 會往內縮、字變大，手機上一行放不下）
class _TickRow extends StatelessWidget {
  const _TickRow({super.key, required this.value, required this.onTap, required this.child});
  final bool value;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: onTap,
          child: Row(children: [
            Checkbox(
              value: value,
              onChanged: (_) => onTap(),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const SizedBox(width: 8),
            Expanded(child: child),
          ]),
        ),
      );
}

/// 列出會落空的訂位，選怎麼處理。[what]＝店家正在做的事（例：「週一改成公休」）；
/// [dayOff]＝有整天不開放的（那天早上小鈴鐺會提醒，只是拿掉時段的不會）
Future<BookedChoice?> askBooked(BuildContext context, List<Reservation> hit, {required String what, required bool dayOff}) =>
    showDialog<BookedChoice>(context: context, builder: (_) => _BookedDialog(hit: hit, what: what, dayOff: dayOff));

class _BookedDialog extends StatefulWidget {
  const _BookedDialog({required this.hit, required this.what, required this.dayOff});
  final List<Reservation> hit;
  final String what;
  final bool dayOff;
  @override
  State<_BookedDialog> createState() => _BookedDialogState();
}

class _BookedDialogState extends State<_BookedDialog> {
  bool _cancel = false; // 第二步：確定要取消
  final _off = <String>{}; // 沒勾的：這幾組留著（例：包場的那組自己也訂了位）
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.hit.length;
    final hit = [for (final r in widget.hit) if (!_off.contains(r.id)) r];
    final n = hit.length;
    final noMail = hit.where((r) => (r.email ?? '').isEmpty).length;
    final wide = FilledButton.styleFrom(minimumSize: const Size.fromHeight(48));
    if (_cancel) {
      return AlertDialog(
        key: const Key('booked-cancel-step'),
        insetPadding: _listInset,
        title: Text(n == 1 ? '取消這組訂位？' : '取消這 $n 組訂位？'),
        content: _DialogBody(children: [
          Text([
            if (n > noMail) '${noMail == 0 ? '會寄信給客人' : '${n - noMail} 組會收到信'}，寫很抱歉這個時間沒辦法接待，附上重新訂位的連結。',
            if (noMail > 0)
              '${noMail == n ? '客人' : '$noMail 組'}沒有 Email，取消後請'
                  '${hit.any((r) => (r.email ?? '').isEmpty && r.phone.trim().isNotEmpty) ? '打電話' : '用原本聯絡的方式告訴客人'}。',
          ].join('\n')),
          if (n > noMail) ...[
            const SizedBox(height: 12),
            GuestNoteField(_note),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => setState(() => _cancel = false), child: const Text('上一步')),
          FilledButton(
              key: const Key('booked-cancel-go'),
              onPressed: () => Navigator.pop(context, BookedChoice(hit, _note.text.trim().isEmpty ? null : _note.text.trim())),
              child: Text(n == 1 ? '取消訂位' : '取消 $n 組')),
        ],
      );
    }
    return AlertDialog(
      key: const Key('booked-ask'),
      insetPadding: _listInset,
      title: Text('有 $all 組客人已經訂了'),
      content: _DialogBody(children: [
        Text('${widget.what}，這${all == 1 ? '組' : '幾組'}要怎麼處理？'),
        const SizedBox(height: 4),
        BookedList(widget.hit,
            off: _off, onPick: all == 1 ? null : (id) => setState(() => _off.contains(id) ? _off.remove(id) : _off.add(id))),
      ]),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      actions: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Divider(height: 17),
          FilledButton(
              key: const Key('booked-cancel'),
              style: wide,
              onPressed: n == 0 ? null : () => setState(() => _cancel = true),
              child: Text('取消${all == 1 ? '這組' : n == all ? '這 $n 組' : '勾選的 $n 組'}${noMail == n ? '' : '，寄信通知'}')),
          const SizedBox(height: 8),
          OutlinedButton(
              key: const Key('booked-keep'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(context, const BookedChoice()),
              child: Text(all == 1 ? '訂位留著，先存' : '都留著，先存')),
          const SizedBox(height: 4),
          Text(widget.dayOff ? '留著的不會通知客人；不開放的那天早上，小鈴鐺會提醒你打電話。' : '留著的照原本的時間，不會通知客人。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          TextButton(key: const Key('booked-back'), onPressed: () => Navigator.pop(context), child: const Text('回去，先不改')),
        ]),
      ],
    );
  }
}

/// 視窗內容：寬度固定，選項換了視窗不會忽大忽小；太長就捲，右邊看得到捲軸（才知道下面還有）
class _DialogBody extends StatefulWidget {
  const _DialogBody({required this.children});
  final List<Widget> children;
  @override
  State<_DialogBody> createState() => _DialogBodyState();
}

class _DialogBodyState extends State<_DialogBody> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 420,
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: widget.children),
          ),
        ),
      );
}

/// 想跟客人說的話（寫進通知信）
class GuestNoteField extends StatelessWidget {
  const GuestNoteField(this.controller, {super.key});
  final TextEditingController controller;
  @override
  Widget build(BuildContext context) => TextField(
        key: const Key('guest-note'),
        controller: controller,
        maxLength: 200,
        maxLines: 3,
        minLines: 1,
        decoration: const InputDecoration(labelText: '想跟客人說的話（選填）', hintText: '例如：這天臨時公休', counterText: ''),
      );
}

/// 設定存好之後，照剛剛選的取消訂位、寄信；要打電話的列出來。[saved]＝存好的那句話；
/// [partly]＝只存到一半，那句話用錯誤的樣子（下面還有事要做，不能像做完了一樣）
Future<void> cancelBooked(BuildContext context, Repository repo, String storeId, BookedChoice choice, {required String saved, bool partly = false}) async {
  final hit = choice.cancel;
  if (hit.isEmpty) return showMessage(context, saved, top: true);
  final List<StaffCancelRow> rows;
  try {
    rows = await repo.cancelReservations(storeId, hit, notify: true, sorry: true, note: choice.note);
  } catch (e) {
    if (context.mounted) showMessage(context, '$saved。但訂位沒有取消成功（${friendlyError(e)}），請到「訂位」再取消一次', error: true);
    return;
  }
  if (!context.mounted) return;
  final done = rows.where((x) => x.result == 'cancelled').length;
  final mailed = rows.where((x) => x.mail == 'queued').length;
  final why = {for (final x in rows) if (x.mail == 'no_email' || x.mail == 'failed') x.id: x.mail == 'failed' ? '信沒寄出去' : '沒有 Email'};
  final call = [for (final r in hit) if (why.containsKey(r.id)) r];
  final noPhone = call.every((r) => r.phone.trim().isEmpty);
  final moved = {for (final x in rows) if (x.result == 'changed') x.id};
  final changed = [for (final r in hit) if (moved.contains(r.id)) r];
  if (call.isEmpty && changed.isEmpty) {
    return showMessage(context, '$saved，也取消了 $done 組訂位，通知信寄出中', top: true, error: partly);
  }
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('booked-result'),
      insetPadding: _listInset,
      title: Text(call.isEmpty ? '有訂位沒有取消' : '還有 ${call.length} 組要${noPhone ? '自己告訴客人' : '打電話'}'),
      content: _DialogBody(children: [
        Text('$saved，取消了 $done 組訂位${mailed > 0 ? '，$mailed 組的通知信寄出中' : ''}。'),
        if (call.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(noPhone ? '這${call.length == 1 ? '' : '幾'}組沒留電話，請用原本聯絡的方式告訴客人：' : '這${call.length == 1 ? '' : '幾'}組要打電話告訴客人：',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          BookedList(call, why: why),
        ],
        if (changed.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('這${changed.length == 1 ? '' : '幾'}組剛剛有人改過，沒有取消，請到「訂位」看一下：', style: const TextStyle(fontWeight: FontWeight.w600)),
          BookedList(changed),
        ],
      ]),
      actions: [FilledButton(key: const Key('booked-result-ok'), onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
    ),
  );
}

/// 一次設好幾天、存到一半斷線：已經存好的 [done] 那幾天，剛剛選的取消、通知照樣做（不做的話，
/// 那幾天已經不開放了，客人卻沒有人通知；Codex P2），再說 [left] 那幾天還沒存到
Future<void> cancelBookedPartly(BuildContext context, Repository repo, String storeId, BookedChoice? choice,
    {required List<DateTime> done, required List<DateTime> left}) async {
  final hit = [for (final r in choice?.cancel ?? const <Reservation>[]) if (done.any((d) => sameDay(d, r.date))) r];
  if (hit.isEmpty) return showMessage(context, '${dayRunsText(done)}設好了，${dayRunsText(left)}還沒存到，請再加一次', error: true);
  await cancelBooked(context, repo, storeId, BookedChoice(hit, choice?.note),
      saved: '${dayRunsText(left)}還沒存到，請再加一次。${dayRunsText(done)}設好了', partly: true);
}

/// 取消一筆訂位：要不要寄信、信上怎麼寫。回 null＝不取消
typedef CancelOne = ({bool notify, bool sorry, String? note});

Future<CancelOne?> askCancelOne(BuildContext context, Reservation r) =>
    showDialog<CancelOne>(context: context, builder: (_) => _CancelOneDialog(r));

class _CancelOneDialog extends StatefulWidget {
  const _CancelOneDialog(this.r);
  final Reservation r;
  @override
  State<_CancelOneDialog> createState() => _CancelOneDialogState();
}

class _CancelOneDialogState extends State<_CancelOneDialog> {
  late final bool _canMail = widget.r.canMail(taipeiNow());
  late bool _notify = _canMail;
  bool _sorry = false;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    final coming = r.status == 'confirmed' && !r.walkIn && (reservationAt(r)?.isAfter(taipeiNow()) ?? false);
    return AlertDialog(
      title: const Text('取消這筆訂位？'),
      content: _DialogBody(children: [
        Text('${r.name}・${r.party} 位\n${DateFormat('M/d（E）', 'zh_TW').format(r.date)}${slotTimeText(r.date, r.time)}\n取消後名額會釋出。',
            style: const TextStyle(height: 1.5)),
        if (_canMail) ...[
          const SizedBox(height: 4),
          _TickRow(
            key: const Key('cancel-notify'),
            value: _notify,
            onTap: () => setState(() => _notify = !_notify),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('寄信通知客人'),
                Text(r.email!, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
            ),
          ),
          if (_notify) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (sorry, label) in const [(false, '客人說不來了'), (true, '店家沒辦法接待')])
                SelectChip(
                  key: Key('cancel-why-${sorry ? 'shop' : 'guest'}'),
                  label: Text(label),
                  selected: _sorry == sorry,
                  onSelected: (_) => setState(() => _sorry = sorry),
                ),
            ]),
            const SizedBox(height: 6),
            Text(_sorry ? '信上會寫很抱歉，附上重新訂位的連結。' : '信上只寫訂位已取消。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            GuestNoteField(_note),
          ],
        ] else if (coming) ...[
          const SizedBox(height: 8),
          Text('這位客人沒有留 Email，不會收到通知。', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('不要')),
        FilledButton(
            key: const Key('cancel-go'),
            onPressed: () => Navigator.pop(context,
                (notify: _notify, sorry: _notify && _sorry, note: !_notify || _note.text.trim().isEmpty ? null : _note.text.trim())),
            child: const Text('取消訂位')),
      ],
    );
  }
}
