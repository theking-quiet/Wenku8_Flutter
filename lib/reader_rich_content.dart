import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';
import 'package:characters/characters.dart';
import 'reader_coordinate_map.dart';
import 'reader_block_spacing.dart';
import 'reader_languages.dart';

class ReaderRuby {
  const ReaderRuby(this.start, this.end, this.text);
  final int start, end;
  final String text;
  Map<String, Object> toJson() => {'start': start, 'end': end, 'text': text};
}

class ReaderNoteReference {
  const ReaderNoteReference(this.start, this.end, this.id);
  final int start, end;
  final String id;
  Map<String, Object> toJson() => {'start': start, 'end': end, 'id': id};
}

class ReaderEmphasis {
  const ReaderEmphasis(this.start, this.end, this.mask);
  final int start, end, mask;
  Map<String, int> toJson() => {'start': start, 'end': end, 'mask': mask};
}

/// Paragraph-sized annotation indexes. Plain paragraphs do not need one, and a
/// vertical layout shares this data across its lazily materialized pages.
class ReaderRichParagraphIndex {
  ReaderRichParagraphIndex(ReaderRichParagraph paragraph)
    : _emphasis = _ReaderEmphasisIndex(paragraph.emphasis),
      _ruby = _ReaderRangeIndex([
        for (final ruby in paragraph.ruby)
          (ruby.start, ruby.end, _ReaderRubyParts(ruby)),
      ]),
      _references = _ReaderRangeIndex([
        for (final note in paragraph.references)
          (note.start, note.end, note.id),
      ]);

  final _ReaderEmphasisIndex _emphasis;
  final _ReaderRangeIndex<_ReaderRubyParts> _ruby;
  final _ReaderRangeIndex<String> _references;

  int emphasisAt(int offset) => _emphasis.at(offset);

  String rubyAt(int start, int end) =>
      _ruby.overlapping(start, end).map((ruby) => ruby.part(start, end)).join();

  String? noteAt(int start, int end) =>
      _references.firstOverlapping(start, end);

  @visibleForTesting
  int get debugRangeVisits => _ruby.debugVisits + _references.debugVisits;
  @visibleForTesting
  int get debugEmphasisComparisons => _emphasis.debugComparisons;
}

