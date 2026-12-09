// 公版正式上線整理（2026-12-09）：沒開通的雲端服務，右上角 ⋯ 不列「信箱與雲端」；只問一次。
// more_screen 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/saas_ready_test.dart
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/cloud_links.dart';
import 'package:yincheng_ops/screens/more_screen.dart';

void main() {
  test('雲端服務都沒開通：不列；問過一次就不再問', () async {
    var asked = 0;
    Future<CloudProviders> none() async {
      asked++;
      return CloudProviders.none;
    }

    expect(cloudAvailable.value, isNull);
    await ensureCloudAvailable(none);
    expect(cloudAvailable.value, isFalse);
    await ensureCloudAvailable(none);
    expect(asked, 1);
  });
}
