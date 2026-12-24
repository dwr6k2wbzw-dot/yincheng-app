import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/schedule_health.dart';
import '../theme.dart';
import 'time_picker24.dart';
import 'unsaved_guard.dart';

/// 一個班的時間欄位（第 6 批 D-05，ops 0367）：起訖、可以再加一段（兩頭班）、中間休息幾分鐘（不算工時）。
/// 新增／修改班別、「班的時間」（V）共用。[read] 有錯回 null、錯在哪一格寫在那一格下面。
class ShiftTimeInput extends ChangeNotifier {
  ShiftTimeInput(ShiftSpan? s) {
    if (s == null) return;
    first.text = s.split ? '${ShiftSpan.hm(s.start)}-${ShiftSpan.hm(s.restAt!)}' : s.range;
    if (s.split) {
      two = true;
      second.text = '${ShiftSpan.hm(s.restAt! + s.rest)}-${ShiftSpan.hm(s.end)}';
    } else if (s.rest > 0) {
      rest.text = '${s.rest}';
    }
  }
  final first = TextEditingController(), second = TextEditingController(), rest = TextEditingController();
  bool two = false;
  String? firstError, secondError, restError;

  /// 有沒有改過用（UnsavedGuard）
  String get state => '${first.text}|$two|${second.text}|${rest.text}';

  void setTwo(bool on) {
    two = on;
    second.clear();
    rest.clear();
    changed();
  }

  void changed() {
    firstError = secondError = restError = null;
    notifyListeners();
  }

  static const _format = '格式：開始-結束，例 18:00-00:30';

  /// 現在填的是什麼班；還沒填好、對不起來回 null（不寫錯誤）
  ShiftSpan? get span {
    // 一格裡直接打了兩段（11:00-14:00、17:00-21:00）也收
    final typed = !two && twoPartRange(first.text) ? first.text.split(RegExp(r'[、,，;；/＋+]')) : null;
    final a = manualShiftRange(typed == null ? first.text : typed[0]);
    if (a == null || (typed != null && typed.length != 2)) return null;
    final x = ShiftSpan.parse(a.value)!;
    if (two || typed != null) {
      final b = manualShiftRange(typed == null ? second.text : typed[1]);
      return b == null ? null : ShiftSpan.joined(x, ShiftSpan.parse(b.value)!);
    }
    final m = rest.text.trim().isEmpty ? 0 : int.tryParse(rest.text.trim());
    if (m == null || m < 0 || (m > 0 && x.minutes - m < 30)) return null;
    return ShiftSpan(x.start, x.end, rest: m);
  }

  /// 存檔前檢查；有問題寫在那一格下面、回 null。[fullDay]：上下班同一個時間（排 24 小時）收不收
  ShiftSpan? read({bool fullDay = true}) {
    final s = span;
    firstError = secondError = restError = null;
    if (s != null && !fullDay && s.minutes == 1440) {
      firstError = '上班、下班不能同一個時間';
      notifyListeners();
      return null;
    }
    if (s == null) {
      final a = manualShiftRange(first.text);
      if (a == null) {
        firstError = twoPartRange(first.text) ? '兩段的時間對不起來：第二段要在第一段之後' : _format;
      } else if (two) {
        secondError = manualShiftRange(second.text) == null ? _format : '第二段要在第一段之後，中間空一段';
      } else {
        restError = '填幾分鐘（例：30），扣掉之後至少要剩半小時';
      }
    }
    notifyListeners();
    return s;
  }

  @override
  void dispose() {
    first.dispose();
    second.dispose();
    rest.dispose();
    super.dispose();
  }
}

/// 先選幾點上班、再選幾點下班；打錯的時間（25:00、18:60）不拿來當起點。取消回 null
Future<String?> pickShiftTime(BuildContext context, String current, {int from = 18, int to = 0}) async {
  final s = ShiftSpan.parse(normShiftTime(current));
  TimeOfDay at(int? m, int hour) => m == null ? TimeOfDay(hour: hour, minute: 0) : TimeOfDay(hour: m ~/ 60 % 24, minute: m % 60);
  String hm(TimeOfDay x) => ShiftSpan.hm(x.hour * 60 + x.minute);
  final a = await pickTime24(context, at(s?.start, from), help: '幾點上班');
  if (a == null || !context.mounted) return null;
  final b = await pickTime24(context, at(s?.end, to), help: '幾點下班（比上班早＝隔天）');
  return b == null ? null : '${hm(a)}-${hm(b)}';
}

