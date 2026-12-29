import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/retry_online.dart';

/// 搜尋客人的訂位（第 5 批 B-23，老闆 2026-12-24）：客人來電說「我姓陳，忘了訂哪天」，打姓名或電話的幾個字就找得到。
/// 點一筆＝回訂位頁那一天、打開那一組（由呼叫的畫面做）
class ReservationSearchScreen extends StatefulWidget {
  const ReservationSearchScreen({super.key, required this.storeId, required this.today, required this.phoneOf});
  final String storeId;
  final DateTime today;

  /// 電話怎麼顯示照訂位頁（前台工作台、兼職看已取消的要遮住）
  final String Function(Reservation r) phoneOf;

  @override
  State<ReservationSearchScreen> createState() => _ReservationSearchScreenState();
}

class _ReservationSearchScreenState extends State<ReservationSearchScreen> {
  final _q = TextEditingController();
  Timer? _wait;
  int _gen = 0;
  bool _busy = false;
  String? _error;
  String _asked = '';
  List<Reservation>? _found;

  @override
  void dispose() {
    _wait?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _wait?.cancel();
    if (!canSearchReservations(_q.text)) {
      _gen++;
      setState(() {
        _found = null;
        _error = null;
        _busy = false;
      });
      return;
    }
    _wait = Timer(const Duration(milliseconds: 350), _go);
  }

  Future<void> _go() async {
    final q = _q.text.trim();
    if (!canSearchReservations(q)) return;
    final gen = ++_gen;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await AppScope.of(context).repo.searchReservations(widget.storeId, q);
      if (!mounted || gen != _gen) return;
      setState(() {
        _found = r;
        _asked = q;
        _busy = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = friendlyError(e);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = _found ?? const <Reservation>[];
    // 還沒到的在上面（近的先），以前的在下面（新的先）
    final t = widget.today;
    final ahead = [for (final r in found) if (!r.date.isBefore(t)) r]..sort((a, b) => _at(a).compareTo(_at(b)));
    final past = [for (final r in found) if (r.date.isBefore(t)) r]..sort((a, b) => _at(b).compareTo(_at(a)));
    return Scaffold(
      appBar: AppBar(title: const Text('搜尋客人')),
      body: RetryOnline.on(_error, retry: _go, child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        TextField(
          key: const Key('res-search-input'),
          controller: _q,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _changed,
          onSubmitted: (_) {
            _wait?.cancel();
            _go();
          },
          decoration: InputDecoration(
            hintText: '姓名，或電話的 3 個數字以上',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _q.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _q.clear();
                      _changed('');
                    }),
          ),
        ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator(minHeight: 2)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_error!, style: TextStyle(color: AppColors.bad))),
        if (_found != null && found.isEmpty && _error == null)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Text('找不到「$_asked」的訂位', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          ),
        if (ahead.isNotEmpty) ..._group('還沒到的', ahead),
        if (past.isNotEmpty) ..._group('以前的', past),
        if (found.length >= reservationSearchMax)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('只列最近的 $reservationSearchMax 筆，多打幾個字會更準', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
      ])),
    );
  }

  static String _at(Reservation r) => '${DateFormat('yyyyMMdd').format(r.date)}${slotSortKey(r.time)}';

  List<Widget> _group(String title, List<Reservation> list) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
          child: Text(title, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
        SectionCard(
          padding: EdgeInsets.zero,
          // 卡片有底色：墊一層透明的，點下去才看得到水波紋
          child: Material(
            type: MaterialType.transparency,
            child: Column(children: [
              for (final r in list)
                ListTile(
                  key: Key('res-found-${r.id}'),
                  onTap: () => Navigator.pop(context, r),
                  title: Text(reservationWhenText(r, widget.today),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: tabular)),
                  subtitle: Text(
                      [if (reservationNightText(r) case final n?) n, '${r.name}・${r.party} 位', r.phone.isEmpty ? '沒留電話' : widget.phoneOf(r), if ((r.note ?? '').isNotEmpty) '備註：${r.note}'].join('・'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: AppType.small)),
                  trailing: Text(reservationStatusText(r),
                      style: TextStyle(
                          fontSize: AppType.small,
                          color: switch (r.status) {
                            'cancelled' => AppColors.muted,
                            'no_show' => AppColors.bad,
                            'arrived' => AppColors.good,
                            _ => AppColors.primary,
                          })),
                ),
            ]),
          ),
        ),
      ];
}
