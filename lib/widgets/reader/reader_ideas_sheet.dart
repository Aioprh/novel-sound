import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../models/book_comment.dart';
import '../../models/chapter_ideas.dart';
import '../../models/comment_reply.dart';
import '../../services/reader_preferences.dart';
import '../../services/paragraph_comment_writer.dart';
import '../../services/fanqie_auth_store.dart';
import '../comment_emoji.dart';
import '../comment_images.dart';
import '../home/home_design.dart';
import 'reader_theme.dart';

/// Comments for the paragraph whose bubble was tapped.
///
/// Note: the supplied official screenshot defines the sheet layout — see
/// .agents/notes/implemented/feature/2026-09-11-reader-paragraph-bubble.md
class ReaderIdeasSheet extends StatefulWidget {
  final ChapterIdeas ideas;

  /// Loads one page of the paragraph's comments. [cursor] is the previous
  /// page's offset, null on the first request.
  final Future<BookCommentPage> Function(
    ParagraphIdeas paragraph,
    String? cursor,
  )
  loadComments;
  final ReaderThemePreset preset;
  final int? initialParaIndex;

  /// Loads a comment's replies on first expand; null disables the affordance.
  /// When a reply loader is present, reply/like/delete actions are enabled.
  final Future<CommentReplyPage> Function(String commentId)? replyLoader;

  /// Book/chapter identity for account-bound write actions. When empty the
  /// sheet stays read-only (offline/injected callers).
  final String bookId;
  final String itemId;
  final String itemVersion;

  /// 取某段原文，作为发段评的锚文本 para_content。
  final String Function(int paraIndex)? paraTextOf;

  /// 发段评成功后回调，用于让正文该段气泡立即 +1 刷新。
  final void Function(int paraIndex)? onPosted;

  const ReaderIdeasSheet({
    super.key,
    required this.ideas,
    required this.loadComments,
    required this.preset,
    this.initialParaIndex,
    this.replyLoader,
    this.bookId = '',
    this.itemId = '',
    this.itemVersion = '',
    this.paraTextOf,
    this.onPosted,
  });

  @override
  State<ReaderIdeasSheet> createState() => _ReaderIdeasSheetState();
}

class _ReaderIdeasSheetState extends State<ReaderIdeasSheet> {
  ParagraphIdeas? _paragraph;
  BookCommentPage? _page;

  /// Lifecycle of the next page: nothing in flight ([_MoreStatus.idle]), the
  /// request is out ([_MoreStatus.fetching]), the result is waiting for the
  /// fling to end ([_MoreStatus.held]), or the last request failed
  /// ([_MoreStatus.failed]).
  _MoreStatus _moreStatus = _MoreStatus.idle;
  BookCommentPage? _heldPage;

  bool _loading = false;
  bool _failed = false;
  final ScrollController _scroll = ScrollController();

  /// True when the caller provided a live book/chapter identity and network
  /// writes are allowed (not an injected offline caller).
  bool get _canWrite =>
      widget.bookId.isNotEmpty &&
      widget.itemId.isNotEmpty &&
      widget.replyLoader != null;

  final TextEditingController _composer = TextEditingController();
  bool _sending = false;

  // 当前登录账号（uid 用于判断评论是否属于自己；昵称/头像用于本地占位）。
  String _myUid = '';
  String _myName = '';
  String _myAvatar = '';

  Color get _textColor =>
      widget.preset.isDark ? widget.preset.textColor : const Color(0xFF111111);

  Color get _mutedColor => const Color(0xFF999999);

  @override
  void initState() {
    super.initState();
    _myUid = FanqieAuthStore.instance.uidNow ?? '';
    _myName = FanqieAuthStore.instance.nameNow ?? '';
    _myAvatar = FanqieAuthStore.instance.avatarNow ?? '';
    unawaited(_loadProfile());
    final paragraphs = widget.ideas.withIdeas;
    if (paragraphs.isEmpty) return;
    _paragraph = paragraphs.firstWhere(
      (paragraph) => paragraph.paraIndex == widget.initialParaIndex,
      orElse: () => paragraphs.first,
    );
    unawaited(_load());
  }

