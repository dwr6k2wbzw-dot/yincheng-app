import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/clock.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 需求單（ops 0149、0267，公版）：跟小燈說、按「送出」的都在這裡，平台在後台回覆的狀態（收到／排進待辦／先不做／做好了）
/// 和說明也寫在這裡，會跳小鈴鐺。自己寫的「許願單」老闆 2026-12-15 拿掉，這一頁剩下的按鈕 12-25 拿掉（寫了沒有人看得到）。
/// 只有公版那一份（SELF_SIGNUP）有入口；只有老闆、店長看得到。
class PlatformWishesScreen extends StatefulWidget {
  const PlatformWishesScreen({super.key, required this.membership, this.openId});
  final Membership membership;

  /// 從小鈴鐺點進來的：讀到之後直接打開那一張
  final String? openId;
  @override
  State<PlatformWishesScreen> createState() => _PlatformWishesScreenState();
}

class _PlatformWishesScreenState extends State<PlatformWishesScreen> {
  List<PlatformWish>? _items;
  String? _error;
  bool _started = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final items = await _repo.platformWishes(_store);
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
      });
      if (_autoOpened) return;
      _autoOpened = true;
      if (items.where((w) => w.id == widget.openId).firstOrNull case final w?) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _open(w);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    }
  }

  bool _autoOpened = false;

  void _open(PlatformWish w) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.card,
        builder: (s) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.92,
          builder: (s, ctl) => ListView(
            controller: ctl,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              if (w.isTicket) ...[
                WishTicketTags(wish: w),
                const SizedBox(height: 8),
              ],
              Text(
                w.title,
                style: const TextStyle(
                  fontSize: AppType.heading,
                  fontWeight: AppFont.heading,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  WishStatusChip(status: w.status),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _meta(w),
                      style: TextStyle(
                        color: AppColors.muted,
                        fontSize: AppType.small,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SelectableText(
                w.body,
                style: const TextStyle(fontSize: AppType.body, height: 1.6),
              ),
              if (w.reply != null) ...[
                const SizedBox(height: 20),
                _ReplyBlock(wish: w),
              ],
            ],
          ),
        ),
      );

  static String _meta(PlatformWish w) =>
      '${w.authorName.isEmpty ? '' : '${w.authorName}・'}${DateFormat('M/d HH:mm').format(toTaipei(w.createdAt))}';

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('需求單')),
      body: _error != null && items == null
          ? ErrorView(message: _error!, onRetry: _load)
          : items == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    // 清單短、還沒送過的時候也要能下拉更新（Codex P2）
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '想要新功能、哪裡壞掉了，跟小燈說',
                              style: TextStyle(
                                fontSize: AppType.title,
                                fontWeight: AppFont.heading,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '小燈會幫你寫好，你按「送出」的都在這裡。每一張都會有人看，回覆了會跳通知。',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 56),
                          child: Column(
                            children: [
                              Icon(
                                Icons.assignment_outlined,
                                size: 40,
                                color: AppColors.muted,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                '還沒有送過需求單',
                                style: TextStyle(color: AppColors.muted),
                              ),
                            ],
                          ),
                        ),
                      for (final w in items) ...[
                        _WishCard(
                            wish: w, meta: _meta(w), onTap: () => _open(w)),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
    );
  }
}

class _WishCard extends StatelessWidget {
  const _WishCard({
    required this.wish,
    required this.meta,
    required this.onTap,
  });
  final PlatformWish wish;
  final String meta;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: onTap,
          child: SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (wish.isTicket) ...[
                  WishTicketTags(wish: wish),
                  const SizedBox(height: 8),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        wish.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.title,
                          fontWeight: AppFont.heading,
                          color: wish.status == PlatformWishStatus.declined
                              ? AppColors.muted
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    WishStatusChip(status: wish.status),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  wish.body.replaceAll(RegExp(r'\s*\n+\s*'), ' '), // 卡片上把換行併成一行，才不會空一大格
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5,
                  ),
                ),
                if (wish.reply != null) ...[
                  const SizedBox(height: 12),
                  _ReplyBlock(wish: wish, compact: true),
                ],
                const SizedBox(height: 10),
                Text(
                  meta,
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.caption,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// 平台回覆：左邊一條細線，像信件裡的引用
class _ReplyBlock extends StatelessWidget {
  const _ReplyBlock({required this.wish, this.compact = false});
  final PlatformWish wish;
  final bool compact;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: AppColors.primary.withValues(alpha: 0.7),
              width: 2,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '平台回覆${wish.repliedAt == null ? '' : '・${DateFormat('M/d').format(toTaipei(wish.repliedAt!))}'}',
              style: TextStyle(
                color: AppColors.primary,
                fontSize: AppType.caption,
                fontWeight: AppFont.label,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              wish.reply!,
              maxLines: compact ? 3 : null,
              overflow: compact ? TextOverflow.ellipsis : null,
              style: TextStyle(
                fontSize: compact ? AppType.small : AppType.body,
                height: 1.55,
              ),
            ),
          ],
        ),
      );
}

/// 「需求單・功能／問題」，有分頁再寫在哪一頁；以前自己寫的許願單不顯示
class WishTicketTags extends StatelessWidget {
  const WishTicketTags({super.key, required this.wish});
  final PlatformWish wish;
  @override
  Widget build(BuildContext context) {
    final tag = wishTicketTag(wish);
    if (tag == null) return const SizedBox.shrink();
    Widget chip(String text, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            border: Border.all(color: color.withValues(alpha: 0.5)),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(text,
              style: TextStyle(fontSize: AppType.caption, color: color)),
        );
    return Wrap(spacing: 6, runSpacing: 6, children: [
      chip(tag, wish.kind == wishKindBug ? AppColors.bad : AppColors.primary),
      if (wish.screen != null) chip(wish.screen!, AppColors.muted),
    ]);
  }
}

class WishStatusChip extends StatelessWidget {
  const WishStatusChip({super.key, required this.status});
  final PlatformWishStatus status;
  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      PlatformWishStatus.done => AppColors.good,
      PlatformWishStatus.planned => AppColors.primary,
      PlatformWishStatus.declined => AppColors.muted,
      PlatformWishStatus.received => AppColors.warn,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        platformWishStatusLabel(status),
        style: TextStyle(fontSize: AppType.caption, color: color),
      ),
    );
  }
}
