import 'dart:typed_data';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/home_icon.dart';
import '../app_state.dart';
import '../config.dart';
import '../data/booking_profile.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/brand_image.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/settings_path.dart';
import '../widgets/unsaved_guard.dart';

const _bookBase = AppConfig.bookBase;

/// 訂位頁的樣子（公版階段 2 第 3 步；資料在 ops 0135 booking_profiles，圖在 0145 booking-assets）：
/// logo、封面照、大標、介紹、外語地址、低消、資訊卡、姊妹店。老闆、店長能改（ops 0374）；中文大標、簡稱就是店名，只有老闆。
class BookingPageScreen extends StatefulWidget {
  const BookingPageScreen(
      {super.key,
      required this.membership,
      required this.settings,
      this.sisterChoices,
      this.returnAfterSave = false});
  final Membership membership;
  final ReservationSettings settings;

  /// 存好之後回上一頁（從開店設定進來的；試用報告 2026-12-02：存完還停在原頁，要自己按返回）
  final bool returnAfterSave;

  /// 可以設成姊妹店的店；沒給就自己找（他在那邊的身分不低於這家店的其他店：老闆看自己的店，店長看自己也當店長的）。
  /// 原本只有從「訂位設定」進來才有給，從「設定」「店家資料」進來就少一塊（B-21）
  final List<Membership>? sisterChoices;
  @override
  State<BookingPageScreen> createState() => _BookingPageScreenState();
}

class _LangFields {
  final title = TextEditingController();
  final shortName = TextEditingController();
  final intro = TextEditingController();
  final address = TextEditingController();
  final directions = TextEditingController();
  final minText = TextEditingController();
  void dispose() {
    for (final c in [title, shortName, intro, address, directions, minText]) {
      c.dispose();
    }
  }
}

class _RowFields {
  final label = {
    for (final l in BookingProfile.langsAll) l: TextEditingController()
  };
  final text = {
    for (final l in BookingProfile.langsAll) l: TextEditingController()
  };
  void dispose() {
    for (final c in [...label.values, ...text.values]) {
      c.dispose();
    }
  }
}

class _BookingPageScreenState extends State<BookingPageScreen> {
  final _saveKey = GlobalKey();
  bool _loading = true;
  bool _started = false;
  String? _loadError;
  BookingProfile _orig = const BookingProfile();
  final Set<String> _langs = {'zh'};
  String _tab = 'zh';
  final _fields = {for (final l in BookingProfile.langsAll) l: _LangFields()};
  final _minSpend = TextEditingController();
  final List<_RowFields> _rows = [];
  String? _logo, _hero; // 資料庫裡的路徑（存檔後才換）
  PickedImage? _newLogo, _newHero; // 剛選、還沒存的圖
  bool _removeLogo = false, _removeHero = false;
  double _posX = 0.5, _posY = 0.5;
  String? _sister;
  String? _theme; // 訂位頁配色（ops 0214，只在公版）；null＝兩家店或資料庫還沒有這一欄：不顯示、不送
  bool _saving = false;
  String? _error;

  List<Membership> get _sisters =>
      widget.sisterChoices ??
      [
        for (final m in AppScope.of(context).memberships)
          if (m.storeId != widget.membership.storeId && roleRank(m.role) >= roleRank(widget.membership.role)) m,
      ];

  // 改到一半按返回先問（A-09）：讀進來時的內容
  String? _start;
  String _snap() => [
        (_langs.toList()..sort()).join(','), _minSpend.text, _logo, _hero, _newLogo?.bytes.length, _newHero?.bytes.length,
        _removeLogo, _removeHero, _posX, _posY, _sister, _theme,
        for (final f in _fields.values)
          for (final c in [f.title, f.shortName, f.intro, f.address, f.directions, f.minText]) c.text,
        for (final r in _rows) ...[for (final c in r.label.values) c.text, for (final c in r.text.values) c.text, '｜'],
      ].join('|');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    for (final f in _fields.values) {
      f.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    _minSpend.dispose();
    super.dispose();
  }

