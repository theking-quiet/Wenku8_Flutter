import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool _registered = false;
void registerAppLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Wenku8 Flutter · 公开源码',
    ], await rootBundle.loadString('assets/licenses/GPL-3.0.txt'));
    yield const LicenseEntryWithLineBreaks(
      ['阅读 · 分叉自 mikufoxxx/Wenku8_Flutter（GPL-3.0）'],
      '本应用基于 mikufoxxx/Wenku8_Flutter（https://github.com/mikufoxxx/Wenku8_Flutter）分叉，按 GPL-3.0 发布。局域网续读与自定义语音接口已随分叉移除；新增书源与多看 EPUB 排版适配。',
    );
    yield LicenseEntryWithLineBreaks(const [
      'Source Han Serif CN / TW · Adobe',
    ], await rootBundle.loadString('assets/fonts/OFL-SourceHanSerif.txt'));
    for (final entry in const {
      'BarlowCondensed': 'Barlow Condensed · Jeremy Tribby',
      'NotoSerifSC': 'Noto Serif SC · Google (Reading Serif Display subset)',
      'SourceHanSans': 'Source Han Sans CN / TW · Adobe',
      'LXGWWenKaiScreen': 'LXGW WenKai GB Screen · LXGW / Klee Project',
      'ZhuqueFangsong': 'Zhuque Fangsong · TrionesType / Alegreya',
      'Iansui': 'Iansui · But Ko / Klee Project',
      'LXGWZhenKai': 'LXGW ZhenKai · LXGW / Klee Project',
      'LXGWMarkerGothic': 'LXGW Marker Gothic · LXGW / Tanugo',
      'Xiaolai': 'Xiaolai · LXGW / Seto / Naikai / cjkFonts',
      'Yozai': 'Yozai · LXGW / Y.OzFont',
      'LXGWWenKaiTC': 'LXGW WenKai TC · LXGW / Klee Project',
      'OpenHuninn': 'jf open Huninn · justfont / Kosugi Maru',
      'GenYoMin2TW': 'GenYoMin 2 TW · ButTaiwan',
      'GenRyuMin2TW': 'GenRyuMin 2 TW · ButTaiwan',
      'GenWanMin2TW': 'GenWanMin 2 TW · ButTaiwan',
      'SmileySans': 'Smiley Sans · atelier-anchor',
      'IBMPlexSerif': 'IBM Plex Serif · IBM',
      'PTSerif': 'PT Serif · ParaType',
      'Spectral': 'Spectral · Production Type',
      'CrimsonPro': 'Crimson Pro · Jacques Le Bailly',
      'Newsreader': 'Newsreader · Production Type',
      'Alegreya': 'Alegreya · Huerta Tipográfica',
      'GentiumBookPlus': 'Gentium Book Plus · SIL International',
      'Bitter': 'Bitter · Sol Matas',
      'LibreBaskerville': 'Libre Baskerville · Impallari Type',
      'OpenSans': 'Open Sans · Steve Matteson',
      'PublicSans': 'Public Sans · USWDS',
      'FiraSans': 'Fira Sans · Mozilla / Carrois',
      'IBMPlexSans': 'IBM Plex Sans · IBM',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.value,
      ], await rootBundle.loadString('assets/fonts/OFL-${entry.key}.txt'));
    }
    // LXGW ZhiSong is IPA Font License v1.0, not OFL: separate file, not OFL-*.
    yield LicenseEntryWithLineBreaks(const [
      'LXGW ZhiSong · LXGW / IPA Font License v1.0',
    ], await rootBundle.loadString('assets/fonts/IPA-LXGWZhiSong.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'edge-tts protocol · rany',
    ], await rootBundle.loadString('assets/licenses/edge-tts.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'libmobi · Bartek Fabiszewski',
    ], await rootBundle.loadString('assets/licenses/libmobi.txt'));
    for (final item in const {
      'jsoup · Jonathan Hedley': 'jsoup',
      'commonmark-java · Atlassian': 'commonmark',
      'PDFBox Android · Apache Software Foundation / Tom Roush': 'pdfbox',
      'PDFBox / FontBox notices': 'pdfbox-notice',
      'Apache POI HWPF and document dependencies': 'poi',
      'Bouncy Castle': 'bouncycastle',
      'OpenJDK desugaring · Oracle / Google': 'desugar-jdk',
      'OpenCC dictionaries · BYVoid and contributors': 'opencc',
      'juniversalchardet · MPL 1.1 · Mozilla / Kohei Taketa / Alberto Fernández':
          'juniversalchardet',
      'Cronet · Chromium and bundled third-party components': 'cronet',
      'Dart Jieba and bundled Jieba segmentation dictionary': 'dart-jieba',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        item.key,
      ], await rootBundle.loadString('assets/licenses/${item.value}.txt'));
    }
  });
}
