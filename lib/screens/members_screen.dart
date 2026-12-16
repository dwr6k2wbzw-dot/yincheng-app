import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/invite_link.dart';
import '../data/models.dart';
import '../data/saas_words.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/perm_switches.dart';

/// 各身分能看到什麼（顯示在邀請與修改身分的選項下方）
const roleHints = {
  // 店長看不看得到薪資是每家店的設定（ops 0139／0163），不能寫死「看不到人事」（試用報告 2026-12-04：說明跟設定打架）
  Role.manager: AppConfig.selfSignup
      ? '營收、進貨、成本率都看得到，可核銷、核准盤點；看不到租金與損益。別人的薪資要老闆在這一頁打開「店長看得到薪資」才看得到（自己的看不到）'
      : '營收、進貨、成本率都看得到，可核銷、核准盤點；看不到租金與損益',
  Role.bartender: '進貨、盤點、訂位；看不到營收與成本',
  // 公版以 App 登記為準（沒有日報表），不寫「暫記」（試用報告 2026-12-02）
  // 公版：全店營收、成本率、進貨單價預設只有老闆、店長看得到，老闆可以在員工頁打開（ops 0209，第四份報告 Q09）
  Role.staff: AppConfig.selfSignup
      ? '可以登記每日營收、進貨、盤點（看得到最近兩天的）；全店營收、成本率、進貨單價要老闆在員工頁打開才看得到；看不到租金、人事與損益'
      : '看得到營收與進貨成本率、可手動登記每日營收（暫記，以日報表為準）、進貨、盤點；看不到租金、人事與損益',
  Role.parttime: '看得到訂位（可登記、修改）、庫存（可盤點、管理品項）、班表與交接、提醒（可以寫交接、打勾）；看不到營收、進貨、成本',
};
const invitableRoles = [Role.manager, Role.staff, Role.parttime];

/// 產生邀請碼
class InviteScreen extends StatefulWidget {
  const InviteScreen(
      {super.key,
      required this.current,
      required this.ownerStores,
      this.people = const [],
      this.person,
      this.invites = const []});
  final Membership current;
  final List<Membership> ownerStores;

  /// 這家店班表上還沒對應 App 帳號的人（邀請時可以選「他已經在班表上」，ops 0204）
  final List<ShiftPerson> people;

  /// 這家店還在等待加入的邀請碼：已經發給班表上某個人的，選人時標出來、不能再選（第四份報告 Q25）
  final List<MemberInvite> invites;

  /// 從員工名單點某個人按「邀請他用 App」：預先選好他
  final ShiftPerson? person;
  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  late final _name = TextEditingController(text: widget.person?.label ?? '');
  // 加入後班表怎麼辦（ops 0204，修改清單 #30）：new 新增到班表（預設）／person 他已經在班表上／none 不排班
  late String _shift = widget.person != null ? 'person' : 'new';
  late ShiftPerson? _person = widget.person;
  String? _personErr;
  // 預設看得最少的兼職，要給更多再選（第四批驗收 2026-12-03：預設正職，沒注意就多給了營收、進貨）
  late Role _role = widget.person?.isFull == true ? Role.staff : Role.parttime;
  late final Set<String> _stores = {widget.current.storeId};
  bool _busy = false;
  // 自訂成員（ops 0275，老闆 2026-12-16）：只有老闆能邀；從兼職能看的開始，一塊一塊多開或關掉
  bool _custom = false;
  final _label = TextEditingController();
  Map<String, bool> _customPerms = const {}; // 跟兼職預設不一樣的那幾塊
  String? _labelErr;
  String? _preset; // 點了哪個快速範本（畫面標示用）
  bool get _canCustom => widget.current.role == Role.owner;

  /// 自訂成員只能邀自己是老闆的店（資料庫也擋）
  List<Membership> get _storeChoices =>
      _custom ? widget.ownerStores.where((s) => s.role == Role.owner).toList() : widget.ownerStores;
  // 公版：沒填好的寫在那一欄下面、一次列出來（試用報告 2026-12-02：底部提示條一次只講一項）
  String? _nameErr, _storesErr;

