/// Facade for paragraph-comment (段评) write actions used by the reader UI.
///
/// Keeps login handling and ApiClient plumbing out of the widgets: every call
/// ensures a signed-in cookie first (prompting the login window when needed),
/// then forwards to the account-bound social endpoints. Returns the raw result
/// map so callers can update local state; throws [ParagraphCommentWriteError]
/// with a user-facing message on any failure.
library;

import 'api_client.dart';
import 'fanqie_auth_store.dart';

class ParagraphCommentWriteError implements Exception {
  const ParagraphCommentWriteError(this.message, {this.needsLogin = false});
  final String message;
  final bool needsLogin;
  @override
  String toString() => message;
}

class ParagraphCommentWriter {
  ParagraphCommentWriter._();

  static final ParagraphCommentWriter instance = ParagraphCommentWriter._();

  /// Ensures a cookie or throws a login-required error.
  Future<String> _cookie({bool? dark, bool eink = false}) async {
    final cookie = await FanqieAuthStore.instance.requireCookie(
      dark: dark,
      eink: eink,
    );
    if (cookie == null) {
      throw const ParagraphCommentWriteError(
        '未登录或已取消登录',
        needsLogin: true,
      );
    }
    return cookie;
  }

  Future<Map<String, dynamic>> add({
    required String bookId,
    required String itemId,
    required int paraIndex,
    required String paraContent,
    required String text,
    bool? dark,
    bool eink = false,
  }) async {
    final cookie = await _cookie(dark: dark, eink: eink);
    return ApiClient.instance.addParagraphComment(
      cookie: cookie,
      bookId: bookId,
      itemId: itemId,
      paraIndex: paraIndex,
      paraContent: paraContent,
      text: text,
    );
  }

  Future<Map<String, dynamic>> reply({
    required String bookId,
    required String itemId,
    required String commentId,
    required String text,
    String replyToUserId = '',
    String replyToReplyId = '',
    bool? dark,
    bool eink = false,
  }) async {
    final cookie = await _cookie(dark: dark, eink: eink);
    return ApiClient.instance.replyParagraphComment(
      cookie: cookie,
      bookId: bookId,
      itemId: itemId,
      commentId: commentId,
      text: text,
      replyToUserId: replyToUserId,
      replyToReplyId: replyToReplyId,
    );
  }

  Future<Map<String, dynamic>> digg({
    required String bookId,
    required String commentId,
    required bool liked,
    bool isReply = false,
    bool isChapter = false,
    bool? dark,
    bool eink = false,
  }) async {
    final cookie = await _cookie(dark: dark, eink: eink);
    return ApiClient.instance.diggParagraphComment(
      cookie: cookie,
      bookId: bookId,
      commentId: commentId,
      liked: liked,
      isReply: isReply,
      isChapter: isChapter,
    );
  }

  Future<Map<String, dynamic>> delete({
    required String bookId,
    required String commentId,
    bool isReply = false,
    bool isChapter = false,
    bool? dark,
    bool eink = false,
  }) async {
    final cookie = await _cookie(dark: dark, eink: eink);
    return ApiClient.instance.deleteParagraphComment(
      cookie: cookie,
      bookId: bookId,
      commentId: commentId,
      isReply: isReply,
      isChapter: isChapter,
    );
  }

  /// 从发评/回复响应中取服务端返回的真实 id（comment_id / reply_id）。
  /// 响应结构可能为 {data:{comment:{comment_id}}} / {data:{comment_id}} /
  /// 顶层 {comment_id}；取不到返回空串。
  String sentIdOf(Map<String, dynamic> result, {required bool reply}) {
    dynamic node = result['payload'] ?? result;
    if (node is! Map) return '';
    dynamic data = node['data'] ?? node;
    if (data is Map) {
      final inner = data[reply ? 'reply' : 'comment'];
      if (inner is Map) data = inner;
    }
    if (data is! Map) return '';
    final keys = reply
        ? const ['reply_id', 'comment_id', 'id']
        : const ['comment_id', 'id', 'reply_id'];
    for (final key in keys) {
      final value = '${data[key] ?? ''}'.trim();
      if (value.isNotEmpty && value != 'null') return value;
    }
    return '';
  }

  /// Maps an error thrown by the API/facade into a message safe to show.
  String messageOf(Object error) {
    if (error is ParagraphCommentWriteError) return error.message;
    if (error is ApiException) {
      if (error.upstreamCode == 101030 ||
          error.upstreamCode == 103006 ||
          error.message.contains('登录')) {
        return '请先登录番茄';
      }
      return error.message;
    }
    return '操作失败，请稍后重试';
  }
}
