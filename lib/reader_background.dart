import 'dart:io';
import 'package:flutter/material.dart';
import 'app_ui.dart';
import 'personal_images.dart';
import 'reader_preferences.dart';

/// Kept behind the whole article. Scrolling, pagination and chrome ticks never
/// reopen the file or decode a screen capture. Only changing the image id does.
///
/// A chapter whose book supplies its own full-bleed background (volume title,
/// introduction, back cover) can pass it in through [bookBackgroundImage] /
/// [bookBackgroundColor]: the user's paper and background image are then
/// skipped for that chapter only, so the book art is not covered. The text
/// colour itself is still the reader's (see [readerFullBleedInk]); pass a
/// [bookBackgroundScrim] above 0 to veil the art behind the text when the art
/// is too busy to read over.
class ReaderBackground extends StatefulWidget {
  const ReaderBackground({
    super.key,
    required this.store,
    required this.preferences,
    required this.paper,
    required this.child,
    this.reduceMotion = false,
    this.bookBackgroundImage,
    this.bookBackgroundColor,
    this.bookBackgroundScrim = 0,
  });
  final ReaderBackgroundStore store;
  final ReaderPreferences preferences;
  final Color paper;
  final Widget child;
  final bool reduceMotion;
  final ImageProvider? bookBackgroundImage;
  final Color? bookBackgroundColor;
  /// 0 keeps the book art untouched; 1 hides it behind the paper colour.
  final double bookBackgroundScrim;
  @override
  State<ReaderBackground> createState() => _ReaderBackgroundState();
}

class _ReaderBackgroundState extends State<ReaderBackground> {
  Future<File?>? _file;
  @override
  void initState() {
    super.initState();
    _resolve();
  }

  void _resolve() {
    _file = widget.store.file(widget.preferences.backgroundImage);
  }

  @override
  void didUpdateWidget(ReaderBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store ||
        oldWidget.preferences.backgroundImage !=
            widget.preferences.backgroundImage) {
      _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    // A book background replaces the reader background for this chapter only;
    // ordinary chapters keep the exact behaviour they had before.
    final bookBackground =
        widget.bookBackgroundImage != null ||
        widget.bookBackgroundColor != null;
    final scrim = widget.bookBackgroundScrim.clamp(0.0, 1.0);
    return ColoredBox(
      color: bookBackground
          ? widget.bookBackgroundColor ?? widget.paper
          : widget.paper,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!bookBackground)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: RepaintBoundary(
                    key: const ValueKey('reader-background-layer'),
                    child: FutureBuilder<File?>(
                      future: _file,
                      initialData: widget.store.resolvedFile(
                        widget.preferences.backgroundImage,
                      ),
                      builder: (context, snapshot) => AnimatedSwitcher(
                        duration: widget.reduceMotion
                            ? Duration.zero
                            : NovelMotion.enter,
                        switchInCurve: NovelMotion.ease,
                        switchOutCurve: NovelMotion.retract,
                        child: snapshot.data == null
                            ? const SizedBox.expand()
                            : Image.file(
                                snapshot.data!,
                                key: ValueKey(snapshot.data!.path),
                                width: double.infinity,
                                height: double.infinity,
                                fit: widget.preferences.backgroundFit,
                                color: widget.paper.withValues(
                                  alpha:
                                      widget.preferences.darkPaper(
                                        Theme.of(context).brightness ==
                                            Brightness.dark,
                                      )
                                      ? (1 - widget.preferences.backgroundOpacity)
                                            .clamp(.55, 1.0)
                                      : 1 - widget.preferences.backgroundOpacity,
                                ),
                                colorBlendMode: BlendMode.srcOver,
                                filterQuality: FilterQuality.low,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.expand(),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (bookBackground && widget.bookBackgroundImage != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: RepaintBoundary(
                    key: const ValueKey('reader-book-background-layer'),
                    child: Image(
                      image: widget.bookBackgroundImage!,
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.low,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          if (bookBackground && scrim > 0)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: widget.paper.withValues(alpha: scrim),
                ),
              ),
            ),
          widget.child,
        ],
      ),
    );
  }
}
