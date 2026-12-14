/// Online bookshelf: sign in to Fanqie with the official login window, then
/// browse the account's cloud novels and add any of them to the local shelf.
///
/// Reading/credentials stay read-only: only the official WebView collects the
/// session, and only the white-listed bookshelf endpoint is called. Adding a
/// book uses the same local shelf store the backup/import flow uses.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/fanqie_auth_store.dart';
import '../services/online_shelf_service.dart';
import '../services/shelf_store.dart';
import '../widgets/shelf/shelf_cover_image.dart';

class OnlineShelfPage extends StatefulWidget {
  const OnlineShelfPage({super.key});

  @override
  State<OnlineShelfPage> createState() => _OnlineShelfPageState();
}

class _OnlineShelfPageState extends State<OnlineShelfPage> {
  OnlineShelfResult? _result;
  bool _loading = false;
  String? _error;
  bool? _loggedIn;
  final Set<String> _adding = {};
  final Set<String> _added = {};

  @override
  void initState() {
    super.initState();
    unawaited(_checkLogin());
  }

  Future<void> _checkLogin() async {
    final logged = await FanqieAuthStore.instance.isLoggedIn;
    if (!mounted) return;
    setState(() => _loggedIn = logged);
    if (logged) unawaited(_fetch());
  }

  Future<void> _login() async {
    setState(() => _error = null);
    final cookie = await FanqieAuthStore.instance.login();
    if (!mounted) return;
    if (cookie == null) {
      setState(() => _loggedIn = false);
      return;
    }
    setState(() => _loggedIn = true);
    await _fetch();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await OnlineShelfService.instance.fetch();
      if (!mounted) return;
      setState(() {
        _result = result;
        _loading = false;
        if (result == null) _loggedIn = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '书架加载失败，请重试';
      });
    }
  }

  Future<void> _logout() async {
    await FanqieAuthStore.instance.logout();
    if (!mounted) return;
    setState(() {
      _loggedIn = false;
      _result = null;
      _added.clear();
    });
  }

  Future<void> _addToShelf(OnlineShelfBook book) async {
    if (_adding.contains(book.id) || _added.contains(book.id)) return;
    if (!ShelfStore.instance.isReady) {
      _toast('书架尚未就绪，请稍后重试');
      return;
    }
    setState(() => _adding.add(book.id));
    try {
      await ShelfStore.instance.mergeFanqie([
        ShelfRecord(
          item: MediaItem(
            id: book.id,
            title: book.displayTitle,
            cover: book.cover,
            author: book.author,
            ep: '',
            kind: 'book',
            badge: '',
          ),
          addedAt: DateTime.fromMillisecondsSinceEpoch(
            book.time > 0 ? book.time : DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _adding.remove(book.id);
        _added.add(book.id);
      });
      _toast('已加入书架');
    } catch (_) {
      if (!mounted) return;
      setState(() => _adding.remove(book.id));
      _toast('加入书架失败');
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('番茄账号书架'),
        actions: [
          if (_loggedIn == true)
            IconButton(
              tooltip: '退出登录',
              onPressed: () => unawaited(_logout()),
              icon: const Icon(LucideIcons.log_out),
            ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_loggedIn == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loggedIn == false) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.user_round,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              const Text(
                '登录番茄账号',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                '在官方页面完成登录后，即可查看并加入账号云端书架的作品。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => unawaited(_login()),
                child: const Text('登录番茄'),
              ),
            ],
          ),
        ),
      );
    }
    if (_loading && _result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!),
            TextButton(
              onPressed: () => unawaited(_fetch()),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    final books = _result?.books ?? const <OnlineShelfBook>[];
    if (books.isEmpty) {
      return RefreshIndicator(
        onRefresh: () async => _fetch(),
        child: ListView(
          children: const [
            SizedBox(height: 120),
            Center(child: Text('账号书架暂无小说作品')),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () async => _fetch(),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        itemCount: books.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) => _bookTile(books[index]),
      ),
    );
  }

  Widget _bookTile(OnlineShelfBook book) {
    final added = _added.contains(book.id);
    final adding = _adding.contains(book.id);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ShelfCoverImage(
              item: MediaItem(
                id: book.id,
                title: book.displayTitle,
                cover: book.cover,
                author: book.author,
                ep: '',
                kind: 'book',
                badge: '',
              ),
              width: 56,
              height: 76,
              fallback: Container(
                color: Colors.grey.shade300,
                alignment: Alignment.center,
                child: const Icon(Icons.book, color: Colors.grey),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    book.author.isEmpty ? '作者未知' : book.author,
                    maxLines: 1,
                    style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: added || adding
                  ? null
                  : () => unawaited(_addToShelf(book)),
              child: Text(
                added ? '已加入' : (adding ? '加入中' : '加入书架'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
