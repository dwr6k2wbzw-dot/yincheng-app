import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../data/vendor_check_service.dart';
import '../theme.dart';

/// 月結進度讀取失敗不應害薪資等其他頁面無法顯示，也不能拿空清單當作全部完成。
Future<List<Map<String, dynamic>>?> readVendorProgress(
    Repository repo, Membership? member, DateTime month) async {
  if (member == null) return null;
  try {
    return await VendorCheckService(repo: repo, membership: member, month: month).vendors();
  } catch (_) {
    return null;
  }
}

class VendorCheckLink extends StatelessWidget {
  const VendorCheckLink({super.key, required this.month, required this.onTap, this.notice = ''});
  final DateTime month;
  final VoidCallback onTap;
  final String notice;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 20,
      leading: Icon(Icons.fact_check_outlined, color: AppColors.primary),
      title: Text('月結對帳・${month.month} 月', style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(notice.isEmpty ? '查看進度、匯入帳單或逐張核對' : notice,
          style: TextStyle(color: notice.isEmpty ? AppColors.muted : AppColors.warn, fontSize: AppType.small)),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}