  /// 自己重讀的同時又按了重試：先讀到的就用，晚回來的（成功或失敗）都不算——
  /// 不然會帶入兩次，或明明讀到了又蓋回錯誤頁、怎麼重試都出不來（GPT 複查 SP30-15）
  Future<void> _load() async {
    try {
      final p = await AppScope.of(context)
              .repo
              .bookingProfile(widget.membership.storeId) ??
          const BookingProfile();
      if (!mounted || !_loading) return;
      setState(() {
        _loadError = null;
        _orig = p;
        _langs
          ..clear()
          ..addAll({'zh', ...p.langs});
        for (final l in BookingProfile.langsAll) {
          final f = _fields[l]!;
          f.title.text = p.title[l] ?? '';
          f.shortName.text = p.shortName[l] ?? '';
          f.intro.text = p.intro[l] ?? '';
          f.address.text = p.address[l] ?? '';
          f.directions.text = p.directions[l] ?? '';
          // 編輯時顯示成〔金額〕，存檔再換回 {amount}（第四批驗收 2026-12-03：看不懂 {amount}）
          f.minText.text = minTextForEdit(p.minSpendText[l] ?? '');
        }
        _minSpend.text = p.minSpend?.toString() ?? '';
        for (final row in p.infoRows) {
          final r = _RowFields();
          for (final l in BookingProfile.langsAll) {
            r.label[l]!.text = row.label[l] ?? '';
            r.text[l]!.text = row.text[l] ?? '';
          }
          _rows.add(r);
        }
        _logo = p.logoUrl;
        _hero = p.heroUrl;
        final (x, y) = parseHeroPos(p.heroPos);
        _posX = x;
        _posY = y;
        _sister = p.sisterStoreId;
        // 配色只開給公版（修改清單 #54）；兩家店的訂位頁照舊黑金，存檔也不送這一格
        _theme = AppConfig.selfSignup ? p.theme : null;
        _loading = false;
        _start = _snap();
      });
    } catch (e) {
      if (mounted && _loading) setState(() => _loadError = friendlyError(e));
    }
  }

  String? _url(String? path) => bookingAssetUrl(path,
      supabaseUrl: AppConfig.supabaseUrl, bookBase: _bookBase);

  /// 預覽用的圖：剛選的（還沒存）優先，其次資料庫裡的
  ImageProvider? _image(PickedImage? picked, String? path, bool removed) {
    if (picked != null) return MemoryImage(picked.bytes);
    if (removed) return null;
    final bytes = AppScope.of(context).repo.localBookingAsset(path);
    if (bytes != null) return MemoryImage(bytes);
    final u = _url(path);
    return u == null ? null : NetworkImage(u);
  }

