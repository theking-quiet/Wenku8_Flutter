import 'app_typography.dart';
import 'font_catalog.dart';

/// Duokan-style font roles: body text always uses a full-library face, while
/// headings and special paragraphs may use a style face. Only the split and
/// the fallback chains live here; storage of the two choices and the settings
/// UI are wired by the caller (see the handoff note in the fork task).
///
/// Body-safe classification follows the catalogue itself: every face except
/// the 3.1 MB marker face (霞鹜漫黑), whose size and display purpose mark it
/// as a style face, is listed as a full text face (小赖 / 悠哉 are described
/// in the catalogue as 字库较全). This is a catalogue-based judgement, not a
/// glyph-coverage audit: a face newly added to the catalogue must be
/// classified here before it is offered as a body font.
const readerBodySafeFontIds = {
  'system',
  'sourceHanSerif',
  'sourceHanSans',
  'lxgwWenKai',
  'zhuqueFangsong',
  'iansui',
  'lxgwZhenKai',
  'xiaolai',
  'yozai',
  'sourceHanSerifTW',
  'sourceHanSansTW',
  'lxgwWenKaiTC',
  'openHuninn',
};

/// Every catalogue face may be used for headings and special paragraphs:
/// those are short runs, so a style face can never strand body text.
const readerHeadingFontIds = {
  'system',
  'sourceHanSerif',
  'sourceHanSans',
  'lxgwWenKai',
  'zhuqueFangsong',
  'iansui',
  'lxgwZhenKai',
  'lxgwMarkerGothic',
  'xiaolai',
  'yozai',
  'sourceHanSerifTW',
  'sourceHanSansTW',
  'lxgwWenKaiTC',
  'openHuninn',
};

bool readerFontIsBodySafe(String id) => readerBodySafeFontIds.contains(id);

/// Catalogue faces offered for body text, in catalogue order, plus the
/// system face first. User-imported faces (`font_…`) are not listed: their
/// coverage is unknown, so they stay heading-only until classified.
List<DownloadableFont> get readerBodyFonts => [
  for (final font in downloadableFonts)
    if (readerBodySafeFontIds.contains(font.id)) font,
];

/// Catalogue faces offered for headings and special paragraphs.
List<DownloadableFont> get readerHeadingFonts => [
  for (final font in downloadableFonts)
    if (readerHeadingFontIds.contains(font.id)) font,
];

/// Full fallback chain for body text: the chosen face, then system Chinese
/// serif names, then the generic serif family. Pass the result as
/// `TextStyle.fontFamilyFallback` so a missing glyph degrades instead of
/// showing tofu. A null family (system face) starts at the system names.
List<String> readerBodyFontFallback(String? family) => [
  if (family != null && family.isNotEmpty) family,
  'Songti SC',
  'STSong',
  'Songti',
  'SimSun',
  'serif',
];

/// Full fallback chain for headings and special paragraphs: the chosen face,
/// then system Chinese kai names, then system sans names, then generic
/// sans-serif. Kai first keeps the book feel; the sans names guarantee a
/// face exists even where no kai is installed.
List<String> readerHeadingFontFallback(String? family) => [
  if (family != null && family.isNotEmpty) family,
  'Kaiti SC',
  'STKaiti',
  'Kaiti',
  'PingFang SC',
  'STHeiti',
  'Heiti SC',
  'sans-serif',
];

/// Resolve a stored font id to its Flutter family, or null for the system
/// face. Mirrors `UserFontStore.family` without needing the store.
String? readerFontFamilyForId(String id) =>
    AppTypeface.fromRecord(id).family;
