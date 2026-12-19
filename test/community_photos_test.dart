import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/screens/community_photos.dart';
import 'package:yincheng_ops/services/community_photo_pick_codec.dart';
import 'package:yincheng_ops/theme.dart';

Uint8List _pixel() => base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=');

CommunityPost _post({bool hidden = false, int count = 1, bool left = false}) => CommunityPost(
    id: 'post',
    category: 'news',
    title: '週末合作',
    body: '一起辦活動',
    status: 'open',
    createdAt: DateTime(2026, 12, 19),
    mine: false,
    store: CommunityStoreRef(name: '示範茶屋', left: left),
    hidden: hidden,
    photoCount: count);

class _Api extends CommunityApi {
  final calls = <String>[];
  bool blocked = false;
  Completer<List<Uint8List>>? pending;

  @override
  Future<List<Uint8List>> postPhotos(String storeId, String postId) async {
    calls.add('$storeId/$postId');
    if (blocked) throw StateError('private detail should never be displayed');
    return pending?.future ?? Future.value([_pixel()]);
  }
}

Widget _host(Widget child, {double width = 350}) =>
    MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: Center(child: SizedBox(width: width, child: child))));

void main() {
  testWidgets('只有提供示範圖的空白草稿可以直接試用，且選取時使用獨立副本', (t) async {
    final sample = _pixel();
    var photos = <Uint8List>[];
    Widget picker(Uint8List? image) => _host(StatefulBuilder(
        builder: (context, update) => CommunityPhotoPicker(
            photos: photos,
            samplePhoto: image,
            onChanged: (v) => update(() => photos = v),
            onBusy: (_) {},
            disabled: false,
            pick: (_) => fail('試用不應開啟相簿'))));
    final use = find.byKey(const Key('community-photo-sample'));
    await t.pumpWidget(picker(null));
    expect(use, findsNothing);
    await t.pumpWidget(picker(sample));
    await t.tap(use);
    await t.pumpAndSettle();
    expect(photos.single, orderedEquals(sample));
    expect(identical(photos.single, sample), isFalse);
    expect(use, findsNothing);
    await t.tap(find.byKey(const Key('community-photo-remove-0')));
    await t.pumpAndSettle();
    expect(use, findsOneWidget);
  });

  test('選檔檢查讀取長寬，拒絕 SVG、網址及解碼前可見的過大來源', () {
    validateCommunityPhoto(_pixel());
    final large = _pixel();
    ByteData.sublistView(large).setUint32(16, 22000);
    for (final bytes in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('<svg width="10" height="10"></svg>')),
      Uint8List.fromList(utf8.encode('https://example.com/example.png')),
      large,
    ]) {
      expect(() => validateCommunityPhoto(bytes), throwsFormatException);
    }
  });

  test('JPEG 保留影像標頭和像素，去除註解和定位資訊', () {
    final clean = [
      0xff,
      0xd8,
      0xff,
      0xc0,
      0,
      11,
      8,
      0,
      1,
      0,
      1,
      1,
      1,
      0x11,
      0,
      0xff,
      0xda,
      0,
      8,
      1,
      1,
      0,
      0,
      63,
      0,
      0x7f,
      0xff,
      0xd9,
    ];
    final dirty = Uint8List.fromList([
      0xff,
      0xd8,
      0xff,
      0xe1,
      0,
      9,
      ...'ExifGPS'.codeUnits,
      0xff,
      0xfe,
      0,
      5,
      ...'abc'.codeUnits,
      ...clean.skip(2),
    ]);
    validateCommunityPhoto(dirty);
    expect(cleanCommunityJpeg(dirty), orderedEquals(clean));
    expect(() => cleanCommunityJpeg(Uint8List.fromList(dirty.sublist(0, 20))), throwsFormatException);
  });

  testWidgets('選 3 張後可以換封面、預覽、移除，達上限就不能再加', (t) async {
    final first = _pixel(), second = _pixel(), third = _pixel();
    final busy = <bool>[];
    var photos = <Uint8List>[];
    await t.pumpWidget(_host(StatefulBuilder(
      builder: (context, update) => CommunityPhotoPicker(
        photos: photos,
        onChanged: (v) => update(() => photos = v),
        onBusy: busy.add,
        disabled: false,
        pick: (slots) async {
          expect(slots, 3);
          return [first, second, third];
        },
      ),
    )));
    final add = find.byKey(const Key('community-photo-add'));
    await t.tap(add);
    await t.pumpAndSettle();
    expect(busy, [true, false]);
    expect(photos, [first, second, third]);
    expect(find.text('已選滿 3 張'), findsOneWidget);
    await t.tap(find.byKey(const Key('community-photo-cover-2')));
    await t.pumpAndSettle();
    expect(photos, [third, first, second]);
    await t.tapAt(t.getCenter(find.byType(Image).first));
    await t.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    await t.tap(find.byTooltip('下一張'));
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    await t.tap(find.byTooltip('關閉照片'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('community-photo-remove-1')));
    await t.pumpAndSettle();
    expect(photos, [third, second]);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('取消或格式失敗不改動草稿，恢復送出按鈕，不顯示技術錯誤', (t) async {
    final busy = <bool>[];
    int tries = 0;
    await t.pumpWidget(_host(
        CommunityPhotoPicker(
          photos: [_pixel()],
          onChanged: (_) => fail('不應修改原稿'),
          onBusy: busy.add,
          disabled: false,
          pick: (remaining) async {
            expect(remaining, 2);
            if (tries++ == 0) return [];
            throw StateError('private detail');
          },
        ),
        width: 258));
    for (int i = 0; i < 2; i++) {
      await t.tap(find.byKey(const Key('community-photo-add')));
      await t.pumpAndSettle();
    }
    expect(busy, [true, false, true, false]);
    expect(find.textContaining('無法開啟照片'), findsOneWidget);
    expect(find.textContaining('private detail'), findsNothing);
  });

  testWidgets('選檔視窗沒有傳回結果時可手動取消，晚到的照片不會覆蓋下一次選取', (t) async {
    final first = Completer<List<Uint8List>>();
    final second = Completer<List<Uint8List>>();
    final busy = <bool>[];
    final saved = <Uint8List>[];
    final image = _pixel();
    var calls = 0;
    await t.pumpWidget(_host(
        CommunityPhotoPicker(
          photos: const [],
          onChanged: saved.addAll,
          onBusy: busy.add,
          disabled: false,
          pick: (_) => calls++ == 0 ? first.future : second.future,
        ),
        width: 266));
    final add = find.byKey(const Key('community-photo-add'));
    await t.tap(add);
    await t.pump();
    await t.tap(find.byKey(const Key('community-photo-cancel')));
    await t.pumpAndSettle();
    await t.tap(add);
    await t.pump();
    first.complete([_pixel()]);
    await t.pump();
    expect(saved, isEmpty);
    expect(busy, [true, false, true]);
    second.complete([image]);
    await t.pumpAndSettle();
    expect(saved, [image]);
    expect(busy, [true, false, true, false]);
    expect(t.takeException(), isNull);
  });

  testWidgets('關閉選圖元件後丟棄延遲回來的錯誤，不更新已關閉的畫面', (t) async {
    final old = Completer<List<Uint8List>>();
    await t.pumpWidget(_host(
        CommunityPhotoPicker(photos: const [], onChanged: (_) => fail('已關閉'), onBusy: (_) {}, disabled: false, pick: (_) => old.future)));
    await t.tap(find.byKey(const Key('community-photo-add')));
    await t.pump();
    await t.pumpWidget(const SizedBox.shrink());
    old.completeError(const FormatException('late error'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('隱藏、離開和純文字貼文不讀照片，換店後忽略舊請求', (t) async {
    final api = _Api();
    Widget gallery(String store, CommunityPost p) => _host(CommunityPhotoGallery(api: api, storeId: store, post: p));
    for (final p in [_post(count: 0), _post(hidden: true), _post(left: true)]) {
      await t.pumpWidget(gallery('A', p));
    }
    expect(api.calls, isEmpty);
    final oldRequest = api.pending = Completer<List<Uint8List>>();
    await t.pumpWidget(gallery('A', _post()));
    api.pending = null;
    api.blocked = true;
    await t.pumpWidget(gallery('B', _post()));
    oldRequest.complete([_pixel()]);
    await t.pumpAndSettle();
    expect(api.calls, ['A/post', 'B/post']);
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('private detail'), findsNothing);
    api.blocked = false;
    await t.tap(find.byKey(const Key('community-photo-retry')));
    await t.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(api.calls.last, 'B/post');
  });

  testWidgets('開大圖前再驗權限，下架後清掉照片與覆蓋層', (t) async {
    final api = _Api();
    Widget gallery({bool hidden = false}) =>
        _host(CommunityPhotoGallery(api: api, storeId: 'A', post: _post(hidden: hidden), compact: true));
    await t.pumpWidget(gallery());
    await t.pumpAndSettle();
    await t.tap(find.byType(Image));
    await t.pumpAndSettle();
    expect(api.calls, ['A/post', 'A/post']);
    expect(find.byTooltip('關閉照片'), findsOneWidget);
    await t.pumpWidget(gallery(hidden: true));
    await t.pumpAndSettle();
    expect(find.byTooltip('關閉照片'), findsNothing);
    expect(find.byType(Image), findsNothing);
    await t.pumpWidget(gallery());
    await t.pumpAndSettle();
    api.blocked = true;
    await t.tap(find.byType(Image));
    await t.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.byTooltip('關閉照片'), findsNothing);
  });
}
