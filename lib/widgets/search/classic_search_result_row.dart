import 'package:material_ui/material_ui.dart';

import '../../models/media_item.dart';
import '../../models/shuqi_book.dart';
import '../media/cover_list_row.dart';
import 'search_media_tile.dart';

/// 经典搜索的列表行：统一的 [CoverListRow]（封面 + 书名 + 次级信息）。
///
/// 与档案主题的 [SearchNovelRow] 共用同一套封面行，信息仍走
/// [searchMediaMeta]，两种版式不会对同一本书给出不同的观感。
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
    return CoverListRow(
      item: item,
      meta: [if (isShuqiItem(item)) '书旗', searchMediaMeta(item)].join(' · '),
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
    );
  }
}
