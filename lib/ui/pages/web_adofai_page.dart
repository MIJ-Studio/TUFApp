import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/level.dart';
import '../../core/web_adofai.dart';
import '../widgets/common.dart';
import '../widgets/embedded_page.dart';

/// A level in Web ADOFAI, which shows its chart without the game.
class WebAdofaiPage extends StatefulWidget {
  const WebAdofaiPage({super.key, required this.level});

  final Level level;

  static Future<void> open(BuildContext context, Level level) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => WebAdofaiPage(level: level)));

  @override
  State<WebAdofaiPage> createState() => _WebAdofaiPageState();
}

class _WebAdofaiPageState extends State<WebAdofaiPage> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    final level = widget.level;
    void openBrowser() => AppScope.of(context).openLink(WebAdofai.levelUrl(level.id));

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: l10n.back,
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text('#${level.id} ${level.song}', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: l10n.openInBrowser, onPressed: openBrowser, icon: const Icon(Icons.open_in_new)),
          const SizedBox(width: 8),
        ],
      ),
      body: _failed
          ? Center(
              child: EmptyState(
                icon: const Icon(Icons.cloud_off),
                title: l10n.couldntOpenWebAdofai,
                action: FilledButton.icon(
                  onPressed: openBrowser,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(l10n.openInBrowser),
                ),
              ),
            )
          : EmbeddedPage(
              url: WebAdofai.levelUrl(level.id, embed: true),
              takesKeys: true,
              // The close button of its first dialog leads to its level list; go back to the level instead.
              onUrlChanged: (url) {
                if (WebAdofai.isLevelList(url) && (ModalRoute.of(context)?.isCurrent ?? false)) {
                  Navigator.of(context).pop();
                }
              },
              onUnavailable: () {
                if (mounted) setState(() => _failed = true);
              },
            ),
    );
  }
}
