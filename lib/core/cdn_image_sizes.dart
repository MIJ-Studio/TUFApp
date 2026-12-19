/// Smaller copies of TUF CDN images.
///
/// The CDN keeps each image in a few sizes (`.../images/<type>/<id>/original`, `/medium`, `/small`, ...), the same
/// ones the website picks from. Icons are shown at 14–48 px, so the 64 or 128 px copy is enough: a tag icon is
/// about 6 KB instead of 130 KB. The sizes per type follow the server's image types (cdnService/config.ts).
abstract final class CdnImageSizes {
  /// Widths of the copies of each image type, smallest first, without the original.
  static const _widths = <String, List<(String, int)>>{
    'difficulty_icon': _icon,
    'curation_icon': _icon,
    'tag_icon': _icon,
    'pack_icon': _icon,
    'cluster_icon': _icon,
    'mod_icon': _icon,
    'tournament_placement_icon': _icon,
    'profile': [('thumbnail', 64), ('small', 128), ('medium', 256), ('large', 512)],
    'banner': [('small', 640), ('medium', 854), ('large', 1280)],
    'thumbnail': [('small', 100), ('medium', 200), ('large', 400)],
    'level_thumbnail': [('thumbnail', 75), ('small', 150), ('medium', 300), ('large', 600)],
  };

  static const _icon = [('small', 64), ('medium', 128)];

  /// `/images/<type>/<id>/<size>` at the end of a CDN address (an animated `original_animated` doesn't match).
  static final _sized = RegExp(r'/images/([A-Za-z0-9_]+)/([^/?#]+)/(original|large|medium|small|thumbnail)(?=$|[?#])');

  /// The smallest copy of [url] at least [width] pixels wide, or [url] itself when it isn't a TUF CDN image, no
  /// copy is wide enough, or [url] already names a smaller one.
  static String fitting(String url, int width) {
    final match = _sized.firstMatch(url);
    if (match == null || !Uri.parse(url).host.endsWith('tuforums.com')) return url;
    final widths = _widths[match.group(1)!.toLowerCase()];
    if (widths == null) return url;

    final current = match.group(3)!;
    final currentWidth = current == 'original' ? null : widths.where((size) => size.$1 == current).firstOrNull?.$2;
    for (final (name, size) in widths) {
      if (size < width) continue;
      // Never swap for a larger copy than the one asked for.
      if (currentWidth != null && size >= currentWidth) return url;
      return url.replaceRange(match.end - current.length, match.end, name);
    }
    return url;
  }
}