  @override
  void dispose() {
    _name.dispose();
    _label.dispose();
    super.dispose();
  }

  void _setCustom(bool on) => setState(() {
        _custom = on;
        if (on) {
          // 自訂成員多半是會計、另一位老闆這類不排班的人：預設「不排班」（已經選好班表上的人就不動）
          if (_shift == 'new') _shift = 'none';
          _stores.removeWhere((id) => !_storeChoices.any((s) => s.storeId == id));
          if (_stores.isEmpty && _storeChoices.isNotEmpty) _stores.add(_storeChoices.first.storeId);
        }
      });

  void _toggleCustom(String k, bool on) => setState(() {
        final next = Map<String, bool>.of(_customPerms);
        for (final e in permLinked(k, on).entries) {
          if (e.value == permDefault(Role.parttime, e.key)) {
            next.remove(e.key);
          } else {
            next[e.key] = e.value;
          }
        }
        _customPerms = next;
        _preset = null;
      });

  void _applyPreset(String name, Map<String, bool> perms) => setState(() {
        _customPerms = permsNormalize(Role.parttime, perms);
        _preset = name;
        if (_label.text.trim().isEmpty || customPresets.any((p) => p.$1 == _label.text.trim())) {
          _label.text = name;
          _labelErr = null;
        }
      });

