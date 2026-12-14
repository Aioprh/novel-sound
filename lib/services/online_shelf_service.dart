/// Online bookshelf: reads the signed-in reader's cloud shelf through the
/// same white-listed, read-only account endpoint the import flow uses, and
/// projects it into display records. It never downloads chapter text and never
/// mutates the account.
///
/// The shelf response is parsed by [FanqieLibraryImport] — the same parser the
/// backup/import flow uses — so online display and offline import agree on
/// which records are novels and how titles/covers/authors are extracted.
library;

import '../models/fanqie_library_import.dart';
import 'api_client.dart';
import 'fanqie_auth_store.dart';

class OnlineShelfBook {
  const OnlineShelfBook({
    required this.id,
    required this.title,
    required this.cover,
    required this.author,
    required this.time,
  });

  final String id;
  final String title;
  final String cover;
  final String author;

  /// Last-read timestamp in milliseconds (0 when absent).
  final int time;

  String get displayTitle => title.trim().isEmpty ? '未命名作品' : title;
}

class OnlineShelfResult {
  const OnlineShelfResult({
    required this.books,
    required this.fetchedAt,
  });

  final List<OnlineShelfBook> books;
  final DateTime fetchedAt;

  bool get isEmpty => books.isEmpty;
}

class OnlineShelfService {
  OnlineShelfService._();

  static final OnlineShelfService instance = OnlineShelfService._();

  /// Pulls the first page of the cloud shelf. Returns an empty result when no
  /// session is present (the caller decides whether to prompt for login).
  Future<OnlineShelfResult?> fetch() async {
    final cookie = await FanqieAuthStore.instance.cachedCookie();
    if (cookie == null) return null;
    return fetchWithCookie(cookie);
  }

  /// Pulls with an explicit cookie — used right after a fresh login.
  Future<OnlineShelfResult> fetchWithCookie(String cookie) async {
    final response = await ApiClient.instance.fanqieLibraryResource(
      cookie: cookie,
      resource: 'shelf_list',
    );
    final parser = FanqieLibraryImport();
    parser.addSource({
      'resource': 'shelf_list',
      'status': 'received',
      'payload': response['payload'] ?? response,
    });
    final books = <OnlineShelfBook>[];
    for (final record in parser.shelfRecords) {
      final id = record['id'];
      if (id is! String || id.isEmpty) continue;
      books.add(
        OnlineShelfBook(
          id: id,
          title: '${record['title'] ?? ''}',
          cover: '${record['cover'] ?? ''}',
          author: '${record['author'] ?? ''}',
          time: record['time'] is int ? record['time'] as int : 0,
        ),
      );
    }
    books.sort((a, b) => b.time.compareTo(a.time));
    return OnlineShelfResult(
      books: List.unmodifiable(books),
      fetchedAt: DateTime.now(),
    );
  }
}
