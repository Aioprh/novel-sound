import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../services/fanqie_auth_store.dart';
import '../home/home_design.dart';

/// 「我的」页的番茄账号卡片：未登录时提供登录入口，已登录时显示状态并
/// 可退出登录。
///
/// 登录走官方 WebView（[FanqieAuthStore.login]），登录态变化通过
/// [FanqieAuthStore.loggedIn] 通知，卡片无需父级刷新即可同步。
class FanqieAccountCard extends StatefulWidget {
  const FanqieAccountCard({super.key});

  @override
  State<FanqieAccountCard> createState() => _FanqieAccountCardState();
}

class _FanqieAccountCardState extends State<FanqieAccountCard> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // 触发一次缓存读取，让 loggedIn 反映磁盘上已保存的登录态。
    unawaited(FanqieAuthStore.instance.cachedCookie());
  }

  Future<void> _login() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FanqieAuthStore.instance.login();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FanqieAuthStore.instance.logout();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: FanqieAuthStore.instance.loggedIn,
      builder: (context, loggedIn, _) {
        return Container(
          key: const ValueKey('mine-fanqie-account'),
          padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.line, width: 0.8),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: loggedIn
                      ? palette.accentText.withValues(alpha: 0.12)
                      : palette.soft,
                ),
                child: Icon(
                  LucideIcons.user_round,
                  size: 22,
                  color: loggedIn ? palette.accentText : palette.muted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '番茄账号',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      loggedIn
                          ? '已登录 · 可发段评、评论与同步账号书架'
                          : '登录后可发段评、评论与同步账号书架',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: palette.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (loggedIn)
                OutlinedButton(
                  onPressed: _busy ? null : () => unawaited(_logout()),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('退出'),
                )
              else
                FilledButton(
                  onPressed: _busy ? null : () => unawaited(_login()),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: Text(_busy ? '登录中' : '登录'),
                ),
            ],
          ),
        );
      },
    );
  }
}