  Future<void> _loadProfile() async {
    try {
      await FanqieAuthStore.instance.ensureProfile();
    } catch (_) {}
    if (!mounted) return;
    final uid = FanqieAuthStore.instance.uidNow ?? '';
    final name = FanqieAuthStore.instance.nameNow ?? '';
    final avatar = FanqieAuthStore.instance.avatarNow ?? '';
    if (uid == _myUid && name == _myName && avatar == _myAvatar) return;
    setState(() {
      _myUid = uid;
      _myName = name;
      _myAvatar = avatar;
    });
  }

  @override
  void dispose() {
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Submits a top-level paragraph comment from the bottom composer.
  Future<void> _sendTopLevel() async {
    final text = _composer.text.trim();
    final paragraph = _paragraph;
    if (text.isEmpty || paragraph == null || _sending) return;
    if (text.length > 200) {
      _toast('最多200字');
      return;
    }
    setState(() => _sending = true);
    try {
      final result = await ParagraphCommentWriter.instance.add(
        bookId: widget.bookId,
        itemId: widget.itemId,
        paraIndex: paragraph.paraIndex,
        paraContent: widget.paraTextOf?.call(paragraph.paraIndex) ?? '',
        text: text,
      );
      final sentId = ParagraphCommentWriter.instance
          .sentIdOf(result, reply: false);
      _composer.clear();
      if (!mounted) return;
      _insertLocalComment(text, sentId);
      widget.onPosted?.call(paragraph.paraIndex);
      _toast('评论已发布');
      // 响应已带真实 comment_id 时本地条目就是真实条目；仅在拿不到 id 的
      // fallback 情况下，才拉一次服务端对齐替换本地占位。
      if (sentId.isEmpty) unawaited(_syncAfterPost());
    } catch (error) {
      if (mounted) _toast(ParagraphCommentWriter.instance.messageOf(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 把刚发出的评论立即插入本地列表，这样用户马上能看到自己发的。
  /// 评论发布后即可见（无审核环节），列表重载时会以服务端数据对齐。
  void _insertLocalComment(String text, String sentId) {
    final page = _page;
    final local = BookComment(
      id: sentId.isNotEmpty
          ? sentId
          : 'local_${DateTime.now().millisecondsSinceEpoch}',
      text: text,
      userName: _myName.isNotEmpty ? _myName : '我',
      userAvatar: _myAvatar,
      userId: _myUid,
      canDelete: true,
      createdAt: DateTime.now(),
    );
    setState(() {
      _page = BookCommentPage(
        comments: List.unmodifiable([local, ...?page?.comments]),
        totalCount: (page?.totalCount ?? 0) + 1,
        scoreCount: page?.scoreCount ?? 0,
        scoreContext: page?.scoreContext ?? '',
        hasMore: page?.hasMore ?? false,
        nextOffset: page?.nextOffset ?? 0,
      );
    });
  }

  /// 发评后与服务端对齐：拉到服务端第一页，用真实评论替换同文本的本地占位
  /// （拿到真实昵称/头像/comment_id 及回复、删除操作）；服务端尚未包含的本地
  /// 条目继续保留在顶部，避免发完“消失”。
  Future<void> _syncAfterPost() async {
    final paragraph = _paragraph;
    if (paragraph == null) return;
    try {
      final page = await widget.loadComments(paragraph, null);
      if (!mounted) return;
      final locals = (_page?.comments ?? const <BookComment>[])
          .where((c) => c.id.startsWith('local_'))
          .toList();
      final serverTexts = page.comments.map((c) => c.text).toSet();
      final keep = [
        for (final l in locals)
          if (!serverTexts.contains(l.text)) l,
      ];
      setState(() {
        _page = BookCommentPage(
          comments: List.unmodifiable([...keep, ...page.comments]),
          totalCount: page.totalCount + keep.length,
          scoreCount: page.scoreCount,
          scoreContext: page.scoreContext,
          hasMore: page.hasMore,
          nextOffset: page.nextOffset,
        );
      });
    } catch (_) {
      // 对齐失败保留本地条目即可。
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// Posts a reply to a comment (or to another reply when ids are given).
  Future<String> _submitReply({
    required String commentId,
    required String text,
    String replyToUserId = '',
    String replyToReplyId = '',
  }) async {
    try {
      final result = await ParagraphCommentWriter.instance.reply(
        bookId: widget.bookId,
        itemId: widget.itemId,
        commentId: commentId,
        text: text,
        replyToUserId: replyToUserId,
        replyToReplyId: replyToReplyId,
      );
      if (mounted) _toast('回复已发布');
      return ParagraphCommentWriter.instance.sentIdOf(result, reply: true);
    } catch (error) {
      if (mounted) _toast(ParagraphCommentWriter.instance.messageOf(error));
      rethrow;
    }
  }

  /// Deletes one's own comment/reply after the row's confirmation.
  Future<void> _deleteComment(String commentId) async {
    try {
      await ParagraphCommentWriter.instance.delete(
        bookId: widget.bookId,
        commentId: commentId,
      );
      if (mounted) _toast('已删除');
    } catch (error) {
      if (mounted) _toast(ParagraphCommentWriter.instance.messageOf(error));
      rethrow;
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollEndNotification) {
      unawaited(_settleAfterScroll());
    } else if (_moreStatus == _MoreStatus.idle &&
        _page != null &&
        _page!.hasMore &&
        notification.metrics.extentAfter < 400) {
      unawaited(_fetchNextPage());
    }
    return false;
  }

  bool get _nearEnd => _scroll.hasClients && _scroll.position.extentAfter < 400;

  /// Runs once the motion has stopped: apply a held page, then keep feeding
  /// pages while the reader stays parked near the end of the list.
  Future<void> _settleAfterScroll() async {
    if (!mounted) return;
    if (_moreStatus == _MoreStatus.held) {
      final held = _heldPage!;
      _heldPage = null;
      setState(() {
        _mergePage(held);
        _moreStatus = _MoreStatus.idle;
      });
    }
    // After the first page the list may not be built yet at this point (the
    // spinner shows instead), so the near-end check waits for the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_moreStatus == _MoreStatus.idle &&
          _page != null &&
          _page!.hasMore &&
          _nearEnd) {
        unawaited(_fetchNextPage());
      }
    });
  }

  Future<void> _load() async {
    final paragraph = _paragraph;
    if (paragraph == null || _loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.loadComments(paragraph, null);
      if (!mounted) return;
      setState(() {
        _page = page;
        _loading = false;
      });
      unawaited(_settleAfterScroll());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _fetchNextPage() async {
    final paragraph = _paragraph;
    final page = _page;
    if (paragraph == null || page == null || !page.hasMore) return;
    // failed means the retry button asked for this same page again.
    if (_moreStatus == _MoreStatus.fetching ||
        _moreStatus == _MoreStatus.held ||
        _loading) {
      return;
    }
    setState(() => _moreStatus = _MoreStatus.fetching);
    try {
      final next = await widget.loadComments(paragraph, '${page.nextOffset}');
      if (!mounted) return;
      if (Scrollable.recommendDeferredLoadingForContext(context) && _nearEnd) {
        // Still flinging fast: hold the rows so the append lands in an idle
        // frame. The spinner keeps turning as the "more coming" signal.
        setState(() {
          _heldPage = next;
          _moreStatus = _MoreStatus.held;
        });
        return;
      }
      setState(() {
        _mergePage(next);
        _moreStatus = _MoreStatus.idle;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _moreStatus = _MoreStatus.failed);
    }
  }

  /// Upstream pages never overlap, but a defensive merge keeps the list stable
  /// if the backend ever echoes the last item. Called inside setState.
  void _mergePage(BookCommentPage next) {
    final page = _page!;
    final seen = page.comments.map((c) => c.id).toSet();
    _page = BookCommentPage(
      comments: List.unmodifiable([
        ...page.comments,
        ...next.comments.where((c) => !seen.contains(c.id)),
      ]),
      totalCount: next.totalCount,
      hasMore: next.hasMore,
      nextOffset: next.nextOffset,
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = (_page?.totalCount ?? 0) > 0
        ? _page!.totalCount
        : _paragraph?.count ?? 0;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          SizedBox(
            height: 56,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 56),
                  child: Text(
                    '$total条评论',
                    key: const Key('reader-ideas-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _textColor,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      key: const Key('reader-ideas-close'),
                      tooltip: '收起评论',
                      onPressed: () => Navigator.pop(context),
                      color: _textColor,
                      iconSize: 26,
                      icon: const Icon(LucideIcons.chevron_down),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _commentArea()),
          if (_canWrite) _composerBar(),
        ],
      ),
    );
  }

  /// Bottom input row for posting a top-level comment on the focused
  /// paragraph. Kept compact so the comment list stays tall (heightFactor 0.69).
  Widget _composerBar() {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: widget.preset.isDark ? const Color(0xFF1C1C1C) : Colors.white,
        border: Border(
          top: BorderSide(color: _mutedColor.withValues(alpha: 0.2), width: 0.5),
        ),
      ),
      padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + inset),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _composer,
              maxLines: 1,
              maxLength: 200,
              style: TextStyle(color: _textColor, fontSize: 14),
              decoration: InputDecoration(
                hintText: '写段评…（最多200字）',
                hintStyle: TextStyle(color: _mutedColor, fontSize: 13),
                counterText: '',
                filled: true,
                fillColor: widget.preset.isDark
                    ? const Color(0xFF2A2A2A)
                    : const Color(0xFFF2F2F2),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
              ),
              onSubmitted: (_) => unawaited(_sendTopLevel()),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('reader-ideas-send'),
            onPressed: _sending ? null : () => unawaited(_sendTopLevel()),
            child: Text(_sending ? '发送中' : '发送'),
          ),
        ],
      ),
    );
  }

