import 'package:flutter/material.dart';

/// 選時間一律 24 小時制、一打開是兩格數字可以直接打（第二輪實測 13：訂位設定用上午／下午、別的地方是 24 小時制）。
/// 想用時鐘可以按左下角切換。
Future<TimeOfDay?> pickTime24(BuildContext context, TimeOfDay initial, {String? help}) => showTimePicker(
      context: context,
      initialTime: initial,
      helpText: help,
      initialEntryMode: TimePickerEntryMode.input,
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
