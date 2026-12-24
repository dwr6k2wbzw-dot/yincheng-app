import 'package:flutter/material.dart';

import '../theme.dart';

/// 選從哪天到哪天（第 5 批 A-10：過年連休一次選好）；只有一天就同一天點兩下。
/// 平板、電腦上原本會整個螢幕，收成中間一塊
Future<DateTimeRange?> pickDayRange(BuildContext context, {required DateTime first, required DateTime last, required String help}) =>
    showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      helpText: '$help（只有一天就點兩下）',
      saveText: '選好了',
      builder: (c, picker) {
        final size = MediaQuery.sizeOf(c), theme = Theme.of(c);
        // 「2026年12月31日 – 2027年1月2日」原本的字級在手機上會被截掉後半段
        final child = Theme(
          data: theme.copyWith(
              datePickerTheme: theme.datePickerTheme.copyWith(
                  rangePickerHeaderHeadlineStyle: AppFont.base.copyWith(fontSize: AppType.body, fontWeight: AppFont.heading, fontFeatures: tabular))),
          child: picker!,
        );
        if (size.width < 600) return child;
        return Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: SizedBox(width: 440, height: size.height < 700 ? size.height - 40 : 640, child: child),
          ),
        );
      },
    );
