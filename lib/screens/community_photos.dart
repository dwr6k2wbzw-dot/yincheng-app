import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/community.dart';
import '../services/community_photo_pick.dart';
import '../theme.dart';

/// 照片只存在這篇貼文的草稿，按送出才會和文字一起提交。
class CommunityPhotoPicker extends StatefulWidget {
  const CommunityPhotoPicker({
    super.key,
    required this.photos,
    required this.onChanged,
    required this.onBusy,
    required this.disabled,
    this.samplePhoto,
    this.pick,
  });

  final List<Uint8List> photos;
  final ValueChanged<List<Uint8List>> onChanged;
  final ValueChanged<bool> onBusy;
  final bool disabled;
  final Uint8List? samplePhoto;
  final Future<List<Uint8List>> Function(int remaining)? pick;

  @override
  State<CommunityPhotoPicker> createState() => _CommunityPhotoPickerState();
}

class _CommunityPhotoPickerState extends State<CommunityPhotoPicker> {
  Completer<void>? _pending;
  bool get _picking => _pending != null;

  void _cancel() {
    final handle = _pending;
    if (handle == null) return;
    setState(() => _pending = null);
    handle.complete();
    widget.onBusy(false);
  }

  @override
  void dispose() {
    _pending?.complete();
    _pending = null;
    super.dispose();
  }

  String? _error;

  Future<void> _add() async {
    final left = 3 - widget.photos.length;
    if (_picking || widget.disabled || left <= 0) return;
    final handle = Completer<void>();
    bool active() => mounted && identical(_pending, handle);
    setState(() {
      _pending = handle;
      _error = null;
    });
    widget.onBusy(true);
    try {
      final picked = await (widget.pick?.call(left) ?? pickCommunityPhotos(left, cancel: handle.future));
      if (!active() || picked.isEmpty) return;
      if (picked.length + widget.photos.length > 3) throw const FormatException('每篇最多 3 張照片。');
      widget.onChanged([...widget.photos, ...picked]);
    } on FormatException catch (e) {
      if (active()) setState(() => _error = e.message);
    } catch (_) {
      if (active()) setState(() => _error = '無法開啟照片。請選擇 JPG、PNG 或 WebP 再試一次。');
    } finally {
      if (active()) {
        setState(() => _pending = null);
        widget.onBusy(false);
      }
    }
  }