class ShiftTimeFields extends StatelessWidget {
  const ShiftTimeFields({super.key, required this.input, this.autofocus = false});
  final ShiftTimeInput input;
  final bool autofocus;

  Future<void> _pick(BuildContext context, TextEditingController ctl, {required int from, required int to}) async {
    final x = await pickShiftTime(context, ctl.text, from: from, to: to);
    if (x == null) return;
    ctl.text = x;
    input.changed();
  }

  Widget _range(BuildContext context, TextEditingController ctl, String label, String? error,
          {required Key key, required int from, required int to, bool focus = false, String? helper, Widget? extra}) =>
      TextField(
        key: key,
        controller: ctl,
        autofocus: focus,
        onChanged: (_) => input.changed(),
        decoration: InputDecoration(
          labelText: label,
          hintText: '例：18:00-00:30（過午夜照寫）',
          errorText: error,
          errorMaxLines: 2,
          helperText: helper,
          helperMaxLines: 2,
          // 跟別的地方一樣用 24 小時的選時間（實測 1210 #19）；也可以直接打
          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
            if (extra != null) extra,
            IconButton(
              key: Key(key == const Key('shift-time-2') ? 'mark-pick-time-2' : 'mark-pick-time'),
              tooltip: '選時間',
              icon: const Icon(Icons.schedule),
              onPressed: () => _pick(context, ctl, from: from, to: to),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: input,
        builder: (context, _) {
          final s = input.span, muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
          final plain = !input.two && input.rest.text.trim().isEmpty ? manualShiftRange(input.first.text)?.preview : null;
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _range(context, input.first, input.two ? '第一段' : '時段', input.firstError,
                key: const Key('shift-time-1'), from: input.two ? 11 : 18, to: input.two ? 14 : 0, focus: autofocus, helper: plain),
            if (input.two) ...[
              const SizedBox(height: 10),
              _range(context, input.second, '第二段', input.secondError,
                  key: const Key('shift-time-2'),
                  from: 17,
                  to: 21,
                  extra: IconButton(
                      key: const Key('shift-time-one'),
                      tooltip: '拿掉第二段',
                      icon: const Icon(Icons.close),
                      onPressed: () => input.setTwo(false))),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    s == null
                        ? '中間空班的時間不算工時。'
                        : '算 ${shiftDuration(s.minutes)}，${ShiftSpan.hm(s.restAt!)}–${ShiftSpan.hm(s.restAt! + s.rest)} 空班不算。',
                    key: const Key('shift-time-sum'),
                    style: muted),
              ),
            ] else ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    key: const Key('shift-time-two'),
                    onPressed: () => input.setTwo(true),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('再加一段（兩頭班）')),
              ),
              TextField(
                key: const Key('shift-time-rest'),
                controller: input.rest,
                keyboardType: TextInputType.number,
                onChanged: (_) => input.changed(),
                decoration: InputDecoration(
                    labelText: '中間休息幾分鐘（選填）',
                    hintText: '例：30',
                    suffixText: '分',
                    errorText: input.restError,
                    errorMaxLines: 2,
                    helperText: s == null || s.rest == 0 ? '休息不算工時；沒有就空著' : '扣掉休息，算 ${shiftDuration(s.minutes)}',
                    helperMaxLines: 2),
              ),
            ],
          ]);
        },
      );
}

/// 改一個時間（V 的「班的時間」）：回新的時間；取消回 null
Future<ShiftSpan?> editShiftTime(BuildContext context, {required String title, String? current}) =>
    showDialog<ShiftSpan>(context: context, builder: (_) => _ShiftTimeDialog(title: title, current: current));

class _ShiftTimeDialog extends StatefulWidget {
  const _ShiftTimeDialog({required this.title, this.current});
  final String title;
  final String? current;
  @override
  State<_ShiftTimeDialog> createState() => _ShiftTimeDialogState();
}

class _ShiftTimeDialogState extends State<_ShiftTimeDialog> {
  late final _input = ShiftTimeInput(ShiftSpan.parse(widget.current));
  late final _was = _input.state;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        dirty: () => _input.state != _was,
        child: AlertDialog(
          title: Text(widget.title),
          scrollable: true,
          content: ShiftTimeFields(input: _input),
          actions: [
            TextButton(onPressed: () => Navigator.maybePop(context), child: const Text('取消')),
            FilledButton(
                key: const Key('shift-time-save'),
                onPressed: () {
                  final s = _input.read(fullDay: false);
                  if (s != null) Navigator.pop(context, s);
                },
                child: const Text('儲存')),
          ],
        ),
      );
}
