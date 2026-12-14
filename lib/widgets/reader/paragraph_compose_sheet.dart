/// Compose sheet for a paragraph comment (段评), opened from the reader's
/// long-press action bar. Mirrors the book-source H5 composer: a 200-char
/// limit, a login-aware submit, and the anchored paragraph shown for context.
library;

import 'package:material_ui/material_ui.dart';

import '../../services/paragraph_comment_writer.dart';

/// Shows the composer. Returns true when a comment was submitted, false/null
/// when the user cancelled or the send failed.
Future<bool?> showParagraphComposeSheet(
  BuildContext context, {
  required String bookId,
  required String itemId,
  required String itemVersion,
  required int paraIndex,
  required String paraContent,
  bool isDark = false,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: isDark ? const Color(0xFF1C1C1C) : Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
    ),
    builder: (_) => ParagraphComposeSheet(
      bookId: bookId,
      itemId: itemId,
      itemVersion: itemVersion,
      paraIndex: paraIndex,
      paraContent: paraContent,
      isDark: isDark,
    ),
  );
}

class ParagraphComposeSheet extends StatefulWidget {
  const ParagraphComposeSheet({
    super.key,
    required this.bookId,
    required this.itemId,
    required this.itemVersion,
    required this.paraIndex,
    required this.paraContent,
    this.isDark = false,
  });

  final String bookId;
  final String itemId;
  final String itemVersion;
  final int paraIndex;
  final String paraContent;
  final bool isDark;

  @override
  State<ParagraphComposeSheet> createState() => _ParagraphComposeSheetState();
}

class _ParagraphComposeSheetState extends State<ParagraphComposeSheet> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color get _textColor =>
      widget.isDark ? const Color(0xFFF2EEE8) : const Color(0xFF111111);
  Color get _muted => widget.isDark ? const Color(0xFFA7A39E) : const Color(0xFF999999);

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      _toast('先写点内容');
      return;
    }
    if (text.length > 200) {
      _toast('最多200字');
      return;
    }
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await ParagraphCommentWriter.instance.add(
        bookId: widget.bookId,
        itemId: widget.itemId,
        paraIndex: widget.paraIndex,
        paraContent: widget.paraContent,
        text: text,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _sending = false);
      _toast(ParagraphCommentWriter.instance.messageOf(error));
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final excerpt = widget.paraContent.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Icon(Icons.chat_bubble_outline, size: 18, color: _muted),
                const SizedBox(width: 8),
                Text(
                  '发段评',
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(context, false),
                  icon: Icon(Icons.close, color: _muted),
                ),
              ],
            ),
          ),
          if (excerpt.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                excerpt.length > 80 ? '${excerpt.substring(0, 80)}…' : excerpt,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _muted, fontSize: 12.5, height: 1.4),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _controller,
              autofocus: true,
              maxLength: 200,
              maxLines: 4,
              minLines: 3,
              style: TextStyle(color: _textColor, fontSize: 15),
              decoration: InputDecoration(
                hintText: '写下你的想法…（最多200字）',
                hintStyle: TextStyle(color: _muted, fontSize: 14),
                filled: true,
                fillColor: widget.isDark
                    ? const Color(0xFF262626)
                    : const Color(0xFFF5F5F5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FilledButton(
                  onPressed: _sending ? null : _send,
                  child: Text(_sending ? '发送中…' : '发送'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