class _ReaderEmphasisIndex {
  _ReaderEmphasisIndex(List<ReaderEmphasis> runs) {
    final events = <(int, int, int)>[
      for (final run in runs)
        if (run.start < run.end) ...[
          (run.start, run.mask, 1),
          (run.end, run.mask, -1),
        ],
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final active = <int, int>{};
    var i = 0, mask = 0;
    while (i < events.length) {
      final offset = events[i].$1;
      do {
        final (_, flag, change) = events[i++];
        final count = (active[flag] ?? 0) + change;
        if (count == 0) {
          active.remove(flag);
        } else {
          active[flag] = count;
        }
      } while (i < events.length && events[i].$1 == offset);
      // EPUB has three flags (eight possible masks). Count complete masks so
      // ending one overlapping run never clears a flag still used by another.
      var next = 0;
      for (final flag in active.keys) {
        next |= flag;
      }
      if (next != mask) {
        _offsets.add(offset);
        _masks.add(next);
        mask = next;
      }
    }
  }

  final _offsets = <int>[], _masks = <int>[];
  int debugComparisons = 0;

  int at(int offset) {
    var low = 0, high = _offsets.length;
    while (low < high) {
      assert(() {
        debugComparisons++;
        return true;
      }());
      final middle = (low + high) ~/ 2;
      if (_offsets[middle] <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low == 0 ? 0 : _masks[low - 1];
  }
}

/// A balanced interval index skips whole subtrees that cannot overlap a glyph.
/// Results retain source order, including overlapping ruby and note references.
class _ReaderRangeIndex<T> {
  _ReaderRangeIndex(List<(int, int, T)> ranges)
    : _ranges =
          [
            for (var i = 0; i < ranges.length; i++)
              (ranges[i].$1, ranges[i].$2, i, ranges[i].$3),
          ]..sort((a, b) {
            final start = a.$1.compareTo(b.$1);
            return start == 0 ? a.$3.compareTo(b.$3) : start;
          }),
      _maxEnd = List.filled(ranges.length, 0),
      _minOrder = List.filled(ranges.length, 0) {
    _measure(0, _ranges.length);
  }

  final List<(int, int, int, T)> _ranges;
  final List<int> _maxEnd, _minOrder;
  int debugVisits = 0;

  (int, int)? _measure(int first, int end) {
    if (first == end) return null;
    final middle = (first + end) ~/ 2;
    var maximum = _ranges[middle].$2;
    var order = _ranges[middle].$3;
    final left = _measure(first, middle);
    final right = _measure(middle + 1, end);
    if (left != null) {
      if (left.$1 > maximum) maximum = left.$1;
      if (left.$2 < order) order = left.$2;
    }
    if (right != null) {
      if (right.$1 > maximum) maximum = right.$1;
      if (right.$2 < order) order = right.$2;
    }
    _maxEnd[middle] = maximum;
    _minOrder[middle] = order;
    return (maximum, order);
  }

  T? firstOverlapping(int start, int end) {
    var bestOrder = _ranges.length;
    T? found;
    void visit(int first, int last) {
      if (first == last) return;
      final middle = (first + last) ~/ 2;
      assert(() {
        debugVisits++;
        return true;
      }());
      if (_maxEnd[middle] <= start || _minOrder[middle] >= bestOrder) return;
      final range = _ranges[middle];
      if (range.$1 < end && range.$2 > start && range.$3 < bestOrder) {
        bestOrder = range.$3;
        found = range.$4;
      }
      // Find the earliest source reference first; overlapping notes do not
      // require collecting or sorting every match just to use the first one.
      final leftOrder = first == middle
          ? _ranges.length
          : _minOrder[(first + middle) ~/ 2];
      final rightOrder = middle + 1 == last || range.$1 >= end
          ? _ranges.length
          : _minOrder[(middle + 1 + last) ~/ 2];
      if (leftOrder <= rightOrder) {
        visit(first, middle);
        if (range.$1 < end) visit(middle + 1, last);
      } else {
        visit(middle + 1, last);
        visit(first, middle);
      }
    }

    visit(0, _ranges.length);
    return found;
  }

  List<T> overlapping(int start, int end) {
    if (_ranges.isEmpty) return const [];
    final found = <(int, int, int, T)>[];
    void visit(int first, int last) {
      if (first == last) return;
      final middle = (first + last) ~/ 2;
      assert(() {
        debugVisits++;
        return true;
      }());
      if (_maxEnd[middle] <= start) return;
      final range = _ranges[middle];
      visit(first, middle);
      if (range.$1 >= end) return;
      if (range.$2 > start) found.add(range);
      visit(middle + 1, last);
    }

    visit(0, _ranges.length);
    if (found.length > 1) found.sort((a, b) => a.$3.compareTo(b.$3));
    return [for (final range in found) range.$4];
  }
}

class _ReaderRubyParts {
  _ReaderRubyParts(this.ruby) : letters = ruby.text.characters.toList();
  final ReaderRuby ruby;
  final List<String> letters;
  String part(int start, int end) =>
      ReaderRichParagraph._rubyPart(ruby, start, end, letters);
}

/// Duokan-style heading levels, converged toward body text instead of the
/// browser defaults: h1 1.15em, h2 1.1em, h3 1.05em. Headings are told apart
/// by a theme secondary colour and 2-2.5em of space after them, never by a
/// large size or a hard-coded hue.
const readerHeadingFontScales = {1: 1.15, 2: 1.1, 3: 1.05};

/// Space kept after a heading, in em. The pagination gap takes the maximum of
/// the previous paragraph's `after` list, so this never stacks with a
/// publisher margin of the same paragraph.
const readerHeadingAfterSpacing = {1: '2.5em', 2: '2em', 3: '2em'};

/// A Duokan system panel / letter / quote is set at 0.9em with a tightened
/// 1.2 line height and no first-line indent. The card background itself is
/// painted by the reader surface; this model only carries the flag and the
/// text metrics, so pagination measures exactly what is painted.
const readerCardFontScale = 0.9;
const readerCardLineHeight = 1.2;

/// A figure caption is set at 0.9em in the theme secondary colour, with 15%
/// of the column kept clear on each side by the reader surface.
const readerCaptionFontScale = 0.9;
const readerCaptionSideInsetFraction = 0.15;

class ReaderRichParagraph {
  const ReaderRichParagraph({
    this.alignment = '',
    this.writing = '',
    this.rule = false,
    this.ruby = const [],
    this.references = const [],
    this.emphasis = const [],
    this.breakBefore = false,
    this.breakAfter = false,
    this.spacing = const ReaderBlockSpacing(),
    this.language = '',
    this.opacity = 1,
    this.heading = 0,
    this.card = false,
    this.caption = false,
    this.ornament = false,
  });
  final String alignment, writing;
  final bool rule;
  final List<ReaderRuby> ruby;
  final List<ReaderNoteReference> references;
  final List<ReaderEmphasis> emphasis;
  final bool breakBefore, breakAfter;
  final ReaderBlockSpacing spacing;
  final String language;
  final double opacity;
  /// 0 for ordinary prose, otherwise the source heading level (1-3).
  final int heading;
  /// A blockquote or a publisher panel container (system panel, letter,
  /// setting box): rendered as a card, never as running prose.
  final bool card;
  /// A figure caption (`figcaption`).
  final bool caption;
  /// A rule paragraph rendered as a centred ornament (`— ✦ —`) instead of
  /// the plain thin line used for `<hr>`.
  final bool ornament;
  ReaderRichParagraph withReferences(List<ReaderNoteReference> value) =>
      ReaderRichParagraph(
        alignment: alignment,
        writing: writing,
        rule: rule,
        ruby: ruby,
        references: value,
        emphasis: emphasis,
        breakBefore: breakBefore,
        breakAfter: breakAfter,
        spacing: spacing,
        language: language,
        opacity: opacity,
        heading: heading,
        card: card,
        caption: caption,
        ornament: ornament,
      );
  ReaderRichParagraph withBreaks({bool before = false, bool after = false}) =>
      ReaderRichParagraph(
        alignment: alignment,
        writing: writing,
        rule: rule,
        ruby: ruby,
        references: references,
        emphasis: emphasis,
        breakBefore: breakBefore || before,
        breakAfter: breakAfter || after,
        spacing: spacing,
        language: language,
        opacity: opacity,
        heading: heading,
        card: card,
        caption: caption,
        ornament: ornament,
      );
  ReaderRichParagraph withSpacing(ReaderBlockSpacing value) =>
      ReaderRichParagraph(
        alignment: alignment,
        writing: writing,
        rule: rule,
        ruby: ruby,
        references: references,
        emphasis: emphasis,
        breakBefore: breakBefore,
        breakAfter: breakAfter,
        spacing: spacing.merge(value),
        language: language,
        opacity: opacity,
        heading: heading,
        card: card,
        caption: caption,
        ornament: ornament,
      );
  ReaderRichParagraph replaceSpacing(ReaderBlockSpacing value) =>
      ReaderRichParagraph(
        alignment: alignment,
        writing: writing,
        rule: rule,
        ruby: ruby,
        references: references,
        emphasis: emphasis,
        breakBefore: breakBefore,
        breakAfter: breakAfter,
        spacing: value,
        language: language,
        opacity: opacity,
        heading: heading,
        card: card,
        caption: caption,
        ornament: ornament,
      );
  ReaderRichParagraph withPublisherLanguage(ReaderRichParagraph value) =>
      ReaderRichParagraph(
        alignment: alignment,
        writing: writing,
        rule: rule,
        ruby: ruby,
        references: references,
        emphasis: emphasis,
        breakBefore: breakBefore,
        breakAfter: breakAfter,
        spacing: spacing,
        language: value.language,
        opacity: value.opacity,
        heading: heading,
        card: card,
        caption: caption,
        ornament: ornament,
      );
  ReaderRichParagraph get withoutSpacing =>
      spacing.empty ? this : replaceSpacing(const ReaderBlockSpacing());
  double gapBefore(
    ReaderRichParagraph? previous, {
    required double font,
    required double lineHeight,
    required double width,
    required double defaultGap,
    bool overrideGap = false,
  }) => spacing.gapBefore(
    previous?.spacing,
    font: font,
    lineHeight: lineHeight,
    width: width,
    defaultGap: defaultGap,
    overrideGap: overrideGap,
  );
  bool get allowsIndent =>
      heading == 0 &&
      !card &&
      !caption &&
      !const {'center', 'right', 'end'}.contains(alignment);
  bool get empty =>
      alignment.isEmpty &&
      writing.isEmpty &&
      !rule &&
      ruby.isEmpty &&
      references.isEmpty &&
      emphasis.isEmpty &&
      !breakBefore &&
      !breakAfter &&
      spacing.empty &&
      language.isEmpty &&
      opacity == 1 &&
      heading == 0 &&
      !card &&
      !caption &&
      !ornament;
  int emphasisAt(int offset) {
    var mask = 0;
    for (final run in emphasis) {
      if (run.start <= offset && offset < run.end) mask |= run.mask;
    }
    return mask;
  }

  static TextStyle emphasized(TextStyle base, int mask) => mask == 0
      ? base
      : base.copyWith(
          fontWeight: mask & 1 != 0 ? FontWeight.w700 : base.fontWeight,
          fontStyle: mask & 2 != 0 ? FontStyle.italic : base.fontStyle,
          decoration: mask & 4 != 0
              ? TextDecoration.underline
              : base.decoration,
        );
  List<InlineSpan> spans(String text) {
    if (emphasis.isEmpty) return [TextSpan(text: text)];
    final indexed = _ReaderEmphasisIndex(emphasis);
    final boundaries = <int>{
      0,
      text.length,
      for (final run in emphasis) ...[
        run.start.clamp(0, text.length),
        run.end.clamp(0, text.length),
      ],
    }.toList()..sort();
    return [
      for (var i = 0; i < boundaries.length - 1; i++)
        TextSpan(
          text: text.substring(boundaries[i], boundaries[i + 1]),
          style: emphasized(const TextStyle(), indexed.at(boundaries[i])),
        ),
    ];
  }

  TextAlign textAlign(TextAlign fallback) => switch (alignment) {
    'right' || 'end' => TextAlign.end,
    'center' => TextAlign.center,
    'left' || 'start' => TextAlign.start,
    'justify' => TextAlign.justify,
    _ => fallback,
  };
  /// The style actually painted and measured, shared by paint and
  /// pagination: both call this, so a heading never measures at body size.
  /// `secondaryColor` is the theme secondary colour (onSurfaceVariant); when
  /// the caller cannot supply one, headings and captions fall back to the
  /// body ink dimmed to 72%, which reads as secondary in either theme
  /// without ever hard-coding a hue. `headingFontFamily` is the separate
  /// heading typeface (see reader_font_roles.dart); null keeps the body face.
  TextStyle textStyle(
    TextStyle original, {
    Color? secondaryColor,
    String? headingFontFamily,
    List<String>? headingFontFamilyFallback,
  }) {
    var styled = original;
    final secondary =
        secondaryColor ?? original.color?.withValues(alpha: .72);
    if (heading > 0) {
      final scale = readerHeadingFontScales[heading] ?? 1.0;
      styled = styled.copyWith(
        fontSize: (styled.fontSize ?? 19) * scale,
        // A volume heading sits lower on its page; the book gives h1 a 1.6
        // line height while h2/h3 keep the body leading.
        height: heading == 1 ? 1.6 : styled.height,
        color: secondary ?? styled.color,
        fontFamily: headingFontFamily ?? styled.fontFamily,
        fontFamilyFallback:
            headingFontFamilyFallback ?? styled.fontFamilyFallback,
      );
    }
    if (card) {
      styled = styled.copyWith(
        fontSize: (styled.fontSize ?? 19) * readerCardFontScale,
        height: readerCardLineHeight,
      );
    }
    if (caption) {
      styled = styled.copyWith(
        fontSize: (styled.fontSize ?? 19) * readerCaptionFontScale,
        color: secondary ?? styled.color,
      );
    }
    final ink = opacity == 1 || styled.color == null
        ? styled
        : styled.copyWith(
            color: styled.color!.withValues(
              alpha: styled.color!.a * opacity,
            ),
          );
    return ruby.isEmpty
        ? ink
        : ink.copyWith(
            // CJK fonts can have taller ink than their nominal font size. Ruby
            // needs real leading above the base, shared by paint and pagination.
            height: (ink.height ?? 1.72) < 2.5 ? 2.5 : ink.height,
            leadingDistribution: TextLeadingDistribution.proportional,
          );
  }

  Map<String, Object> toJson() => {
    if (language.isNotEmpty) 'lang': language,
    if (opacity != 1) 'opacity': opacity,
    if (alignment.isNotEmpty) 'align': alignment,
    if (writing.isNotEmpty) 'writing': writing,
    if (rule) 'rule': true,
    if (heading > 0) 'h': heading,
    if (card) 'card': true,
    if (caption) 'caption': true,
    if (ornament) 'ornament': true,
    if (breakBefore) 'breakBefore': true,
    if (breakAfter) 'breakAfter': true,
    if (!spacing.empty) 'spacing': spacing.toJson(),
    if (emphasis.isNotEmpty)
      'emphasis': emphasis.map((r) => r.toJson()).toList(),
    if (ruby.isNotEmpty) 'ruby': ruby.map((r) => r.toJson()).toList(),
    if (references.isNotEmpty)
      'refs': references.map((r) => r.toJson()).toList(),
  };
  ReaderRichParagraph slice(int start, int end) => ReaderRichParagraph(
    alignment: alignment,
    writing: writing,
    language: language,
    opacity: opacity,
    rule: rule,
    heading: heading,
    card: card,
    caption: caption,
    ornament: ornament,
    breakBefore: breakBefore && start == 0,
    breakAfter: breakAfter,
    spacing: ReaderBlockSpacing(
      before: start == 0 ? spacing.before : const [],
      leading: start == 0 ? spacing.leading : const [],
      after: spacing.after,
      trailing: spacing.trailing,
    ),
    emphasis: [
      for (final r in emphasis)
        if (r.start < end && r.end > start)
          ReaderEmphasis(
            (r.start - start).clamp(0, end - start),
            (r.end - start).clamp(0, end - start),
            r.mask,
          ),
    ],
    ruby: [
      for (final r in ruby)
        if (r.start < end && r.end > start)
          ReaderRuby(
            (r.start - start).clamp(0, end - start),
            (r.end - start).clamp(0, end - start),
            rubyPart(r, start, end),
          ),
    ],
    references: [
      for (final r in references)
        if (r.start < end && r.end > start)
          ReaderNoteReference(
            (r.start - start).clamp(0, end - start),
            (r.end - start).clamp(0, end - start),
            r.id,
          ),
    ],
  );
  static String rubyPart(ReaderRuby ruby, int start, int end) {
    final letters = ruby.text.characters.toList();
    return _rubyPart(ruby, start, end, letters);
  }

  static String _rubyPart(
    ReaderRuby ruby,
    int start,
    int end,
    List<String> letters,
  ) {
    final a =
        (((start - ruby.start).clamp(0, ruby.end - ruby.start)) /
                (ruby.end - ruby.start) *
                letters.length)
            .floor();
    final b =
        (((end - ruby.start).clamp(0, ruby.end - ruby.start)) /
                (ruby.end - ruby.start) *
                letters.length)
            .floor();
    return letters.sublist(a, b).join();
  }

  factory ReaderRichParagraph.fromJson(Map value, int length) {
    bool range(Map r) =>
        r['start'] is int &&
        r['end'] is int &&
        r['start'] >= 0 &&
        r['end'] > r['start'] &&
        r['end'] <= length;
    return ReaderRichParagraph(
      alignment: '${value['align'] ?? ''}',
      writing: '${value['writing'] ?? ''}',
      language: readerLanguageCode('${value['lang'] ?? ''}'),
      opacity:
          value['opacity'] is num &&
              (value['opacity'] as num).isFinite &&
              value['opacity'] >= 0 &&
              value['opacity'] <= 1
          ? (value['opacity'] as num).toDouble()
          : 1,
      rule: value['rule'] == true,
      heading: value['h'] is int && value['h'] >= 1 && value['h'] <= 3
          ? value['h'] as int
          : 0,
      card: value['card'] == true,
      caption: value['caption'] == true,
      ornament: value['ornament'] == true,
      breakBefore: value['breakBefore'] == true,
      breakAfter: value['breakAfter'] == true,
      spacing: ReaderBlockSpacing.fromJson(value['spacing']),
      emphasis: [
        for (final r
            in value['emphasis'] is List ? value['emphasis'] as List : const [])
          if (r is Map &&
              range(r) &&
              r['mask'] is int &&
              r['mask'] >= 0 &&
              r['mask'] <= 7)
            ReaderEmphasis(r['start'], r['end'], r['mask']),
      ],
      ruby: [
        for (final r
            in value['ruby'] is List ? value['ruby'] as List : const [])
          if (r is Map &&
              range(r) &&
              r['text'] is String &&
              r['text'].length <= 2000)
            ReaderRuby(r['start'], r['end'], r['text']),
      ],
      references: [
        for (final r
            in value['refs'] is List ? value['refs'] as List : const [])
          if (r is Map && range(r) && r['id'] is String)
            ReaderNoteReference(r['start'], r['end'], r['id']),
      ],
    );
  }
}

/// A book-supplied full-bleed page background (volume title, introduction,
/// back cover, song page). `image` is the already-resolved local URL of the
/// book's background art, empty when the page only sets a colour; `color` is
/// the ARGB fallback the book pairs with the art, 0 when none was given.
/// The reader paints this instead of the user's paper on that chapter only.
class ReaderFullBleedBackground {
  const ReaderFullBleedBackground({this.image = '', this.color = 0});
  final String image;
  final int color;
  bool get isEmpty => image.isEmpty && color == 0;
  Map<String, Object> toJson() => {
    if (image.isNotEmpty) 'image': image,
    if (color != 0) 'color': color,
  };
  factory ReaderFullBleedBackground.fromJson(Object? value) {
    if (value is! Map) return const ReaderFullBleedBackground();
    final image = value['image'];
    final color = value['color'];
    return ReaderFullBleedBackground(
      image: image is String && image.length <= 4096 ? image : '',
      color:
          color is int && color >= 0 && color <= 0xFFFFFFFF ? color : 0,
    );
  }
}

/// Optional local EPUB metadata. Body coordinates are always plain UTF-16 text;
/// annotations never become copied text, speech, or an extra paragraph.
class ReaderRichBody {
  const ReaderRichBody(
    this.paragraphs, {
    this.formats = const {},
    this.notes = const {},
    this.revision = '',
    this.coordinateMap,
    this.fullBleed,
  });
  static const prefix = '<!--reader-rich-v1:';
  final List<String> paragraphs;
  final Map<int, ReaderRichParagraph> formats;
  final Map<String, String> notes;
  final String revision;
  final ReaderCoordinateMap? coordinateMap;
  final ReaderFullBleedBackground? fullBleed;
  String encode() {
    if (paragraphs.isEmpty) return '';
    final body = paragraphs.join('\n\n');
    if (formats.isEmpty &&
        notes.isEmpty &&
        revision.isEmpty &&
        coordinateMap == null &&
        (fullBleed == null || fullBleed!.isEmpty)) {
      return body;
    }
    final meta = jsonEncode({
      'count': paragraphs.length,
      'blocks': {for (final e in formats.entries) '${e.key}': e.value.toJson()},
      'notes': notes,
      if (revision.isNotEmpty) 'revision': revision,
      if (coordinateMap != null) 'coordinates': coordinateMap!.toJson(),
      if (fullBleed != null && !fullBleed!.isEmpty)
        'fullBleed': fullBleed!.toJson(),
    });
    return '$body\n\n$prefix${base64Url.encode(utf8.encode(meta))}-->';
  }

  static ReaderRichBody decode(String source) {
    if (!source.contains(prefix)) return ReaderRichBody(source.split('\n\n'));
    final paragraphs = <String>[],
        formats = <int, ReaderRichParagraph>{},
        notes = <String, String>{};
    var revision = '';
    ReaderCoordinateMap? coordinates;
    ReaderFullBleedBackground? fullBleed;
    for (final part in source.split('\n\n')) {
      if (!part.startsWith(prefix) || !part.endsWith('-->')) {
        paragraphs.add(part);
        continue;
      }
      final value = jsonDecode(
        utf8.decode(
          base64Url.decode(part.substring(prefix.length, part.length - 3)),
        ),
      );
      if (value is! Map ||
          value['count'] is! int ||
          value['count'] > paragraphs.length ||
          value['count'] < 0 ||
          value['blocks'] is! Map ||
          value['notes'] is! Map) {
        throw const FormatException('原书排版数据格式有误');
      }
      final base = paragraphs.length - (value['count'] as int);
      revision = value['revision'] is String
          ? value['revision']
          : 'epub-rich-v1';
      if (value['coordinates'] != null) {
        coordinates = ReaderCoordinateMap.fromJson(
          value['coordinates'],
          paragraphs.join('\n\n').length,
        );
      }
      if (value['fullBleed'] != null) {
        final bleed = ReaderFullBleedBackground.fromJson(value['fullBleed']);
        if (!bleed.isEmpty) fullBleed = bleed;
      }
      for (final e in (value['blocks'] as Map).entries) {
        final index = int.tryParse('${e.key}');
        if (index != null &&
            index >= 0 &&
            base + index < paragraphs.length &&
            e.value is Map) {
          formats[base + index] = ReaderRichParagraph.fromJson(
            e.value,
            paragraphs[base + index].length,
          );
        }
      }
      for (final e in (value['notes'] as Map).entries) {
        if (e.key is String && e.value is String && e.value.length <= 32000) {
          notes[e.key] = e.value;
        }
      }
    }
    return ReaderRichBody(
      paragraphs,
      formats: formats,
      notes: notes,
      revision: revision,
      coordinateMap: coordinates,
      fullBleed: fullBleed,
    );
  }
}
