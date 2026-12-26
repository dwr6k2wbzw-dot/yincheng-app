import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/booking_profile.dart';
import '../data/home_icon_settings.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/brand_image.dart';
import '../services/home_icon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/settings_path.dart';
import '../widgets/unsaved_guard.dart';

/// 桌面用的圖和底色獨立儲存，不更動訂位頁，也不要求先開通訂位。
class HomeIconScreen extends StatefulWidget {
  const HomeIconScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<HomeIconScreen> createState() => _HomeIconScreenState();
}

class _HomeIconScreenState extends State<HomeIconScreen> {
  // 圖片輸出的固定色值，與使用者目前選的深淺色介面無關。
  static const _colors = <String?, String>{
    null: '自動',
    '#FFFFFF': '白色',
    '#F6F0E5': '米色',
    '#173C43': '深綠',
    '#181818': '黑色',
  };
  HomeIconSettings? _saved;
  String? _shared, _custom, _bg, _error;
  PickedImage? _picked;
  Uint8List? _image;
  bool _loading = true, _saving = false, _drawing = false, _picking = false;
  int _request = 0;
  bool _stale = false;

  String get _store => widget.membership.storeId;
  bool get _hasCustom => _picked != null || _custom != null;
  bool get _hasImage => _hasCustom || _shared != null;
  bool get _dirty =>
      _picked != null ||
      _custom != _saved?.logoUrl ||
      _bg != _saved?.background;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final repo = AppScope.of(context).repo;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = await repo.homeIconSettings(_store);
      final booking = await repo.bookingProfile(_store);
      if (!mounted) return;
      setState(() {
        _stale = false;
        _picked = null;
        _saved = settings;
        _custom = settings.logoUrl;
        _shared = const HomeIconSettings().source(booking);
        _bg = settings.background;
        _loading = false;
      });
      await _draw();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  Future<void> _draw() async {
    final id = ++_request;
    final file = _picked;
    final url = file == null
        ? homeIconUrl(AppScope.of(context).repo, _custom ?? _shared)
        : imageDataUrl(file.bytes, file.contentType);
    setState(() {
      _drawing = url != null;
      _error = null;
      _image = null;
    });
    if (url == null) return;
    try {
      final bytes = await previewHomeIcon(url, _bg);
      if (mounted && id == _request) setState(() => _image = bytes);
    } catch (_) {
      if (mounted && id == _request) setState(() => _error = '看不到圖案，請重試或換一張圖');
    } finally {
      if (mounted && id == _request) setState(() => _drawing = false);
    }
  }

