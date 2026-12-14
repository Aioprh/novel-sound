/// 番茄别名书名表。
///
/// 番茄会按渠道/版本给部分书改名，而搜索、目录、网页接口仍返回旧书名。
/// 资源 `assets/book_aliases.json` 维护 `bid -> { name, also[] }`：
/// 搜索时用别名命中并置顶，界面上优先展示别名；也用于把带标点的长书名
/// 按标点切出第一段作为实际搜索词（整串很难被搜索接口召回）。
///
/// 上游搜索索引可能仍按旧书名，直接用新别名搜不到时由搜索页按命中 bid
/// 拉详情补进结果（见 `SearchPage._injectAliasHits`）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

class BookAlias {
  BookAlias._();

  static final BookAlias instance = BookAlias._();

  final Map<String, List<String>> _names = {};
  Future<void>? _loading;

  /// 是否已经加载过别名表（未加载时所有查询安全地退化为空）。
  bool get isLoaded => _names.isNotEmpty;

  Future<void> ensureLoaded() {
    if (_names.isNotEmpty) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString('assets/book_aliases.json');
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final bid = '${entry.key}'.trim();
        final value = entry.value;
        if (bid.isEmpty || value is! Map) continue;
        final names = <String>[];
        final name = '${value['name'] ?? ''}'.trim();
        if (name.isNotEmpty) names.add(name);
        final also = value['also'];
        if (also is List) {
          for (final item in also) {
            final text = '$item'.trim();
            if (text.isNotEmpty && !names.contains(text)) names.add(text);
          }
        }
        if (names.isNotEmpty) _names[bid] = names;
      }
    } catch (_) {
      // 别名表只是锦上添花，读不到就按接口原名显示。
    }
  }

  /// 当前别名书名；没有别名时返回空串。
  String name(String? bid) {
    final names = _names[(bid ?? '').trim()];
    return names == null || names.isEmpty ? '' : names.first;
  }

  /// 别名表中名称命中该关键词的所有 bid（按表内顺序）。
  List<String> bidsMatching(String keyword) {
    final result = <String>[];
    for (final entry in _names.entries) {
      if (matchesNames(entry.value, keyword)) result.add(entry.key);
    }
    return result;
  }

  /// 关键词是否命中某本书的别名（标点拆分后任一段命中即算）。
  bool matches(String? bid, String keyword) {
    final names = _names[(bid ?? '').trim()];
    if (names == null) return false;
    return matchesNames(names, keyword);
  }

  /// 纯函数版本，便于测试。
  static bool matchesNames(Iterable<String> names, String keyword) {
    final k = norm(keyword);
    if (k.isEmpty) return false;
    final parts = k.split(' ');
    for (final name in names) {
      final x = norm(name);
      if (x.isEmpty) continue;
      if (x.contains(k) || k.contains(x)) return true;
      for (final p in parts) {
        if (p.length >= 2 && x.contains(p)) return true;
      }
    }
    return false;
  }

  /// 搜索词规范化：全角/半角标点转空格，压掉连续空白。
  static String norm(String? value) {
    if (value == null) return '';
    final buffer = StringBuffer();
    const punctuations = {'？', '?', '！', '!', '，', ',', '。', '.', '、', '；', ';', '：',
      '“', '”', '"', '《', '》', '（', '）', '(', ')', '—', '-', '·'};
    for (final rune in value.runes) {
      final ch = String.fromCharCode(rune);
      buffer.write(punctuations.contains(ch) ? ' ' : ch);
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 长书名被标点切成长句时，搜索接口难以召回；取第一段作为实际搜索词。
  static String queryOf(String? raw) {
    final text = raw ?? '';
    final n = norm(text);
    if (n.isEmpty) return text.trim();
    final sp = n.indexOf(' ');
    if (sp > 1) return n.substring(0, sp);
    return n;
  }
}