  Widget _commentArea() {
    if (_loading) {
      return Center(
        child: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: _mutedColor),
        ),
      );
    }
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('评论加载失败', style: TextStyle(color: _mutedColor, fontSize: 13)),
            TextButton(
              onPressed: _load,
              child: Text('重试', style: TextStyle(color: _textColor)),
            ),
          ],
        ),
      );
    }
    final comments = _page?.comments ?? const <BookComment>[];
    if (comments.isEmpty) {
      return Center(
        child: Text(
          _paragraph == null ? '本章还没有段评' : '暂无评论',
          style: TextStyle(color: _mutedColor, fontSize: 13),
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.builder(
        key: const Key('reader-ideas-comments'),
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
        // One extra footer slot while more pages exist or the last fetch failed.
        itemCount:
            comments.length +
            ((_page!.hasMore || _moreStatus == _MoreStatus.failed) ? 1 : 0),
        addAutomaticKeepAlives: false,
        itemBuilder: (context, index) {
          if (index >= comments.length) {
            return _moreFooter();
          }
          return _CommentRow(
            comment: comments[index],
            textColor: _textColor,
            mutedColor: _mutedColor,
            replyLoader: widget.replyLoader,
            canWrite: _canWrite,
            myUid: _myUid,
            myName: _myName,
            myAvatar: _myAvatar,
            bookId: widget.bookId,
            itemId: widget.itemId,
            onReply: (commentId, text, replyToUserId, replyToReplyId) =>
                _submitReply(
              commentId: commentId,
              text: text,
              replyToUserId: replyToUserId,
              replyToReplyId: replyToReplyId,
            ),
            onDelete: (commentId) => _deleteComment(commentId),
            onChanged: () => unawaited(_load()),
          );
        },
      ),
    );
  }

  /// Bottom slot: a thin spinner while the next page loads, a retry label when
  /// it failed, nothing when the paragraph is exhausted.
  Widget _moreFooter() {
    if (_moreStatus == _MoreStatus.fetching ||
        _moreStatus == _MoreStatus.held) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: _mutedColor,
            ),
          ),
        ),
      );
    }
    if (_moreStatus == _MoreStatus.failed) {
      return Center(
        child: TextButton(
          onPressed: () => unawaited(_fetchNextPage()),
          child: Text('加载失败，点击重试', style: TextStyle(color: _textColor)),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Lifecycle of the next page request; see [_onScrollNotification].
enum _MoreStatus { idle, fetching, held, failed }

/// Avatar beside the name and body; date, reply and reactions below the body.
///
/// Tapping the reply counter expands that comment's replies in place. They load
/// on first tap only: a paragraph can carry many comments and most are never
/// expanded (issue #95).
class _CommentRow extends StatefulWidget {
  final BookComment comment;
  final Color textColor;
  final Color mutedColor;
  final String myUid;
  final String myName;
  final String myAvatar;
  final Future<CommentReplyPage> Function(String commentId)? replyLoader;

  /// Write capabilities. Null when the caller is offline.
  final bool canWrite;
  final String bookId;
  final String itemId;

  /// (commentId, text, replyToUserId, replyToReplyId) -> 服务端返回的 reply_id
  final Future<String> Function(
    String commentId,
    String text,
    String replyToUserId,
    String replyToReplyId,
  )? onReply;
  final Future<void> Function(String commentId)? onDelete;
  final VoidCallback? onChanged;

  const _CommentRow({
    required this.comment,
    required this.textColor,
    required this.mutedColor,
    this.replyLoader,
    this.myUid = '',
    this.myName = '',
    this.myAvatar = '',
    this.canWrite = false,
    this.bookId = '',
    this.itemId = '',
    this.onReply,
    this.onDelete,
    this.onChanged,
  });

  @override
  State<_CommentRow> createState() => _CommentRowState();
}

class _CommentRowState extends State<_CommentRow> {
  CommentReplyPage? _replies;
  bool _loading = false;
  bool _failed = false;

  // Local write state (optimistic, reset on reload).
  bool? _liked;
  int? _diggCount;
  bool _deleted = false;
  bool _replying = false;
  bool _busy = false;
  final TextEditingController _replyInput = TextEditingController();

  BookComment get comment => widget.comment;
  Color get textColor => widget.textColor;
  Color get mutedColor => widget.mutedColor;

  int get _effectiveDigg => _diggCount ?? comment.diggCount;
  bool get _effectiveLiked => _liked ?? false;

  @override
  void dispose() {
    _replyInput.dispose();
    super.dispose();
  }

  Future<void> _toggleLike() async {
    if (_busy || !widget.canWrite) return;
    final next = !_effectiveLiked;
    setState(() {
      _liked = next;
      _diggCount = _effectiveDigg + (next ? 1 : -1);
      _busy = true;
    });
    try {
      await ParagraphCommentWriter.instance.digg(
        bookId: widget.bookId,
        commentId: comment.id,
        liked: next,
      );
    } catch (error) {
      // Roll back the optimistic state on failure.
      setState(() {
        _liked = !next;
        _diggCount = _effectiveDigg + (next ? -1 : 1);
      });
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(ParagraphCommentWriter.instance.messageOf(error)),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitReply() async {
    final text = _replyInput.text.trim();
    if (text.isEmpty || _busy) return;
    if (text.length > 200) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('最多200字')),
        );
      }
      return;
    }
    final onReply = widget.onReply;
    if (onReply == null) return;
    setState(() => _busy = true);
    try {
      final sentId = await onReply(comment.id, text, comment.userId, '');
      _replyInput.clear();
      if (!mounted) return;
      // 本地立即插入这条回复，避免重载服务端列表时把刚发的冲掉。
      final existing = _replies;
      final local = CommentReply(
        id: sentId.isNotEmpty
            ? sentId
            : 'local_${DateTime.now().millisecondsSinceEpoch}',
        text: text,
        userName: widget.myName.isNotEmpty ? widget.myName : '我',
        userAvatar: widget.myAvatar,
        userId: widget.myUid,
        canDelete: true,
        createdAt: DateTime.now(),
      );
      setState(() {
        _replying = false;
        _replies = CommentReplyPage(
          replies: List.unmodifiable([...?existing?.replies, local]),
          totalCount: (existing?.totalCount ?? comment.replyCount) + 1,
          hasMore: existing?.hasMore ?? false,
          cursor: existing?.cursor ?? '',
        );
      });
      if (sentId.isEmpty) unawaited(_syncRepliesAfterPost());
    } catch (_) {
      // Error toast already shown by the sheet.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 回复后与服务端对齐：拉一次该评论的回复，用真实回复替换同文本的本地占位，
  /// 服务端尚未返回的本地条目继续保留。
  Future<void> _syncRepliesAfterPost() async {
    final loader = widget.replyLoader;
    if (loader == null) return;
    try {
      final page = await loader(comment.id);
      if (!mounted) return;
      final locals = (_replies?.replies ?? const <CommentReply>[])
          .where((r) => r.id.startsWith('local_'))
          .toList();
      final serverTexts = page.replies.map((r) => r.text).toSet();
      final keep = [
        for (final l in locals)
          if (!serverTexts.contains(l.text)) l,
      ];
      setState(() {
        _replies = CommentReplyPage(
          replies: List.unmodifiable([...keep, ...page.replies]),
          totalCount: page.totalCount + keep.length,
          hasMore: page.hasMore,
          cursor: page.cursor,
        );
      });
    } catch (_) {}
  }

  Future<void> _delete() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除评论'),
        content: const Text('确定删除这条评论？删除后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (comment.id.startsWith('local_')) {
      setState(() => _deleted = true);
      return;
    }
    final onDelete = widget.onDelete;
    if (onDelete == null) return;
    setState(() => _busy = true);
    try {
      await onDelete(comment.id);
      if (mounted) setState(() => _deleted = true);
      widget.onChanged?.call();
    } catch (_) {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Zero-reply comments get no collapsible footer (issue #173); the official
  /// list only appends one when replies remain.
  bool get _hasReplies => (_replies?.totalCount ?? comment.replyCount) > 0;

  Future<void> _toggleReplies() async {
    if (_loading) return;
    // A second tap collapses; the page is kept so reopening is instant.
    if (_replies != null) {
      setState(() => _replies = null);
      return;
    }
    final loader = widget.replyLoader;
    if (loader == null) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await loader(comment.id);
      if (!mounted) return;
      setState(() {
        _replies = page;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  /// Reply counter: tap to expand, chevron rotates with the state.
  ///
  /// The three labels follow the official state machine
  /// (`xt1/e0.java` `A2()`, driven by the holder's state):
  ///
  /// | 状态 | 文案 | 箭头 |
  /// | --- | --- | --- |
  /// | 可展开 | `展开%d条回复` (strings `b9g`) | 0° |
  /// | 已展开 | `收起` (strings `b9i`) | 180° |
  /// | 加载中 | `加载中` (strings `b9j`) | — |
  ///
  /// Without a loader it stays a plain count, exactly as before: an offline
  /// caller must not get a control that can only fail.
  Widget _replyCounter(TextStyle metaStyle) {
    final canOpen = widget.replyLoader != null;
    final open = _replies != null;
    final label = _replies?.totalCount ?? comment.replyCount;
    // 不可展开时保留原来的只读计数，不冒充「展开 N 条回复」。
    if (!canOpen) {
      return Text(
        label > 0 ? '回复 ${formatCount(label)}' : '回复',
        style: metaStyle,
      );
    }
    final text = _loading
        ? '加载中'
        : open
        ? '收起'
        : '展开 ${formatCount(label)} 条回复';
    return GestureDetector(
      key: ValueKey('reader_reply_toggle_${comment.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(_toggleReplies()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: metaStyle),
          const SizedBox(width: 2),
          // 官方是把同一个箭头旋转 0°/180°，这里用上下箭头等价表达。
          AnimatedRotation(
            turns: open ? 0.5 : 0,
            duration: const Duration(milliseconds: 160),
            child: Icon(LucideIcons.chevron_down, size: 13, color: mutedColor),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_deleted) return const SizedBox.shrink();
    final isLocal = comment.id.startsWith('local_');
    final canDelete = isLocal || comment.canDelete ||
        (widget.myUid.isNotEmpty && comment.userId == widget.myUid);
    final time = comment.paragraphTime();
    final metaStyle = TextStyle(color: mutedColor, fontSize: 12.5, height: 1.3);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IdeaAvatar(
            url: comment.userAvatar,
            size: 32,
            mutedColor: mutedColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        comment.userName.isEmpty ? '读者' : comment.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mutedColor,
                          fontSize: 14,
                          height: 1.3,
                        ),
                      ),
                    ),
                    if (comment.isAuthor) ...[
                      const SizedBox(width: 5),
                      const Text(
                        '作者',
                        style: TextStyle(
                          color: HomePalette.accent,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                if (comment.text.isNotEmpty)
                  CommentEmojiText(
                    text: comment.text,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 16,
                      height: 1.5,
                    ),
                  ),
                if (comment.imageUrls.isNotEmpty) ...[
                  if (comment.text.isNotEmpty) const SizedBox(height: 8),
                  CommentImages(imageUrls: comment.imageUrls),
                ],
                if (_replies case final CommentReplyPage loaded) ...[
                  const SizedBox(height: 8),
                  _ReplyList(
                    page: loaded,
                    textColor: textColor,
                    mutedColor: mutedColor,
                    canWrite: widget.canWrite,
                    bookId: widget.bookId,
                    myUid: widget.myUid,
                    onChanged: widget.onChanged,
                  ),
                ],
                if (_replying && widget.canWrite) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _replyInput,
                          maxLines: 1,
                          autofocus: true,
                          style: TextStyle(color: textColor, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: '回复 ${comment.userName.isEmpty ? '读者' : comment.userName}…',
                            hintStyle: TextStyle(color: mutedColor, fontSize: 12),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            filled: true,
                            fillColor: mutedColor.withValues(alpha: 0.08),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onSubmitted: (_) => unawaited(_submitReply()),
                        ),
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        onPressed: _busy ? null : () => unawaited(_submitReply()),
                        child: const Text('发送'),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _replying = false),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ],
                if (_failed) ...[
                  const SizedBox(height: 6),
                  Text(
                    '回复加载失败',
                    key: ValueKey('reader_reply_error_${comment.id}'),
                    style: TextStyle(color: mutedColor, fontSize: 12.5),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          if (time.isNotEmpty) Text(time, style: metaStyle),
                          if (_hasReplies) _replyCounter(metaStyle),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Like: tappable when a live account is available, otherwise
                    // a plain count (offline/injected caller).
                    GestureDetector(
                      key: ValueKey('reader-ideas-like-${comment.id}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.canWrite && !isLocal
                          ? () => unawaited(_toggleLike())
                          : null,
                      child: Semantics(
                        label: '$_effectiveDigg人点赞',
                        excludeSemantics: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.heart,
                              size: 20,
                              color: _effectiveLiked
                                  ? HomePalette.accent
                                  : mutedColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _effectiveDigg > 0
                                  ? formatCount(_effectiveDigg)
                                  : '点赞',
                              style: metaStyle,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.canWrite && !isLocal) ...[
                      const SizedBox(width: 16),
                      GestureDetector(
                        key: ValueKey('reader-ideas-reply-${comment.id}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _replying = !_replying),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(LucideIcons.message_circle, size: 19, color: mutedColor),
                            const SizedBox(width: 5),
                            Text('回复', style: metaStyle),
                          ],
                        ),
                      ),
                    ],
                    if (widget.canWrite && canDelete) ...[
                      const SizedBox(width: 16),
                      GestureDetector(
                        key: ValueKey('reader-ideas-delete-${comment.id}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => unawaited(_delete()),
                        child: Icon(
                          LucideIcons.trash,
                          size: 19,
                          color: mutedColor,
                          semanticLabel: '删除',
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Read-only reply list under an expanded paragraph comment.
class _ReplyList extends StatelessWidget {
  final CommentReplyPage page;
  final Color textColor;
  final Color mutedColor;

  final bool canWrite;
  final String bookId;
  final String myUid;
  final VoidCallback? onChanged;

  const _ReplyList({
    required this.page,
    required this.textColor,
    required this.mutedColor,
    this.canWrite = false,
    this.bookId = '',
    this.myUid = '',
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (page.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      decoration: BoxDecoration(
        color: mutedColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final reply in page.replies)
            _ReplyTile(
              reply: reply,
              textColor: textColor,
              mutedColor: mutedColor,
              canWrite: canWrite,
              bookId: bookId,
              myUid: myUid,
              onChanged: onChanged,
            ),
          if (page.hasMore)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '仅显示部分回复',
                style: TextStyle(color: mutedColor, fontSize: 11.5),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReplyTile extends StatefulWidget {
  final CommentReply reply;
  final Color textColor;
  final Color mutedColor;
  final bool canWrite;
  final String bookId;
  final String myUid;
  final VoidCallback? onChanged;

  const _ReplyTile({
    required this.reply,
    required this.textColor,
    required this.mutedColor,
    this.canWrite = false,
    this.bookId = '',
    this.myUid = '',
    this.onChanged,
  });

  @override
  State<_ReplyTile> createState() => _ReplyTileState();
}

class _ReplyTileState extends State<_ReplyTile> {
  bool? _liked;
  int? _diggCount;
  bool _deleted = false;
  bool _busy = false;

  CommentReply get reply => widget.reply;
  int get _digg => _diggCount ?? reply.diggCount;
  bool get _likedNow => _liked ?? false;

  Future<void> _toggleLike() async {
    if (_busy || !widget.canWrite) return;
    final next = !_likedNow;
    setState(() {
      _liked = next;
      _diggCount = _digg + (next ? 1 : -1);
      _busy = true;
    });
    try {
      await ParagraphCommentWriter.instance.digg(
        bookId: widget.bookId,
        commentId: reply.id,
        liked: next,
        isReply: true,
      );
    } catch (error) {
      setState(() {
        _liked = !next;
        _diggCount = _digg + (next ? -1 : 1);
      });
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(ParagraphCommentWriter.instance.messageOf(error)),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除回复'),
        content: const Text('确定删除这条回复？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (reply.id.startsWith('local_')) {
      setState(() => _deleted = true);
      return;
    }
    setState(() => _busy = true);
    try {
      await ParagraphCommentWriter.instance.delete(
        bookId: widget.bookId,
        commentId: reply.id,
        isReply: true,
      );
      if (mounted) setState(() => _deleted = true);
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(ParagraphCommentWriter.instance.messageOf(error)),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_deleted) return const SizedBox.shrink();
    final isLocal = reply.id.startsWith('local_');
    final canDelete = isLocal || reply.canDelete ||
        (widget.myUid.isNotEmpty && reply.userId == widget.myUid);
    final time = reply.relativeTime();
    final metaStyle = TextStyle(color: widget.mutedColor, fontSize: 11.5);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IdeaAvatar(
            key: ValueKey('reader_reply_avatar_${reply.id}'),
            url: reply.userAvatar,
            size: 22,
            mutedColor: widget.mutedColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RichText(
                  text: TextSpan(
                    style: TextStyle(
                      color: widget.textColor,
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                    children: [
                      TextSpan(
                        text: reply.userName.isEmpty ? '读者' : reply.userName,
                        style: TextStyle(
                          color: widget.mutedColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (time.isNotEmpty)
                        TextSpan(text: '  $time', style: metaStyle),
                      // Image-only replies would otherwise leave a blank line.
                      if (reply.text.isNotEmpty)
                        ...commentEmojiSpans('\n${reply.text}', fontSize: 13.5),
                    ],
                  ),
                ),
                if (reply.imageUrls.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  CommentImages(imageUrls: reply.imageUrls),
                ],
                if (widget.canWrite && !isLocal) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => unawaited(_toggleLike()),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.heart,
                              size: 14,
                              color: _likedNow
                                  ? HomePalette.accent
                                  : widget.mutedColor,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _digg > 0 ? formatCount(_digg) : '赞',
                              style: metaStyle,
                            ),
                          ],
                        ),
                      ),
                      if (canDelete) ...[
                        const SizedBox(width: 16),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => unawaited(_delete()),
                          child: Icon(
                            LucideIcons.trash,
                            size: 14,
                            color: widget.mutedColor,
                            semanticLabel: '删除回复',
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Round avatar shared by paragraph comments and their replies.
class _IdeaAvatar extends StatelessWidget {
  final String url;
  final double size;
  final Color mutedColor;

  const _IdeaAvatar({
    super.key,
    required this.url,
    required this.size,
    required this.mutedColor,
  });

  Widget _fallback() => ColoredBox(
    color: mutedColor.withValues(alpha: 0.12),
    child: Icon(LucideIcons.user, size: size * 0.56, color: mutedColor),
  );

  @override
  Widget build(BuildContext context) => ClipOval(
    child: SizedBox.square(
      dimension: size,
      child: url.isEmpty
          ? _fallback()
          : Image.network(
              url,
              fit: BoxFit.cover,
              // The upstream serves 144px avatars for small slots; decode once
              // at the display size instead of keeping full-size surfaces
              // alive for every row.
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              frameBuilder: (context, child, frame, _) =>
                  frame == null ? _fallback() : child,
              errorBuilder: (context, _, _) => _fallback(),
            ),
    ),
  );
}
