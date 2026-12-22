// ChatGPT 驗收報告（2026-12-11，ZG-01～12）：不用畫面的部分
// ZG-01 到期只有一個按得到的做法（聯絡開通）；ZG-02 點到變灰按鈕的那句話；ZG-03 點開過的那則不算未讀（ops 0246）。
// 畫面的部分在 zg_report_screen_test.dart（要用瀏覽器跑）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/subscription.dart';

const _ended = SubscriptionStatus(managed: true, status: 'trial', access: 'readonly');

void main() {
  test('ZG-01 線上付款還沒開放：標題列、方案頁都寫「聯絡開通」，不寫付款後馬上恢復', () {
    expect(selfPayOpen, isFalse);
    expect(subscriptionBannerAction(_ended), '聯絡開通');
    expect(resumeText, '聯絡我們開通後馬上恢復'); // 方案頁寫完整的；標題列那條只寫現在怎樣，做法在右邊那顆按鈕（操作驗收 2026-12-22）
    expect(subscriptionBanner(_ended, owner: true)!.text, isNot(contains('付款後馬上恢復')));
  });

  test('ZG-01 資料庫擋下來的訊息（寫「付款後馬上恢復」）換成聯絡開通', () {
    final e = Exception(
        'PostgrestException(message: READONLY：試用已經結束或還沒付款，現在只能看、不能新增或修改。到「方案與付款」付款後馬上恢復。, code: 42501)');
    expect(friendlyError(e), '試用已經結束或還沒付款，現在只能看、不能新增或修改。到「方案與付款」聯絡我們開通。');
  });

  test('ZG-02 點到變灰按鈕的提示，開頭跟資料庫的一樣（老闆會多一顆「方案與付款」）', () {
    for (final s in [
      _ended,
      const SubscriptionStatus(managed: true, status: 'trial', access: 'suspended'),
      const SubscriptionStatus(managed: true, status: 'active', access: 'readonly', closing: true),
    ]) {
      expect(isReadOnlyMessage(readOnlyNotice(s)), isTrue, reason: readOnlyNotice(s));
    }
  });

  test('ZG-03 點開過的那則不算未讀，其他照舊', () {
    final a = AppNotification(id: 1, kind: 'handover', title: 'a', actorName: '', createdAt: DateTime(2026, 12, 10));
    final b = AppNotification(id: 2, kind: 'handover', title: 'b', actorName: '', createdAt: DateTime(2026, 12, 10));
    final f = NotificationFeed([a, b], null, readAt: {1: DateTime(2026, 12, 10, 1)});
    expect(f.isUnread(a), isFalse);
    expect(f.isUnread(b), isTrue);
    expect(f.unreadCount, 1);
    // 班表通知併進同一則、時間往後：比點開的時間新，再算未讀（Codex P2）
    final later = AppNotification(id: 1, kind: 'schedule', title: 'a', actorName: '', createdAt: DateTime(2026, 12, 10, 2));
    expect(NotificationFeed([later], null, readAt: {1: DateTime(2026, 12, 10, 1)}).isUnread(later), isTrue);
  });

  test('ZG-08 前台工作台：客人電話遮住中間', () {
    expect(maskPhone('0912-345-678'), '0912-***-678');
    expect(maskPhone('02 2555 1234'), '0225-***-234');
    expect(maskPhone('123'), '***');
    expect(maskPhone(''), '');
  });
}
