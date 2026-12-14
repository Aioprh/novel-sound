import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/media_item.dart';
import '../home/home_design.dart';
import '../home/home_media_card.dart';

/// 统一的「封面 + 书名 + 次级信息」书籍列表行。
///
/// 搜索结果、以及任何以 [MediaItem] 列表呈现书籍的地方都用这一个行，
/// 封面取同一套 [StoryCover]（空封面走当前主题的占位图），保证不同页面
/// 对同一本书的观感一致。
///
/// [leading] 放在书名上方（档案主题的编号等），[trailing] 放在最右侧
/// （箭头等）。颜色默认读 [HomePalette]，两套主题都适用。
class CoverListRow extends StatelessWidget {
  const CoverListRow({
    super.key,
    required this.item,
    required this.meta,
    required this.onTap,
    this.leading,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(vertical: 10),
    this.coverWidth = 56,
    this.coverHeight = 76,
    this.coverRadius = 6,
    this.titleSize = 15,
    this.titleWeight = FontWeight.w600,
    this.metaSize = 11.5,
    this.showDivider = true,
  });

  final MediaItem item;

  /// 次级信息行（作者 · 种类 · 字数 · 评分）。
  final String meta;
  final VoidCallback onTap;
  final Widget? leading;
  final Widget? trailing;
  final EdgeInsets padding;
  final double coverWidth;
  final double coverHeight;
  final double coverRadius;
  final double titleSize;
  final FontWeight titleWeight;
  final double metaSize;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: padding,
          decoration: showDivider
              ? BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: palette.line, width: 0.5),
                  ),
                )
              : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(coverRadius),
                child: SizedBox(
                  width: coverWidth,
                  height: coverHeight,
                  child: StoryCover(
                    item: item,
                    cacheWidth: math.max(1, (coverWidth * pixelRatio).ceil()),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ?leading,
                    if (leading != null) const SizedBox(height: 4),
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: titleSize,
                        height: 1.35,
                        fontWeight: titleWeight,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.muted, fontSize: metaSize),
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