  void _change(int index, {required bool cover}) {
    final photos = [...widget.photos];
    final photo = photos.removeAt(index);
    if (cover) photos.insert(0, photo);
    setState(() => _error = null);
    widget.onChanged(photos);
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    final busy = _picking || widget.disabled;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('community-photo-add'),
            onPressed: busy || photos.length >= 3 ? null : _add,
            icon: _picking
                ? const SizedBox.square(dimension: 17, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.add_photo_alternate_outlined, size: 20),
            label: Text(_picking
                ? '處理照片中…'
                : photos.length >= 3
                    ? '已選滿 3 張'
                    : '加入照片'),
          ),
        ),
        const SizedBox(width: 14),
        Text('${photos.length} / 3', style: TextStyle(color: AppColors.muted, fontFeatures: tabular, fontSize: AppType.small)),
      ]),
      if (widget.samplePhoto != null && photos.isEmpty && !_picking)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('community-photo-sample'),
            onPressed: busy
                ? null
                : () {
                    setState(() => _error = null);
                    widget.onChanged([Uint8List.fromList(widget.samplePhoto!)]);
                  },
            icon: const Icon(Icons.image_outlined, size: 18),
            label: const Text('試用範例照片'),
          ),
        ),
      if (_picking)
        Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
                key: const Key('community-photo-cancel'),
                icon: const Icon(Icons.close, size: 17),
                label: const Text('取消選取'),
                onPressed: _cancel)),
      if (photos.isNotEmpty) ...[
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, constraints) {
          // 窄螢幕仍保留按鈕觸控範圍，大字模式可自動換行。
          final columns = constraints.maxWidth < 288 || MediaQuery.textScalerOf(context).scale(12) > 16 ? 2 : 3;
          final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
          return Wrap(spacing: 8, runSpacing: 6, children: [
            for (int i = 0; i < photos.length; i++)
              SizedBox(
                  width: width,
                  child: Column(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: Stack(fit: StackFit.expand, children: [
                          _PhotoTile(
                            bytes: photos[i],
                            label: '預覽第 ${i + 1} 張照片',
                            onTap: () => _preview(context, photos, i),
                          ),
                          Positioned(
                            top: 0,
                            right: 0,
                            child: IconButton(
                              key: Key('community-photo-remove-$i'),
                              tooltip: '移除第 ${i + 1} 張照片',
                              onPressed: busy ? null : () => _change(i, cover: false),
                              icon: const DecoratedBox(
                                decoration: BoxDecoration(color: Color(0xbd10100f), shape: BoxShape.circle),
                                child: Padding(
                                  padding: EdgeInsets.all(5),
                                  child: Icon(Icons.close, size: 17, color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ]),
                      ),
                    ),
                    if (photos.length > 1)
                      TextButton(
                        key: Key('community-photo-cover-$i'),
                        style: TextButton.styleFrom(padding: EdgeInsets.zero, disabledForegroundColor: AppColors.muted),
                        onPressed: busy || i == 0 ? null : () => _change(i, cover: true),
                        child: Text(i == 0 ? '封面' : '設為封面', style: const TextStyle(fontSize: AppType.caption)),
                      ),
                  ])),
          ]);
        }),
      ],
      if (_error != null)
        Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: AppColors.bad, fontSize: AppType.small))),
      const SizedBox(height: 4),
      Text(photos.isEmpty ? '最多 3 張，每張 20 MB 以內。支援 JPG、PNG、WebP。' : '照片會公開給商圈店家。請避開人臉、收據、訂位單與店內報表。',
          style: TextStyle(color: photos.isEmpty ? AppColors.muted : AppColors.warn, fontSize: AppType.caption, height: 1.5)),
    ]);
  }
}

/// 只在貼文進入列表的可見範圍時載入；換店、換文或隱藏都丟棄上一筆回應。
class CommunityPhotoGallery extends StatefulWidget {
  const CommunityPhotoGallery({
    super.key,
    required this.api,
    required this.storeId,
    required this.post,
    this.compact = false,
  });

  final CommunityApi api;
  final String storeId;
  final CommunityPost post;
  final bool compact;

  @override
  State<CommunityPhotoGallery> createState() => _CommunityPhotoGalleryState();
}

class _CommunityPhotoGalleryState extends State<CommunityPhotoGallery> with WidgetsBindingObserver {
  int _generation = 0;
  List<Uint8List>? _photos;
  bool _loading = false;
  bool _failed = false;
  DialogRoute<void>? _route;

  bool get _visible => widget.post.photoCount > 0 && !widget.post.hidden && !widget.post.store.left;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didUpdateWidget(CommunityPhotoGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storeId != widget.storeId ||
        oldWidget.post.id != widget.post.id ||
        oldWidget.post.photoCount != widget.post.photoCount ||
        oldWidget.post.hidden != widget.post.hidden ||
        oldWidget.post.store.left != widget.post.store.left ||
        oldWidget.api != widget.api) {
      _closeViewer();
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _visible) {
      _closeViewer();
      _load();
    }
  }

  void _closeViewer() {
    final route = _route;
    _route = null;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    _closeViewer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load({int? openAt}) async {
    final generation = ++_generation;
    setState(() {
      if (openAt == null) _photos = null;
      _loading = _visible;
      _failed = false;
    });
    if (!_visible) return;
    try {
      // 放大時也向原貼文驗證一次，避免從過期的動態卡片重開已下架照片。
      final photos = await widget.api.postPhotos(widget.storeId, widget.post.id);
      if (!mounted || generation != _generation) return;
      if (photos.isEmpty || photos.length > 3 || photos.any((photo) => photo.isEmpty)) throw const FormatException();
      setState(() {
        _photos = photos;
        _loading = false;
      });
      if (openAt != null && openAt < photos.length && ModalRoute.isCurrentOf(context) == true) {
        final route = DialogRoute<void>(context: context, builder: (_) => _PhotoViewer(photos: photos, initial: openAt));
        _route = route;
        await Navigator.of(context).push(route);
        if (_route == route) _route = null;
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _photos = null;
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    if (_failed) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('community-photo-retry'),
          onPressed: _load,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('目前看不到照片，重新載入'),
        ),
      );
    }
    final photos = _photos;
    Widget tile(int i) => _PhotoTile(
          bytes: photos![i],
          label: '放大第 ${i + 1} 張照片',
          onTap: () {
            if (!_loading) _load(openAt: i);
          },
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: AspectRatio(
        aspectRatio: widget.compact ? 2.05 : 1.5,
        child: ColoredBox(
          color: AppColors.cardHigh,
          child: Stack(fit: StackFit.expand, children: [
            if (photos != null)
              Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(flex: photos.length == 3 ? 2 : 1, child: tile(0)),
                if (photos.length > 1) ...[
                  const SizedBox(width: 3),
                  Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: tile(1)),
                    if (photos.length > 2) ...[const SizedBox(height: 3), Expanded(child: tile(2))],
                  ])),
                ],
              ]),
            if (_loading) const Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(minHeight: 2)),
          ]),
        ),
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.bytes, required this.label, required this.onTap});
  final Uint8List bytes;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        button: true,
        child: Material(
          color: AppColors.cardHigh,
          child: InkWell(
            onTap: onTap,
            child: _PhotoImage(bytes: bytes),
          ),
        ),
      );
}

