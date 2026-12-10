// Codex 補審（2026-12-11，#412／#413／#414）：示範通知的已讀不跑到別家店、別則
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';

void main() {
  test('示範版：點開一家店的通知，另一家店同樣那種通知照舊未讀；同一則重讀 id 不變', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    final yc = await repo.notifications('yc');
    final xc = await repo.notifications('xc');
    final schedYc = yc.items.firstWhere((n) => n.kind == 'schedule');
    final schedXc = xc.items.firstWhere((n) => n.kind == 'schedule');
    expect(schedYc.id, isNot(schedXc.id));
    await repo.markNotificationRead(schedYc.id);
    expect((await repo.notifications('yc')).isUnread(schedYc), isFalse);
    expect((await repo.notifications('xc')).isUnread(schedXc), isTrue);
    expect((await repo.notifications('yc')).items.firstWhere((n) => n.kind == 'schedule').id, schedYc.id);
  });
}
