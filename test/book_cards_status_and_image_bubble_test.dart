import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/models/chapter_ideas.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/chapter_text_formatter.dart';
import 'package:fqapp/services/reader_preferences.dart';
import 'package:fqapp/widgets/reader/reader_bubble.dart';
import 'package:fqapp/widgets/reader/reader_chapter_layout.dart';

final _onePixelPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  ),
);

ReaderChapterLayout _layout(
  ChapterContent content, {
  Map<int, int> bubbles = const {},
  Widget Function(int, int, ParagraphBubbleVariant)? imageBubbleBuilder,
}) => ReaderChapterLayout(
  title: '第一章',
  content: content,
  spec: ReaderLayoutSpec(
    viewport: const Size(360, 640),
    textScaler: TextScaler.noScaling,
    preferences: const ReaderPreferences(),
    fontFamily: null,
  ),
  paragraphBubbles: bubbles,
  imageBubbleBuilder: imageBubbleBuilder,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('插图段落段评', () {
    test('纯图片段落保留段号并写进缓存', () {
      final content = parseChapterContent(
        '<p idx="7"><img src="https://images.test/a" width="300" height="400"></p>'
        '<p idx="8">正文段落</p>',
      );
      final image = content.blocks.whereType<ChapterImage>().single;
      expect(image.paraIndex, 7);
      expect(content.blocks.whereType<ChapterParagraph>().single.paraIndex, 8);

      final restored = ChapterContent.fromCacheText(content.toCacheText());
      expect(restored.blocks.whereType<ChapterImage>().single.paraIndex, 7);

      final layout = _layout(content, bubbles: {7: 3});
      final block = layout.blocks.firstWhere((b) => b.isImage);
      expect(block.paraIndex, 7);
      expect(block.bubbleCount, 3);
    });

    test('真实插图标记走 20000 + 图序号段号轨道', () {
      final content = parseChapterContent(
        '<p idx="0">正文</p>'
        '<div data-fanqie-type="image" source="user">'
        '<p class="picture" group-id="1">'
        '<img src="https://images.test/a" img-width="533" img-height="800" alt=""/>'
        '</p></div>'
        '<p idx="1">下一段</p>'
        '<p class="picture" group-id="2"><img src="https://images.test/b"/></p>',
      );
      final images = content.blocks.whereType<ChapterImage>().toList();
      expect(images.map((e) => e.paraIndex), [20000, 20001]);
      expect(
        content.blocks.whereType<ChapterParagraph>().map((p) => p.paraIndex),
        [0, 1],
      );
      final layout = _layout(content, bubbles: {20000: 8});
      expect(layout.blocks.firstWhere((b) => b.isImage).bubbleCount, 8);
      final restored = ChapterContent.fromCacheText(content.toCacheText());
      expect(
        restored.blocks.whereType<ChapterImage>().map((e) => e.paraIndex),
        [20000, 20001],
      );
    });

    test('图文同段时段号仍归文本段落，图片不抢段号', () {
      final content = parseChapterContent(
        '<p idx="7"><img src="https://images.test/a">正文</p>',
      );
      expect(content.blocks.whereType<ChapterImage>().single.paraIndex, isNull);
      expect(
        content.blocks.whereType<ChapterParagraph>().single.paraIndex,
        7,
      );
    });

    testWidgets('插图右下角显示并点击气泡', (tester) async {
      var tapped = false;
      final content = parseChapterContent(
        '<p idx="7"><img src="https://images.test/a" width="300" height="400"></p>',
      );
      final layout = _layout(
        content,
        bubbles: {7: 3},
        imageBubbleBuilder: (paraIndex, count, variant) =>
            ReaderIllustrationBubble(
              key: ValueKey('reader-image-bubble-$paraIndex'),
              count: count,
              onTap: () => tapped = true,
            ),
      );
      final imageBlock = layout.blocks.firstWhere((b) => b.isImage);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 300,
              child: ReaderBlockContent(
                block: imageBlock,
                spec: layout.spec,
                imageProviderFactory: (_) => MemoryImage(_onePixelPng),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('3评论'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reader-image-bubble-7')));
      expect(tapped, isTrue);
    });
  });

  group('目录发布时间', () {
    test('章节解析 firstPassTime 并格式化为东八区日期', () {
      final chapters = parseDirectory({
        'data': {
          'chapterListWithVolume': [
            [
              {
                'itemId': 'c1',
                'title': '第1章',
                'firstPassTime': '1756629894',
              },
              {'itemId': 'c2', 'title': '第2章'},
            ],
          ],
        },
      }).expand((v) => v).toList();
      expect(chapters[0].publishTime, 1756629894);
      expect(chapters[0].publishLabel, '2025-08-31');
      expect(chapters[1].publishTime, 0);
      expect(chapters[1].publishLabel, '');
    });

    test('网页目录时间按 itemId 补齐缺时间的章节', () {
      final times = parseDirectoryTimes({
        'data': {
          'chapterListWithVolume': [
            [
              {'itemId': 'c1', 'firstPassTime': '1756629894'},
              {'itemId': 'c2', 'update_time': 1756716294000},
            ],
          ],
        },
      });
      expect(times['c1'], 1756629894);
      expect(times['c2'], 1756716294);

      final volumes = parseDirectory({
        'data': {
          'item_data_list': [
            {'item_id': 'c1', 'title': '第1章', 'version': 'v1'},
            {'item_id': 'c2', 'title': '第2章', 'version': 'v2'},
          ],
        },
      });
      final merged = withDirectoryTimes(volumes, times);
      expect(merged.single.map((c) => c.publishLabel), [
        '2025-08-31',
        '2025-09-01',
      ]);
      expect(merged.single.map((c) => c.version), ['v1', 'v2']);
    });
  });

  group('书籍卡片状态文案', () {
    MediaItem book(int status) => MediaItem(
      id: '1',
      title: '书',
      cover: '',
      author: '作者',
      badge: '',
      ep: '',
      kind: 'book',
      creationStatus: status,
    );

    test('完结/连载/停更/未知', () {
      expect(mediaStatusLabel(book(0)), '已完结');
      expect(mediaStatusLabel(book(1)), '连载中');
      expect(mediaStatusLabel(book(4)), '停更');
      expect(mediaStatusLabel(book(-1)), '');
    });

    test('非书籍不显示连载状态', () {
      expect(
        mediaStatusLabel(
          MediaItem(
            id: 'v1',
            title: '剧',
            cover: '',
            author: '',
            badge: '',
            ep: '',
            kind: 'video',
            creationStatus: 1,
          ),
        ),
        '',
      );
    });
  });
}
