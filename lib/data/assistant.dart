/// AI 助理（ops 0180，老闆 2026-12-01）：誰能用——老闆、店長（資料庫的 assistant_claim 也只允許這兩種）。
/// 查資料一律用使用者自己的身分，所以店長只查得到店長在 App 看得到的。
library;

import 'models.dart';

bool canUseAssistant(Membership m) => m.role == Role.owner || m.role == Role.manager;
