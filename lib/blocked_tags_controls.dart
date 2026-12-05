import 'package:flutter/cupertino.dart';
import 'package:flutter/widgets.dart';

import 'app_search_field.dart';
import 'app_ui.dart';
import 'book_tag_catalog.dart';
import 'catalog.dart';
import 'library_state.dart';
import 'novel_feed_controller.dart';
import 'tag_catalogue.dart';

Future<void> showBlockedTagsSettings(
  BuildContext context, {
  required LibraryState state,
  required NovelFeedController feed,
}) => showJellySheet<void>(
  context: context,
  reduceMotion: state.reduceMotion,
  heightFactor: .75,
  builder: (_) => BlockedTagsEditor(
    books: feed.allItems,
    availableTags: feed.tagSuggestions,
    blockedTags: state.blockedTags,
    onBlockedTagsChanged: (tags) async {
      await state.setBlockedTags(tags);
      feed.setBlockedTags(state.blockedTags);
    },
  ),
);

class BlockedTagsButton extends StatelessWidget {
  const BlockedTagsButton({
    super.key,
    required this.state,
    required this.feed,
    this.label = '屏蔽标签',
    this.compact = false,
  });
  final LibraryState state;
  final NovelFeedController feed;
  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) => GlassTextButton(
    compact: compact,
    onPressed: () => showBlockedTagsSettings(context, state: state, feed: feed),
    child: AppText(label),
  );
}

/// Local-only blocked-tags editor. This used to be the blocked mode of the
/// discovery filter sheet; the online discovery half is gone with the fork,
/// so the editor lives here and only edits the local blocked-tag set.
class BlockedTagsEditor extends StatefulWidget {
  const BlockedTagsEditor({
    super.key,
    required this.books,
    this.availableTags = const [],
    this.blockedTags = const {},
    this.onBlockedTagsChanged,
  });
  final List<Novel> books;
  final Iterable<String> availableTags;
  final Set<String> blockedTags;
  final Future<void> Function(Set<String>)? onBlockedTagsChanged;
  @override
  State<BlockedTagsEditor> createState() => _BlockedTagsEditorState();
}

class _BlockedTagsEditorState extends State<BlockedTagsEditor> {
  late final blocked = {...widget.blockedTags};
  final query = TextEditingController();
  bool _saving = false;
  String? _saveError;

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  String _tagKey(String value) => value.trim().toLowerCase();
  bool _isSelected(String tag) =>
      blocked.any((value) => _tagKey(value) == _tagKey(tag));

  void _addTags(String value) {
    final tags = tagSearchTerms(value);
    setState(() {
      for (final tag in tags) {
        if (!_isSelected(tag)) blocked.add(tag);
      }
      query.clear();
      _saveError = null;
    });
  }

  Future<void> _apply() async {
    if (_saving || widget.onBlockedTagsChanged == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.onBlockedTagsChanged!(Set.unmodifiable(blocked));
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = '屏蔽标签保存失败，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final frequency = <String, int>{
      for (final tag in [
        ...BookTagCatalog.shared.suggestions,
        ...widget.availableTags,
        ...blocked,
      ])
        tag: 0,
    };
    for (final book in widget.books) {
      for (final tag in book.tags) {
        frequency.update(tag, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final candidates = {
      for (final tag in frequency.keys) _tagKey(tag): tag,
    }.values;
    final tags =
        candidates
            .where(
              (tag) =>
                  _isSelected(tag) ||
                  tag.toLowerCase().contains(query.text.trim().toLowerCase()),
            )
            .toList()
          ..sort((a, b) {
            final order = frequency[b]!.compareTo(frequency[a]!);
            return order == 0 ? a.compareTo(b) : order;
          });
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ArchiveSection(title: '屏蔽标签', code: 'LOCAL / TAGS'),
          const SizedBox(height: 16),
          Row(
            children: [
              GlassTextButton(
                key: const ValueKey('blocked-tags-clear'),
                onPressed: blocked.isEmpty || _saving
                    ? null
                    : () => setState(() {
                        blocked.clear();
                        _saveError = null;
                      }),
                child: const AppText('清空'),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: GlassTextButton(
                    key: const ValueKey('blocked-tags-apply'),
                    selected: blocked.isNotEmpty,
                    onPressed: _saving
                        ? null
                        : () {
                            FocusScope.of(context).unfocus();
                            _apply();
                          },
                    child: AppText(
                      _saving
                          ? '保存中…'
                          : blocked.isEmpty
                          ? '解除全部屏蔽'
                          : '屏蔽 ${blocked.length} 个标签',
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AppSearchField(
            inputKey: const ValueKey('blocked-tag-input'),
            controller: query,
            hint: '搜索或添加屏蔽标签',
            onChanged: (_) => setState(() {}),
            onSubmitted: _addTags,
            trailing: ArchiveIconButton(
              tooltip: appText(context, '加入标签'),
              icon: const ArchiveIcon(CupertinoIcons.plus, size: 18),
              onPressed: query.text.trim().isEmpty
                  ? null
                  : () => _addTags(query.text),
            ),
          ),
          const SizedBox(height: 14),
          const AppText(
            '在搜索结果中隐藏含任一所选标签的书。',
            style: TextStyle(fontSize: 13),
          ),
          if (_saveError case final error?) ...[
            const SizedBox(height: 8),
            AppText(error, style: const TextStyle(fontSize: 13)),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final tag in tags)
                GlassTextButton(
                  key: ValueKey('blocked-tag-$tag'),
                  compact: true,
                  selected: _isSelected(tag),
                  onPressed: _saving
                      ? null
                      : () => setState(() {
                          if (_isSelected(tag)) {
                            blocked.removeWhere(
                              (value) => _tagKey(value) == _tagKey(tag),
                            );
                          } else {
                            blocked.add(tag);
                          }
                          _saveError = null;
                        }),
                  child: AppText(tag, style: const TextStyle(fontSize: 13)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
