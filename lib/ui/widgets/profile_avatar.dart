import 'package:material_ui/material_ui.dart';

import '../../core/models/pass.dart';
import 'common.dart';

/// Round avatar. Falls back to the Discord picture if the TUF upload fails, then to a person icon.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.avatar, required this.size});

  final AvatarUrls avatar;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = Icon(Icons.person, size: size * 0.6, color: colors.onSurfaceVariant);
    final urls = [?avatar.primary, if (avatar.fallback != avatar.primary) ?avatar.fallback];

    Widget picture(int index) => index >= urls.length
        ? placeholder
        : Image(
            image: NetworkIcon.provider(context, urls[index], size),
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => picture(index + 1),
          );

    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(shape: BoxShape.circle, color: colors.surfaceContainerHighest),
      child: picture(0),
    );
  }
}