/// Image.memory 預設會進入全域快取；卡片離開或照片替換後移除此圖片。
class _PhotoImage extends StatefulWidget {
  const _PhotoImage({required this.bytes, this.full = false});
  final Uint8List bytes;
  final bool full;
  @override
  State<_PhotoImage> createState() => _PhotoImageState();
}

class _PhotoImageState extends State<_PhotoImage> {
  @override
  void didUpdateWidget(_PhotoImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bytes != oldWidget.bytes) PaintingBinding.instance.imageCache.evict(MemoryImage(oldWidget.bytes));
  }

  @override
  void dispose() {
    PaintingBinding.instance.imageCache.evict(MemoryImage(widget.bytes));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image.memory(
        widget.bytes,
        fit: widget.full ? BoxFit.contain : BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image_outlined, color: AppColors.muted)),
      );
}

Future<void> _preview(BuildContext context, List<Uint8List> photos, int index) =>
    showDialog<void>(context: context, builder: (_) => _PhotoViewer(photos: photos, initial: index));

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({required this.photos, required this.initial});
  final List<Uint8List> photos;
  final int initial;
  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late int _index = widget.initial;
  late final PageController _pages = PageController(initialPage: _index);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
        backgroundColor: const Color(0xff0c0c0b),
        child: SafeArea(
          child: Column(children: [
            Row(children: [
              const SizedBox(width: 16),
              Expanded(
                  child:
                      Text('${_index + 1} / ${widget.photos.length}', style: const TextStyle(color: Colors.white, fontFeatures: tabular))),
              IconButton(tooltip: '關閉照片', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
            Expanded(
                child: PageView.builder(
              controller: _pages,
              itemCount: widget.photos.length,
              onPageChanged: (index) => setState(() => _index = index),
              itemBuilder: (context, i) => InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: SizedBox.expand(child: _PhotoImage(bytes: widget.photos[i], full: true)),
              ),
            )),
            if (widget.photos.length > 1)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(
                  tooltip: '上一張',
                  onPressed: _index == 0 ? null : () => _pages.previousPage(duration: AppMotion.fast, curve: AppMotion.curve),
                  color: Colors.white,
                  disabledColor: Colors.white30,
                  icon: const Icon(Icons.chevron_left),
                ),
                for (int i = 0; i < widget.photos.length; i++)
                  AnimatedContainer(
                    duration: AppMotion.fast,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _index ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _index ? const Color(0xffd3b16e) : Colors.white38,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                IconButton(
                  tooltip: '下一張',
                  onPressed:
                      _index == widget.photos.length - 1 ? null : () => _pages.nextPage(duration: AppMotion.fast, curve: AppMotion.curve),
                  color: Colors.white,
                  disabledColor: Colors.white30,
                  icon: const Icon(Icons.chevron_right),
                ),
              ]),
          ]),
        ),
      );
}
