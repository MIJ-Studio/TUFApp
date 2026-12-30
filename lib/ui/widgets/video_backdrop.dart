import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/image_cache_store.dart';
import 'motion.dart';

/// Builds with the thumbnail URL of [videoLink], or of the level [levelId] if there is no link.
/// The URL is null until it is known, and when there is no thumbnail.
class ThumbnailBuilder extends StatelessWidget {
  const ThumbnailBuilder({super.key, required this.videoLink, this.levelId, required this.builder});

  final String? videoLink;
  final int? levelId;
  final Widget Function(BuildContext context, String? url) builder;

  @override
  Widget build(BuildContext context) {
    final thumbnails = AppScope.of(context).thumbnails;
    final id = levelId;
    final link = videoLink ?? (id == null ? null : thumbnails.peekLevelLink(id));

    // Resolved URLs draw right away without a FutureBuilder (so scrolling doesn't create a Future per card).
    if (link != null && thumbnails.isResolved(link)) return builder(context, thumbnails.peek(link));
    if (link == null && (id == null || thumbnails.isLevelKnown(id))) return builder(context, null);

    return FutureBuilder<String?>(
      future: link != null ? thumbnails.resolve(link) : thumbnails.resolveLevel(id!),
      builder: (context, snapshot) => builder(context, snapshot.data),
    );
  }
}

/// Video thumbnail behind a card, slightly blurred and at 25% opacity so the text stays readable.
class VideoBackdrop extends StatelessWidget {
  const VideoBackdrop({super.key, required this.videoLink, this.levelId, required this.hovered});

  static const _opacity = 0.25;
  static const _hoveredOpacity = 0.35;
  static const _lightOpacity = 0.14;
  static const _lightHoveredOpacity = 0.22;

  /// The backdrop is decoded at this width and blurred once in advance.
  /// Blurring while painting would composite a layer per card every frame.
  /// It is about 1/6 of the card width, so on screen it spreads about 6× this value — just enough to recognize shapes.
  /// A blurred image can stay small without showing when stretched. Small images stay in the memory cache,
  /// so scrolling back doesn't decode and blur again (320px would be about 300 KB each).
  static const _decodeWidth = 192;
  static const _blurSigma = 1.5;

  final String? videoLink;

  /// Level whose video is used without a [videoLink].
  final int? levelId;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    return ThumbnailBuilder(
      videoLink: videoLink,
      levelId: levelId,
      builder: (context, url) => url == null ? const SizedBox.shrink() : _image(url, light: light),
    );
  }

  Widget _image(String url, {required bool light}) => _Backdrop(
    image: DiskCachedImage(url, maxWidth: _decodeWidth, blurSigma: _blurSigma),
    opacity: light
        ? (hovered ? _lightHoveredOpacity : _lightOpacity)
        : (hovered ? _hoveredOpacity : _opacity),
  );
}

/// The picture, drawn see-through directly. Opacity widgets would composite a layer per card every frame.
class _Backdrop extends StatefulWidget {
  const _Backdrop({required this.image, required this.opacity});

  final ImageProvider image;
  final double opacity;

  @override
  State<_Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<_Backdrop> with TickerProviderStateMixin {
  /// Fades the picture in once it has loaded.
  late final _appear = AnimationController(vsync: this, duration: Motion.slow);

  /// The opacity itself, moving when the card is hovered.
  late final _opacity = AnimationController(vsync: this, duration: Motion.medium, value: widget.opacity);

  late final Animation<double> _visible = _Product(_appear.drive(CurveTween(curve: Motion.enter)), _opacity);

  @override
  void didUpdateWidget(_Backdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.opacity != oldWidget.opacity) _opacity.animateTo(widget.opacity, curve: Motion.standard);
  }

  @override
  void dispose() {
    _appear.dispose();
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image(
    image: widget.image,
    opacity: _visible,
    fit: BoxFit.cover,
    width: double.infinity,
    height: double.infinity,
    // Stretch the small image smoothly for a blurred look.
    filterQuality: FilterQuality.medium,
    gaplessPlayback: true,
    frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
      if (_appear.isDismissed && !_appear.isAnimating) {
        if (wasSynchronouslyLoaded) {
          _appear.value = 1;
        } else if (frame != null) {
          _appear.forward();
        }
      }
      return child;
    },
    errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
  );
}

class _Product extends CompoundAnimation<double> {
  _Product(Animation<double> first, Animation<double> next) : super(first: first, next: next);

  @override
  double get value => first.value * next.value;
}
