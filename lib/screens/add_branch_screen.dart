import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/onboarding.dart';
import '../data/repository.dart';
import '../data/shift_templates.dart';
import '../data/signup.dart';
import '../data/signup_from.dart' show trialUrl;
import '../data/store_features.dart';
import '../data/store_owner.dart' show branchCopyChoices;
import '../data/subscription.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'shift_template_picker.dart';

/// 新增分店（公版，ops 0189；只有老闆）：同一個帳號、同一個方案再開一家店（試用報告統整 #48，老闆 2026-12-04）。
/// 進貨類別、收款方式與營收分類、會計科目、班別：照原店的（ops 0372，勾哪幾樣抄哪幾樣），沒勾的照店型帶入；
/// 員工、班表、訂位、菜單要另外設定。
/// 店名旁邊可以切換；每多一家，每月多 690（[planExtraMonthly]）。
class AddBranchScreen extends StatefulWidget {
  const AddBranchScreen({super.key, required this.membership});

  /// 從哪一家店加（分店跟它同一個帳號、同一個方案）
  final Membership membership;
  @override
  State<AddBranchScreen> createState() => _AddBranchScreenState();
}

class _AddBranchScreenState extends State<AddBranchScreen> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  late String _kind = StoreFeatures.ofStore(widget.membership.storeId).storeKind ??
      defaultShiftTemplate;
  String? _nameErr, _err;
  bool _busy = false, _demo = false;

  /// 照原店抄哪幾種設定：同一種店預設全抄、換了店型預設不抄；自己點過就照自己的
  Set<String>? _copyPicked;
  Set<String> get _copy =>
      _copyPicked ??
      {if (_kind == StoreFeatures.ofStore(widget.membership.storeId).storeKind) for (final (k, _) in branchCopyChoices) k};

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // 空白、太長；跟自己已經有的店同名也先在欄位下面講（第四份報告 Q31：原本要送出去才知道）
    // ops 0291：店名只在同一個老闆帳號底下不能重複，所以只比自己當老闆的店（在別人的店當員工、同名沒關係）
    final same = AppScope.of(context)
        .memberships
        .where((m) => m.role == Role.owner && m.storeName.trim().toLowerCase() == _name.text.trim().toLowerCase())
        .firstOrNull;
    final e = signupNameError(_name.text, '分店名稱') ??
        (same == null ? null : '你已經有一家「${same.storeName}」，分店請換一個名字（例如加上地區或分店名）');
    setState(() {
      _nameErr = e;
      _err = null;
    });
    if (e != null) {
      _nameFocus.requestFocus();
      return;
    }
    final state = AppScope.of(context);
    // 建好之後這一頁會關掉：提示條、返回先拿好（提示條顯示在主畫面）
    final messenger = ScaffoldMessenger.of(context), nav = Navigator.of(context);
    final name = _name.text.trim();
    setState(() => _busy = true);
    try {
      final id = await state.repo
          .addBranchStore(widget.membership.storeId, name, kind: _kind, copy: [for (final (k, _) in branchCopyChoices) if (_copy.contains(k)) k]);
      // 開店設定照店型帶入訂位時段（同建店頁：這支手機另外記一份，資料庫還沒更新時用）
      try {
        (await SharedPreferences.getInstance())
            .setString(storeKindPrefKey(id), _kind);
      } catch (_) {}
      // 分店已經建好了：先記住它，之後不管哪一次讀到店家清單（包括主畫面的「再試一次」、重新整理）
      // 都會停在新分店；這一頁不能讓老闆再送一次（會變成店名有人用了）。Codex P2
      try {
        (await SharedPreferences.getInstance())
            .setString('last_store_id', id);
      } catch (_) {}
      Membership? branch;
      for (var i = 0; i < 3 && branch == null; i++) {
        if (i > 0) await Future<void>.delayed(Duration(milliseconds: 700 * i));
        await state.loadMemberships();
        branch = state.memberships.where((x) => x.storeId == id).firstOrNull;
      }
      if (!mounted) return;
      if (branch != null) await state.switchStore(branch);
      if (!mounted) return;
      nav.popUntil((r) => r.isFirst);
      messenger.showSnackBar(SnackBar(
          content: Text(branch != null
              ? '已建立「$name」，現在在這家店。照總覽的「新手待辦」一步一步來'
              : '已建立「$name」，但店家清單暫時讀不到；重新整理後就會在這家店'),
          behavior: SnackBarBehavior.floating));
    } catch (err) {
      final raw = err.toString();
      final msg = friendlyError(err);
      if (!mounted) return;
      setState(() {
        if (raw.contains('BRANCH_TAKEN') || raw.contains('BRANCH_NAME')) {
          _nameErr = msg;
          _nameFocus.requestFocus();
        } else {
          _demo = raw.contains('BRANCH_DEMO');
          _err = msg;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final s = state.sub;
    final extra = s.priceExtra ?? planExtraMonthly;
    final n = s.storeCount < 1 ? 1 : s.storeCount; // 現在幾家
    // 加了之後一共多少：現在的再加一家
    final after = [for (final c in planChoices(s)) '${c.label} ${ntd(c.total + extra * c.months)}'].join('、');
    return Scaffold(
      appBar:
          AppBar(title: Text(pageTitle('新增分店', widget.membership.storeName))),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Text('沿用原帳號與方案，各分店分開記帳。',
                style: TextStyle(color: AppColors.muted, height: 1.5)),
            const SizedBox(height: 16),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('這家分店每月 ${ntd(extra)}',
                        style: const TextStyle(
                            fontSize: AppType.title,
                            fontWeight: AppFont.heading)),
                    const SizedBox(height: 4),
                    Text(
                        '加了之後 ${n + 1} 家店一共：$after，都含稅。'
                        '${s.status == 'trial' ? '試用期間不收費，試用結束後才開始算。' : ''}'
                        '${s.status == 'active' && s.paidThrough != null ? '你${paidThroughText(s.paidThrough!)}，加了之後請到「方案與付款」按「聯絡開通」，補付這家到那天的費用。' : ''}',
                        style: TextStyle(
                            color: AppColors.muted,
                            fontSize: AppType.small,
                            height: 1.5)),
                  ]),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _name,
              focusNode: _nameFocus,
              enabled: !_busy,
              maxLength: 40,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _nameErr = null),
              onSubmitted: (_) => _busy ? null : _submit(),
              decoration: InputDecoration(
                  labelText: '分店名稱',
                  hintText: '例如：${widget.membership.storeName} 大安店',
                  helperText: '最多 40 個字；不能跟別家店同名',
                  prefixIcon: const Icon(Icons.storefront_outlined),
                  errorText: _nameErr,
                  errorMaxLines: 3),
            ),
            const SizedBox(height: 20),
            const Text('分店比較像哪一種店？',
                style: TextStyle(
                    fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            Text('排班、進貨、收款與營收分類依店型預設，可再調整。',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 12),
            ShiftTemplatePicker(
                selected: _kind,
                enabled: !_busy,
                onChanged: (k) => setState(() => _kind = k)),
            const SizedBox(height: 12),
            Text('照「${widget.membership.storeName}」的設定',
                style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            Text('勾的直接抄過去（手續費、外送抽成也一起），沒勾的用店型的預設。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (k, label) in branchCopyChoices)
                SelectChip(
                  key: Key('branch-copy-$k'),
                  large: true,
                  avatar: Icon(_copy.contains(k) ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
                  label: Text(label),
                  selected: _copy.contains(k),
                  onSelected: _busy
                      ? null
                      : (on) => setState(() => _copyPicked = on ? {..._copy, k} : ({..._copy}..remove(k))),
                ),
            ]),
            const SizedBox(height: 16),
            // 早餐店、飲料店沒有訂位，要講的是菜單（測試報告 E-36）
            Text('員工、班表、${isPosKind(_kind) ? '菜單' : '訂位'}不會複製。跨店員工需重新邀請。',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5)),
            if (_err != null) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(_demo ? Icons.info_outline : Icons.error_outline,
                          color: _demo ? AppColors.warn : AppColors.bad,
                          size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(_err!,
                              style: TextStyle(
                                  color: _demo ? AppColors.text : AppColors.bad,
                                  height: 1.5))),
                    ]),
              ),
              if (_demo) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => openExternal(trialUrl()),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('正式試用（另開分頁）'),
                ),
              ],
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _submit,
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
              child: _busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('建立分店',
                      style: TextStyle(fontSize: AppType.title)),
            ),
          ]),
    );
  }
}
