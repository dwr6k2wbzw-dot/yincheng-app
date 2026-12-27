import 'package:flutter/material.dart';

import '../theme.dart';

/// TextField 的 buildCounter：平常不寫字數，打滿了才說。貼進來太長的，後面會被切掉，要讓人知道（GPT 驗收 PQ27-09）
Widget? nameLimitCounter(BuildContext context, {required int currentLength, required int? maxLength, required bool isFocused}) =>
    maxLength == null || currentLength < maxLength
        ? null
        : Text('已經 $maxLength 字，再長的放不進來', style: TextStyle(color: AppColors.warn, fontSize: AppType.small));