  Future<void> _pick(String kind) async {
    setState(() => _error = null);
    try {
      final img = await pickBrandImage(kind);
      if (img == null || !mounted) return;
      setState(() {
        if (kind == 'logo') {
          _newLogo = img;
          _removeLogo = false;
        } else {
          _newHero = img;
          _removeHero = false;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Map<String, String> _collect(
          TextEditingController Function(_LangFields f) pick) =>
      {
        for (final l in _langs) l: pick(_fields[l]!).text,
      };

  String? _check() {
    if (_fields['zh']!.title.text.trim().isEmpty &&
        widget.settings.displayName.trim().isEmpty) {
      return '請填中文大標';
    }
    final m = _minSpend.text.trim();
    if (m.isNotEmpty) {
      final v = int.tryParse(m);
      if (v == null || v < 1 || v > 100000) return '低消金額要是 1～100000 的整數，或留白';
    }
    for (final (i, r) in _rows.indexed) {
      if (r.label['zh']!.text.trim().isEmpty &&
          _langs.any((l) => r.text[l]!.text.trim().isNotEmpty)) {
        return '資訊卡第 ${i + 1} 列要有中文標題';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final bad = _check();
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    final uploaded = <String>[];
    try {
      // 先把新的圖傳上去（資料庫會檢查圖真的存在），再存資料
      var logo = _removeLogo ? null : _logo;
      var hero = _removeHero ? null : _hero;
      if (_newLogo != null) {
        logo = await repo.uploadBookingAsset(
            store, 'logo', _newLogo!.bytes, _newLogo!.contentType);
        uploaded.add(logo);
      }
      if (_newHero != null) {
        hero = await repo.uploadBookingAsset(
            store, 'hero', _newHero!.bytes, _newHero!.contentType);
        uploaded.add(hero);
      }
      final p = BookingProfile(
        langs: [
          for (final l in BookingProfile.langsAll)
            if (_langs.contains(l)) l
        ],
        title: _collect((f) => f.title),
        shortName: _collect((f) => f.shortName),
        intro: _collect((f) => f.intro),
        address: _collect((f) => f.address),
        directions: _collect((f) => f.directions),
        minSpend: int.tryParse(_minSpend.text.trim()),
        minSpendText: {
          for (final e in _collect((f) => f.minText).entries) e.key: minTextForSave(e.value),
        },
        infoRows: [
          for (final r in _rows)
            BookingInfoRow(
              label: {for (final l in _langs) l: r.label[l]!.text},
              text: {for (final l in _langs) l: r.text[l]!.text},
            ),
        ],
        logoUrl: logo,
        heroUrl: hero,
        heroPos: hero == null ? null : heroPosText(_posX, _posY),
        sisterStoreId: _sister,
        theme: _theme,
      );
      await repo.saveBookingProfile(store, p);
      // 公版：換了 logo，手機桌面的圖示也跟著換（之後加到桌面的就是新的）
      if (mounted && logo != _orig.logoUrl) unawaited(syncHomeIcon(repo, AppScope.of(context).current, force: true));
      // 換掉的舊圖（自己上傳的）順手刪掉；內建的圖不動
      for (final old in [_orig.logoUrl, _orig.heroUrl]) {
        if (isUploadedBookingAsset(old) && old != logo && old != hero) {
          await repo.deleteBookingAsset(old!);
        }
      }
      if (!mounted) return;
      setState(() {
        _orig = p;
        _logo = logo;
        _hero = hero;
        _newLogo = _newHero = null;
        _removeLogo = _removeHero = false;
        _saving = false;
        _start = _snap();
      });
      // 從開店設定進來的：直接回去，由開店設定說存好了（提示條才會在它的按鈕列上面）
      if (widget.returnAfterSave) {
        Navigator.of(context).pop(true);
        return;
      }
      showMessage(context, '已儲存訂位頁，客人重新整理就看得到', above: _saveKey);
    } catch (e) {
      for (final u in uploaded) {
        await repo.deleteBookingAsset(u); // 存檔失敗：剛傳的圖不要留著占名額
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: settingsTitle('訂位頁的樣子')),
        body: ErrorView(message: _loadError!, onRetry: _load),
      );
    }
    if (_loading) {
      return Scaffold(
          appBar: AppBar(title: settingsTitle('訂位頁的樣子')),
          body: const Center(child: CircularProgressIndicator()));
    }
    final langs = [
      for (final l in BookingProfile.langsAll)
        if (_langs.contains(l)) l
    ];
    if (!_langs.contains(_tab)) {
      _tab = 'zh';
    }
    return UnsavedGuard(dirty: () => _snap() != _start, busy: _saving, child: Scaffold(
      appBar: AppBar(title: settingsTitle('訂位頁的樣子')),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _preview(),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                // 跟訂位管理的「訂位頁連結」同一個網址（示範版開示範訂位頁；Codex 審查）
                onPressed: () => openExternal(reservationPageUrl(widget.settings.slug)),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('打開客人看到的訂位頁（存檔後才會更新）'),
              ),
            ),
            const SizedBox(height: 8),
            _imagesCard(),
            if (_theme != null) ...[
              const SizedBox(height: 12),
              _themeCard(),
            ],
            const SizedBox(height: 12),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('語言',
                        style: TextStyle(
                            fontSize: AppType.title,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text('中文固定開啟。',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final l in BookingProfile.langsAll)
                        SelectChip(
                          label: Text(BookingProfile.langNames[l]!),
                          selected: _langs.contains(l),
                          // 中文一定開著（資料庫也要求），點了不會關掉
                          onSelected: (v) => setState(() =>
                              l == 'zh' ? null : (v ? _langs.add(l) : _langs.remove(l))),
                        ),
                    ]),
                  ]),
            ),
            const SizedBox(height: 12),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Expanded(
                          child: Text('文字',
                              style: TextStyle(
                                  fontSize: AppType.title,
                                  fontWeight: FontWeight.w600))),
                      if (langs.length > 1)
                        SegmentedButton<String>(
                          segments: [
                            for (final l in langs)
                              ButtonSegment(
                                  value: l,
                                  label: Text(BookingProfile.langNames[l]!))
                          ],
                          selected: {_tab},
                          showSelectedIcon: false,
                          onSelectionChanged: (s) =>
                              setState(() => _tab = s.first),
                        ),
                    ]),
                    const SizedBox(height: 12),
                    ..._textFields(_tab),
                  ]),
            ),
            const SizedBox(height: 12),
            _rowsCard(),
            if (_sisters.isNotEmpty) ...[
              const SizedBox(height: 12),
              _sisterCard(),
            ],
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!,
                    style: TextStyle(
                        color: AppColors.bad, fontSize: AppType.body)),
              ),
            FilledButton(
              key: _saveKey, // 提示條浮在「儲存」上面（showMessage 的 above）
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
              child: Text(_saving ? '儲存中…' : '儲存'),
            ),
          ]),
    ));
  }

  /// 訂位頁最上面那一塊的樣子（封面照＋logo＋大標），照目前填的內容即時顯示。
  /// 介紹不在這裡：訂位頁本身不顯示，只出現在另一家店的姊妹店卡片上（Codex P2）
  Widget _preview() {
    final hero = _image(_newHero, _hero, _removeHero);
    final logo = _image(_newLogo, _logo, _removeLogo);
    final f = _fields[_tab]!;
    final title = f.title.text.trim().isNotEmpty
        ? f.title.text.trim()
        : (_fields['zh']!.title.text.trim().isNotEmpty
            ? _fields['zh']!.title.text.trim()
            : widget.settings.displayName);
    final look = _bookingLook(_theme);
    // 公版：還沒放封面照時矮一點、加框、寫一句（原本是一大塊跟背景同色的黑，像沒載入；操作驗收 2026-12-22）
    final bare = AppConfig.selfSignup && hero == null;
    return Container(
      foregroundDecoration: bare
          ? BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(16))
          : null,
      child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: bare ? 16 / 6.5 : 16 / 10,
        child: Stack(fit: StackFit.expand, children: [
          if (hero != null)
            Image(
              image: hero,
              fit: BoxFit.cover,
              alignment: Alignment(_posX * 2 - 1, _posY * 2 - 1),
              errorBuilder: (_, __, ___) =>
                  ColoredBox(color: look.bg),
            )
          else
            ColoredBox(color: look.bg),
          // 照片上蓋一層訂位頁的底色（米白配色蓋淺色、字用深色；其他配色蓋深色、字用白色）
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [look.bg.withValues(alpha: hero == null ? 0 : 0.1), look.bg.withValues(alpha: hero == null ? 0 : 0.85)],
                stops: const [0.35, 1],
              ),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 16,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (logo != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Image(
                        image: logo,
                        height: 56,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: look.ink,
                          fontSize: AppType.heading,
                          fontWeight: FontWeight.w700,
                          height: 1.25)),
                  if (bare)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('放一張封面照，客人一打開就看得到店的樣子',
                          style: TextStyle(color: look.ink.withValues(alpha: 0.7), fontSize: AppType.small)),
                    ),
                ]),
          ),
          Positioned(
            top: 10,
            right: 10,
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: const Color(0x99000000),
                  borderRadius: BorderRadius.circular(999)),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text('預覽',
                    style: TextStyle(
                        color: Colors.white, fontSize: AppType.caption)),
              ),
            ),
          ),
        ]),
      ),
    ));
  }

  /// 訂位頁配色（ops 0214，修改清單 #54）：四種，點了上面的預覽跟著換，存檔後客人的訂位頁才換
  Widget _themeCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('配色', style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          // 四種排成一列（手機 390 寬也放得下，不會剩一個掉到下一行）
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Row(children: [
              for (final (i, t) in BookingProfile.themes.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: _themeOption(t)),
              ],
            ]),
          ),
        ]),
      );

  Widget _themeOption(String t) {
    final look = _bookingLook(t);
    final on = _theme == t;
    return Semantics(
      selected: on,
      button: true,
      label: '配色：${BookingProfile.themeNames[t]}',
      child: InkWell(
        key: Key('booking-theme-$t'),
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: _saving ? null : () => setState(() => _theme = t),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: on ? AppColors.primary : AppColors.line, width: on ? 2 : 1),
          ),
          child: Column(children: [
            // 小縮圖：底色、一張卡片、一顆主色按鈕
            Container(
              height: 56,
              decoration: BoxDecoration(color: look.bg, borderRadius: BorderRadius.circular(AppRadius.sm)),
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(height: 14, decoration: BoxDecoration(color: look.card, borderRadius: BorderRadius.circular(4))),
                const Spacer(),
                Container(height: 12, decoration: BoxDecoration(color: look.accent, borderRadius: BorderRadius.circular(999))),
              ]),
            ),
            const SizedBox(height: 6),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (on) Icon(Icons.check, size: 14, color: AppColors.primary),
              Flexible(
                child: Text(BookingProfile.themeNames[t]!,
                    maxLines: 1,
                    overflow: TextOverflow.visible,
                    softWrap: false,
                    style: TextStyle(fontSize: AppType.small, fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _imagesCard() {
    final hasHero = _image(_newHero, _hero, _removeHero) != null;
    Widget row(String kind, String title, String note, ImageProvider? img,
            VoidCallback? onRemove) =>
        Row(children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
                color: AppColors.cardHigh,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line)),
            clipBehavior: Clip.antiAlias,
            child: img == null
                ? Icon(Icons.image_outlined, color: AppColors.muted)
                : Image(
                    image: img,
                    fit: kind == 'logo' ? BoxFit.contain : BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.broken_image_outlined)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: AppType.body, fontWeight: FontWeight.w600)),
              Text(note,
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.caption)),
            ]),
          ),
          TextButton(
              onPressed: _saving ? null : () => _pick(kind),
              child: Text(img == null ? '選圖' : '換圖')),
          if (onRemove != null)
            IconButton(
                onPressed: _saving ? null : onRemove,
                tooltip: '拿掉',
                icon: const Icon(Icons.close)),
        ]);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('圖片',
            style: TextStyle(
                fontSize: AppType.title, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        row(
            'logo',
            'Logo',
            '去背的 PNG 最好看；沒有就只顯示店名',
            _image(_newLogo, _logo, _removeLogo),
            _image(_newLogo, _logo, _removeLogo) == null
                ? null
                : () => setState(() {
                      _newLogo = null;
                      _removeLogo = true;
                    })),
        const SizedBox(height: 12),
        row(
            'hero',
            '封面照',
            '橫的照片，至少 1600 像素寬',
            _image(_newHero, _hero, _removeHero),
            !hasHero
                ? null
                : () => setState(() {
                      _newHero = null;
                      _removeHero = true;
                    })),
        if (hasHero) ...[
          const SizedBox(height: 12),
          Text('封面照取景（拖拉看上面的預覽）',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          Row(children: [
            const SizedBox(
                width: 44,
                child: Text('左右', style: TextStyle(fontSize: AppType.small))),
            Expanded(
                child: Slider(
                    value: _posX, onChanged: (v) => setState(() => _posX = v))),
          ]),
          Row(children: [
            const SizedBox(
                width: 44,
                child: Text('上下', style: TextStyle(fontSize: AppType.small))),
            Expanded(
                child: Slider(
                    value: _posY, onChanged: (v) => setState(() => _posY = v))),
          ]),
        ],
      ]),
    );
  }

  List<Widget> _textFields(String l) {
    final f = _fields[l]!;
    final zh = l == 'zh';
    void touch(_) => setState(() {});
    // 掌櫃只有一個店名（老闆 2026-12-15）：中文的大標、簡稱不在這裡改——大標用店名、簡稱在「店家資料」。
    // 以前填過中文大標的照樣看得到，可以清掉改用店名
    final saasZh = AppConfig.selfSignup && zh;
    // 中文的大標、簡稱就是店名：店長不能改（ops 0374），不放這兩格
    final owner = widget.membership.role == Role.owner;
    return [
      if (owner ? !saasZh || f.title.text.trim().isNotEmpty : !zh)
      TextField(
        controller: f.title,
        maxLength: 40,
        onChanged: touch,
        decoration: InputDecoration(
            labelText: '大標',
            hintText: zh ? widget.settings.displayName : null,
            helperText: saasZh ? '清空就用店名' : zh ? '空白＝用訂位設定的店名' : null,
            helperMaxLines: 2),
      ),
      // 簡稱、一句話介紹只出現在另一家店的姊妹店卡片上：只有一家店（沒有可以設的姊妹店、也沒設過）就不顯示
      // （試用報告 2026-12-02：只有一家店的店家用不到這兩欄）
      if (_sisters.isNotEmpty || _sister != null) ...[
        if (owner ? !saasZh : !zh)
        TextField(
            controller: f.shortName,
            maxLength: 40,
            decoration: const InputDecoration(labelText: '簡稱（姊妹店卡片上用；空白＝大標）')),
        TextField(
            controller: f.intro,
            maxLength: 80,
            decoration: const InputDecoration(labelText: '一句話介紹（僅限姊妹店卡片）')),
      ],
      if (!zh) ...[
        TextField(
            controller: f.address,
            maxLength: 120,
            decoration: const InputDecoration(labelText: '地址（這個語言）')),
        TextField(
            controller: f.directions,
            maxLength: 120,
            decoration: const InputDecoration(labelText: '交通說明（這個語言）')),
      ] else
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(owner ? '中文地址與電話請到「店家資料」修改。' : '店名、中文地址與電話由老闆在「店家資料」修改。',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ),
      if (zh)
        NumberField(
          controller: _minSpend,
          // 只收數字，打了字母、小數點會說為什麼（試用報告 2026-12-02：可以打中文、英文字母）
          maxDigits: 6,
          grouping: false,
          negative: '低消不能打負號',
          onChanged: touch,
          decoration: const InputDecoration(labelText: '低消金額（每人；空白＝不顯示低消）'),
        ),
      const SizedBox(height: 8),
      TextField(
        controller: f.minText,
        maxLength: 200,
        minLines: 2,
        maxLines: 4,
        onChanged: touch,
        // 試用報告 2026-12-02：照「換成金額」寫成「每人低消 {amount} 元」，客人看到「每人低消 每人 150 元 元」
        decoration: InputDecoration(
          labelText: '低消說明',
          helperText: '寫$_amountMark的地方會換成整句「${_amountText(l, int.tryParse(_minSpend.text.trim()) ?? 800)}」，前後不用再寫「每人」「元」',
          helperMaxLines: 3,
        ),
      ),
      // 手機鍵盤打不出〔〕：按一下放到游標的位置（不搶走欄位的游標，放完可以接著打）
      Align(
        alignment: Alignment.centerLeft,
        child: ExcludeFocus(
          child: TextButton.icon(
            onPressed: () {
              _insertAtCursor(f.minText, _amountMark, max: 200);
              touch('');
            },
            icon: const Icon(Icons.add, size: 18),
            label: const Text('放入$_amountMark'),
          ),
        ),
      ),
      if (f.minText.text.trim().isNotEmpty) _minSample(l, f.minText.text.trim()),
    ];
  }

  /// 編輯畫面上 {amount} 的寫法
  static const _amountMark = minAmountMark;

  /// 在游標的位置放入文字（沒有游標就放最後；放了會超過字數就不放）
  static void _insertAtCursor(TextEditingController c, String text, {required int max}) {
    final v = c.value;
    final sel = v.selection;
    final start = sel.isValid ? sel.start : v.text.length;
    final end = sel.isValid ? sel.end : v.text.length;
    final t = v.text.replaceRange(start, end, text);
    if (t.length > max) return;
    c.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: start + text.length));
  }

  /// {amount} 換成的整句（同訂位頁 i18n.js 的 minAmount、確認信）
  static String _amountText(String l, int n) =>
      switch (l) { 'en' => 'NT\$$n per person.', 'ja' => 'お一人様 $n 元', _ => '每人 $n 元' };

  /// 寫成「每人低消 {amount} 元」這種：{amount} 本來就有「每人」「元」，會重複
  static final _dupAmount = {
    'zh': RegExp(r'每人[^\n{〔]{0,8}(\{amount\}|〔金額〕)|(\{amount\}|〔金額〕)\s*元'),
    'ja': RegExp(r'お一人様[^\n{〔]{0,8}(\{amount\}|〔金額〕)|(\{amount\}|〔金額〕)\s*(元|円)'),
    'en': RegExp(r'(NT\$|\$)\s*(\{amount\}|〔金額〕)|(\{amount\}|〔金額〕)\s*(per person|/person)', caseSensitive: false),
  };

  /// 客人在訂位頁上看到的低消說明（{amount} 換成金額，同訂位頁 i18n.js 的 minAmount）
  Widget _minSample(String l, String text) {
    final n = int.tryParse(_minSpend.text.trim());
    final amount = n == null ? '（沒填金額）' : _amountText(l, n);
    final dup = _dupAmount[l]?.hasMatch(text) ?? false;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('客人看到', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        const SizedBox(height: 2),
        Text(text.replaceAll('{amount}', amount).replaceAll(_amountMark, amount),
            style: const TextStyle(fontSize: AppType.small, height: 1.5)),
        if (dup) ...[
          const SizedBox(height: 4),
          Text('「每人」「元」重複了：$_amountMark已經包含整句金額，把前後的「每人」「元」拿掉就好',
              style: TextStyle(color: AppColors.warn, fontSize: AppType.caption, height: 1.45)),
        ],
      ]),
    );
  }

  Widget _rowsCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(
                child: Text('資訊卡',
                    style: TextStyle(
                        fontSize: AppType.title, fontWeight: FontWeight.w600))),
            if (_rows.length < 8)
              TextButton.icon(
                onPressed: () => setState(() => _rows.add(_RowFields())),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新增一列'),
              ),
          ]),
          Text(
              AppConfig.selfSignup
                  // 公版：營業時間那一列跟著「營業時間與公休」自動寫（ops 0221，掌櫃功能測試 #8）
                  ? '${BookingProfile.langNames[_tab]}・最多 8 列。'
                      '「營業時間」會與「營業時間與公休」同步。'
                  : '${BookingProfile.langNames[_tab]}・最多 8 列，例如營業時間、注意事項。',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          for (final (i, r) in _rows.indexed) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
              decoration: BoxDecoration(
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: r.label[_tab],
                      maxLength: 12,
                      decoration: InputDecoration(
                          labelText: _tab == 'zh' ? '標題（中文必填）' : '標題'),
                    ),
                  ),
                  IconButton(
                    tooltip: '刪除這一列',
                    onPressed: () =>
                        setState(() => _rows.removeAt(i).dispose()),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ]),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextField(
                      controller: r.text[_tab],
                      maxLength: 300,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(labelText: '內容')),
                ),
              ]),
            ),
          ],
        ]),
      );

  Widget _sisterCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('姊妹店',
              style: TextStyle(
                  fontSize: AppType.title, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('訂位頁會顯示姊妹店，滿額時推薦客人改訂該店。',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            initialValue: _sister,
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('不顯示')),
              // 老闆設的那家店，這個人不是那邊的店長：照樣列出來，存檔時才不會不見
              if (_orig.sisterStoreId case final was? when !_sisters.any((m) => m.storeId == was))
                DropdownMenuItem<String?>(value: was, child: const Text('照原本設的那家店')),
              for (final m in _sisters)
                DropdownMenuItem<String?>(
                    value: m.storeId, child: Text(m.storeName)),
            ],
            onChanged: (v) => setState(() => _sister = v),
          ),
        ]),
      );
}

/// 讓測試用：把剛選的圖換成指定內容（不經過瀏覽器的選檔視窗）
@visibleForTesting
PickedImage testPickedImage(Uint8List bytes, [String type = 'image/png']) =>
    PickedImage(bytes, type);

/// 訂位頁四種配色在 App 裡預覽用的顏色（跟 tool/book/style.css 最下面「訂位頁配色」那段一致）
({Color bg, Color card, Color ink, Color accent}) _bookingLook(String? t) => switch (t) {
      'light' => (bg: const Color(0xFFF4EFE6), card: const Color(0xFFFCF9F3), ink: const Color(0xFF1E1B16), accent: const Color(0xFF7D5E24)),
      'forest' => (bg: const Color(0xFF111A16), card: const Color(0xFF19251F), ink: const Color(0xFFEEF0EA), accent: const Color(0xFFCDBF98)),
      'wine' => (bg: const Color(0xFF170D10), card: const Color(0xFF211317), ink: const Color(0xFFF3E9E6), accent: const Color(0xFFD9B38C)),
      _ => (bg: const Color(0xFF0A0A09), card: const Color(0xFF13120F), ink: const Color(0xFFF2EEE6), accent: const Color(0xFFD3B16E)),
    };
