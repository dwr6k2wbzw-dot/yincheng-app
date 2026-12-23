// 點單的日結及總覽共同格式
import 'package:flutter/material.dart' show DateUtils;

import '../data/pos.dart';
import 'format.dart';

/// 時間「07:42」
String timeText(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 取餐號每個營業日重新編排。清單和確認畫面都標出同一組建單、收款資訊。
String posRefundIdentity(PosOrder o) {
  final created = o.createdAt;
  final paid = o.paidAt;
  return [
    '建單 ${dateText(created)} ${timeText(created)}',
    if (!DateUtils.isSameDay(created, o.bizDate)) '建單營業日 ${dateText(o.bizDate)}',
    if (paid != null) '收款 ${dateText(paid)} ${timeText(paid)}'
    else if (o.paidBizDate != null) '收款營業日 ${dateText(o.paidBizDate!)}',
  ].join('・');
}

/// 今日新單按建單日算，今日已收按收款日算。看不到金額的人連有沒有跨日收款也不顯示。
String posTodaySummary(int count, int paid, {required bool money}) {
  if (count == 0 && (!money || paid == 0)) return '今天還沒有點單';
  // 今天退的（含昨天的單）比收的多：寫淨收，跟點進去的大字一樣
  return '$count 張單${money ? '・${paid < 0 ? '淨收' : '已收'} ${ntd(paid)}' : ''}';
}