  List<Widget> _customSection() => [
        const SizedBox(height: 4),
        Container(
          key: const Key('invite-custom-section'),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              key: const Key('invite-custom-label'),
              controller: _label,
              maxLength: 12,
              onChanged: (_) {
                if (_labelErr != null) setState(() => _labelErr = null);
              },
              decoration: InputDecoration(
                  labelText: '稱呼（名單上顯示，例如：會計）',
                  prefixIcon: const Icon(Icons.sell_outlined),
                  errorText: _labelErr),
            ),
            Text('常用的組合，點一下就套好，還可以自己改：', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (name, perms) in customPresets)
                SelectChip(
                  key: Key('invite-preset-$name'),
                  label: Text(name),
                  selected: _preset == name,
                  onSelected: (_) => _applyPreset(name, perms),
                ),
              SelectChip(
                key: const Key('invite-preset-reset'),
                label: const Text('跟兼職一樣'),
                selected: _customPerms.isEmpty && _preset == null,
                onSelected: (_) => setState(() {
                  _customPerms = const {};
                  _preset = null;
                }),
              ),
            ]),
            const SizedBox(height: 4),
            Text('開關從兼職能看的開始；打開＝多給，關掉＝不讓他看。標「跟兼職不同」的是你調過的。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            PermSwitchList(
              values: permsEffective(Role.parttime, _customPerms),
              adjusted: _customPerms.keys.toSet(),
              adjustedText: '跟兼職不同',
              onChanged: _toggleCustom,
            ),
            const SizedBox(height: 12),
          ]),
        ),
      ];

  Future<void> _create() async {
    final name = _name.text.trim();
    final label = _label.text.trim();
    if (_custom) {
      setState(() => _labelErr = label.isEmpty ? '請填稱呼，名單上用它認出這個人做什麼' : null);
      if (_labelErr != null && !AppConfig.selfSignup) {
        showMessage(context, _labelErr!, error: true);
        return;
      }
    }
    if (AppConfig.selfSignup) {
      setState(() {
        _nameErr = name.isEmpty ? '請填名字（對方在 App 裡顯示的名字）' : null;
        _storesErr = _stores.isEmpty ? '請至少選一家店' : null;
        _personErr = _shift != 'person'
            ? null
            : _person == null
                ? '請選他是班表上的誰'
                : (_personMode ? null : '他已經在班表上時，只能邀這一家店');
      });
      if (_nameErr != null || _storesErr != null || _personErr != null || (_custom && _labelErr != null)) return;
    } else {
      if (name.isEmpty) {
        showMessage(context, '請輸入名字', error: true);
        return;
      }
      if (_stores.isEmpty) {
        showMessage(context, '請至少選一家店', error: true);
        return;
      }
      if (_shift == 'person' && (_person == null || !_personMode)) {
        showMessage(context, _person == null ? '請選他是班表上的誰' : '他已經在班表上時，只能邀這一家店', error: true);
        return;
      }
    }
    final repo = AppScope.of(context).repo;
    setState(() => _busy = true);
    try {
      final code = _custom
          ? await repo.createCustomInvite(_stores.toList(), name, label, permsEffective(Role.parttime, _customPerms),
              mode: _shift, personId: _shift == 'person' ? _person!.id : null)
          : await repo.createStaffInvite(_stores.toList(), _role, name,
              mode: _shift, personId: _shift == 'person' ? _person!.id : null);
      if (!mounted) return;
      final storeNames = widget.ownerStores.where((s) => _stores.contains(s.storeId)).map((s) => s.storeName).join('、');
      await showInviteCodeDialog(context,
          code: code, name: name, storeNames: storeNames, role: _custom ? Role.parttime : _role, roleText: _custom ? label : null);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 班表上這個人已經有一組還沒用、還沒過期的邀請碼
  MemberInvite? _pendingFor(ShiftPerson p) => pendingInviteFor(widget.invites, p.id);

  /// 對到班表上已經有的人：只有邀這一家店時可以（那個人是這家店班表上的）
  bool get _personMode => _shift == 'person' && _stores.length == 1 && _stores.first == widget.current.storeId;

  Future<void> _pickPerson() async {
    final picked = await showModalBottomSheet<ShiftPerson>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            const SheetTitle('他是班表上的誰？'),
            const SizedBox(height: 4),
            Text(swBind('只列還沒對應 App 帳號的人；他用邀請碼加入，就自動對應好。'),
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            for (final p in widget.people)
              Builder(builder: (_) {
                final pending = _pendingFor(p);
                return ListTile(
                  key: Key('invite-person-${p.id}'),
                  contentPadding: EdgeInsets.zero,
                  enabled: pending == null,
                  title: Text(p.label),
                  subtitle: Text(
                      [
                        p.isFull ? '正職' : '兼職',
                        if (!p.active) '已隱藏',
                        if (pending != null) pendingInviteNote(pending),
                      ].join('・'),
                      style: const TextStyle(fontSize: AppType.small)),
                  selected: p.id == _person?.id,
                  onTap: () => Navigator.pop(c, p),
                );
              }),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _person = picked;
      _shift = 'person';
      _personErr = null;
      if (_name.text.trim().isEmpty) _name.text = picked.label;
    });
  }

  List<Widget> _shiftSection() {
    final many = _stores.length > 1 || (_stores.isNotEmpty && _stores.first != widget.current.storeId);
    return [
      const SizedBox(height: 8),
      Text('班表', style: TextStyle(color: AppColors.muted)),
      RadioListTile<String>(
        value: 'new',
        groupValue: _shift,
        onChanged: (v) => setState(() => _shift = v!),
        title: const Text('加入後新增到班表'),
        subtitle: Text(swBind('用上面的名字新增一個人，他加入就對應好自己的 App 帳號'), style: const TextStyle(fontSize: AppType.small)),
        contentPadding: EdgeInsets.zero,
      ),
      if (widget.people.isNotEmpty || widget.person != null)
        RadioListTile<String>(
          value: 'person',
          groupValue: _shift,
          onChanged: many ? null : (_) => _pickPerson(),
          title: Text(_person == null ? '他已經在班表上' : '他是班表上的「${_person!.label}」'),
          subtitle: Text(many ? '邀好幾家店時不能選（班表上的人是一家店的）' : (_person == null ? '點這裡選是誰' : '點這裡改選'),
              style: const TextStyle(fontSize: AppType.small)),
          contentPadding: EdgeInsets.zero,
        ),
      if (_personErr != null) FieldNote(_personErr!),
      if (_shift == 'person' && _person != null && _pendingFor(_person!) != null)
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: Text('「${_person!.label}」${pendingInviteNote(_pendingFor(_person!)!)}。忘了碼可以回員工頁「等待加入」按「重發」，不用再產生一組。',
              style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.4)),
        ),
      RadioListTile<String>(
        value: 'none',
        groupValue: _shift,
        onChanged: (v) => setState(() => _shift = v!),
        title: const Text('不排班'),
        subtitle: const Text('只用 App、不在班表上的人（例如另一位老闆、會計）', style: TextStyle(fontSize: AppType.small)),
        contentPadding: EdgeInsets.zero,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('邀請成員')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(
            controller: _name,
            maxLength: 40,
            onChanged: (_) {
              if (_nameErr != null) setState(() => _nameErr = null);
            },
            decoration: InputDecoration(
                labelText: '名字（App 裡顯示的名字）', prefixIcon: const Icon(Icons.badge_outlined), errorText: _nameErr),
          ),
          const SizedBox(height: 8),
          Text('身分', style: TextStyle(color: AppColors.muted)),
          for (final r in invitableRoles)
            RadioListTile<Object>(
              value: r,
              groupValue: _custom ? 'custom' : _role,
              onChanged: (v) {
                _setCustom(false);
                setState(() => _role = v as Role);
              },
              title: Text(roleLabel(r)),
              subtitle: Text(roleHints[r]!, style: const TextStyle(fontSize: AppType.small)),
              contentPadding: EdgeInsets.zero,
            ),
          if (_canCustom) ...[
            RadioListTile<Object>(
              key: const Key('invite-role-custom'),
              value: 'custom',
              groupValue: _custom ? 'custom' : _role,
              onChanged: (_) => _setCustom(true),
              title: const Text('自訂'),
              subtitle: const Text('自己決定他能看什麼，例如會計只看錢、外場只看訂位', style: TextStyle(fontSize: AppType.small)),
              contentPadding: EdgeInsets.zero,
            ),
            if (_custom) ..._customSection(),
          ],
          if (_storeChoices.length > 1) ...[
            const SizedBox(height: 8),
            Text('加入哪幾家店', style: TextStyle(color: AppColors.muted)),
            for (final s in _storeChoices)
              CheckboxListTile(
                value: _stores.contains(s.storeId),
                onChanged: (v) => setState(() {
                  v == true ? _stores.add(s.storeId) : _stores.remove(s.storeId);
                  if (_stores.isNotEmpty) _storesErr = null;
                }),
                title: Text(s.storeName),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
            if (_storesErr != null) FieldNote(_storesErr!),
          ],
          ..._shiftSection(),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _create,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('產生邀請碼', style: TextStyle(fontSize: AppType.title)),
          ),
          const SizedBox(height: 12),
          Text('不能用邀請碼給「老闆」身分。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
      );
}

/// 邀請碼產生了：大字顯示一次、複製邀請訊息（公版的訊息帶邀請連結）
Future<void> showInviteCodeDialog(BuildContext context,
    {required String code, required String name, required String storeNames, required Role role, String? roleText}) {
  final text = inviteMessage(
      name: name,
      storeNames: storeNames,
      role: roleText ?? roleLabel(role),
      code: code,
      base: Uri.base,
      saas: AppConfig.selfSignup);
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      title: const Text('邀請碼已產生'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SelectableText(code,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w800, letterSpacing: 2)),
        const SizedBox(height: 12),
        Text(
            AppConfig.selfSignup
                ? '這組只會顯示這一次。複製邀請訊息貼到 LINE 傳給對方，連結裡已經帶了邀請碼；忘了可以按「重發」。'
                : '這組邀請碼只會顯示這一次。按下面的按鈕複製邀請訊息，貼到 LINE 傳給對方。',
            // 隱城／小城外這一份照原本的樣子
            style:
                TextStyle(color: AppColors.muted, fontSize: AppType.small, height: AppConfig.selfSignup ? 1.5 : null)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('完成')),
        // 按鈕自己寫「已複製」：對話框裡的提示條會被遮罩蓋住、看不清楚（第四批驗收 2026-12-03）
        CopyButton(text: text, label: '複製邀請訊息', copied: '已複製，貼到 LINE', filled: true),
      ],
    ),
  );
}
