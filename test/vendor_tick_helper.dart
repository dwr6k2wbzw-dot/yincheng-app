import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/data/vendor_ticks.dart';

/// 測試用：把那個月的月結廠商都勾成「已核對」（ops 0342 起逐家打勾，原本是整月開關）
Future<void> tickVendors(Repository repo, Membership m, DateTime month) async {
  final service = VendorCheckService(repo: repo, membership: m, month: month);
  await service.tick(VendorTicks(await service.vendors()).rows, true);
}
