import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/media_item.dart';
import '../../models/shuqi_book.dart';
import '../home/home_design.dart';
import '../home/home_media_card.dart';
import 'search_media_tile.dart';

/// 经典搜索的列表行：左侧封面缩略图 + 书名 + 一行次级信息。
///
/// 与档案主题的 [SearchNovelRow] 统一：封面取同一套 [StoryCover]（空封面走
/// 经典风格占位），高度固定 56×76，两种版式不会对同一本书给出不同的观感。
/// 长度信息放在种类旁边：长篇与短篇扫结果时就该看得出来。文字仍走
/// [searchMediaMeta]，信息口径不变。
class ClassicSearchResultRow extends StatelessWidget {
  final MediaItem item;
  final VoidCallback onTap;

  const ClassicSearchResultRow({
    super.key,
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.line, width: 0.5)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 56,
                  height: 76,
                  child: StoryCover(
                    item: item,
                    cacheWidth: math.max(1, (56 * pixelRatio).ceil()),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (isShuqiItem(item)) '书旗',
                        searchMediaMeta(item),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.muted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