  Future<void> _pick() async {
    setState(() => _picking = true);
    try {
      final img = await pickBrandImage('logo');
      if (!mounted || img == null) return;
      _picked = img;
      await _draw();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final state = AppScope.of(context);
    final repo = state.repo;
    final original = _saved!;
    final file = _picked;
    String? uploaded;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (file != null) {
        uploaded = await repo.uploadBookingAsset(
            _store, 'logo', file.bytes, file.contentType);
      }
      final saved = await repo.saveHomeIcon(_store,
          logoUrl: uploaded ?? _custom,
          background: _bg,
          version: original.version);
      uploaded = null; // 已提交，後續清舊圖或預覽失敗也不能刪掉新圖
      final old = original.logoUrl;
      if (isUploadedBookingAsset(old) &&
          old != saved.logoUrl &&
          old != _shared) {
        repo.deleteBookingAsset(old!).ignore();
      }
      if (state.current?.storeId == _store) {
        syncHomeIcon(repo, state.current, force: true).ignore();
      }
      if (!mounted) return;
      setState(() {
        _saved = saved;
        _custom = saved.logoUrl;
        _picked = null;
      });
      showMessage(context, '已儲存桌面圖示，已經加過的請刪掉重新加一次');
    } catch (e) {
      if (uploaded != null) repo.deleteBookingAsset(uploaded).ignore();
      if (mounted) {
        setState(() {
          _stale = e is StaleWrite;
          _error = _stale ? '桌面圖示剛被改過。重新載入後，請再選一次圖片和底色。' : friendlyError(e);
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // 這些提示沒有展開按鈕，窄螢幕也要能看完。
  Widget _notice(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Text(text,
            style: TextStyle(
                color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
      );

  @override
  Widget build(BuildContext context) {
    final m = widget.membership;
    final canEdit = !_stale && mayEditHomeIcon(m) && _saved?.available == true;
    final busy = _saving || _picking;
    final name = AppScope.of(context)
            .memberships
            .where((s) => s.storeId == _store)
            .firstOrNull
            ?.storeName ??
        m.storeName;
    return UnsavedGuard(
      dirty: () => _dirty,
      busy: _saving,
      child: Scaffold(
        appBar: AppBar(title: settingsTitle('桌面圖示')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_saved != null) ...[
                    SectionCard(
                        child: Column(children: [
                      const Text('加入桌面時的預覽'),
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: SizedBox.square(
                            dimension: 96,
                            child: _drawing
                                ? const Center(
                                    child: CircularProgressIndicator())
                                : _image != null
                                    ? Image.memory(_image!,
                                        key: const Key('home-icon-preview'))
                                    : _hasImage
                                        ? const Icon(
                                            Icons.broken_image_outlined)
                                        : Image.network(
                                            Uri.base
                                                .resolve(
                                                    'icons/zg-touch-180.png')
                                                .toString(),
                                            errorBuilder: (_, __, ___) =>
                                                Image.asset(
                                                    'assets/logos/zhangdeng.png'))),
                      ),
                      const SizedBox(height: 8),
                      Text(name,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 12),
                      Text(
                          _hasCustom
                              ? '使用桌面專用圖，不影響訂位頁'
                              : _shared != null
                                  ? '沿用訂位頁 Logo'
                                  : '尚未上傳 Logo，會使用掌燈圖示',
                          style: TextStyle(color: AppColors.muted),
                          textAlign: TextAlign.center),
                    ])),
                    const SizedBox(height: 12),
                    if (canEdit) ...[
                      OutlinedButton.icon(
                          key: const Key('home-icon-pick'),
                          onPressed: busy ? null : _pick,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: Text(_hasCustom ? '更換桌面專用圖' : '上傳桌面專用圖')),
                      if (_hasCustom)
                        TextButton(
                          key: const Key('home-icon-reset'),
                          onPressed: busy
                              ? null
                              : () {
                                  _picked = null;
                                  _custom = null;
                                  _bg = null;
                                  _draw();
                                },
                          child:
                              Text(_shared != null ? '改用訂位頁 Logo' : '恢復掌燈圖示'),
                        ),
                      if (_hasImage) ...[
                        const SizedBox(height: 12),
                        const Text('圖示底色',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        Wrap(spacing: 8, children: [
                          for (final color in _colors.entries)
                            ChoiceChip(
                              label: Text(color.value),
                              selected: _bg == color.key,
                              onSelected: busy
                                  ? null
                                  : (_) {
                                      _bg = color.key;
                                      _draw();
                                    },
                            ),
                        ]),
                      ],
                      const SizedBox(height: 8),
                      _notice('上傳的圖可透過網址公開瀏覽。請用正方形圖，把文字留在中間。系統會自動去掉透明留白。'),
                    ] else if (_saved!.available == false)
                      _notice('目前沿用訂位頁 Logo，暫時無法另存桌面圖示。'),
                    _notice('改名或換圖後，請刪掉桌面上的舊圖示，再重新加一次。不同手機會顯示圓形或圓角。'),
                  ],
                  if (_error != null) ...[
                    Text(_error!, style: TextStyle(color: AppColors.bad)),
                    TextButton(
                        onPressed: busy
                            ? null
                            : _saved == null || _stale
                                ? _load
                                : _draw,
                        child: Text(_stale ? '重新載入' : '重試')),
                  ],
                  if (canEdit)
                    FilledButton(
                      key: const Key('home-icon-save'),
                      onPressed: busy ||
                              !_dirty ||
                              _drawing ||
                              (_hasImage && _image == null)
                          ? null
                          : _save,
                      child: Text(_saving ? '儲存中…' : '儲存桌面圖示'),
                    ),
                ],
              ),
      ),
    );
  }
}
