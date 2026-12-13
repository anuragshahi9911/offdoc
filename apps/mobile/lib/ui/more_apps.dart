import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'common.dart';
import 'theme.dart';

/// Slothtech's other apps, built into OffDoc (no web view: OffDoc has no internet access).
/// A tap opens the app's site in the phone's browser; OffDoc itself sends nothing.
/// Names, lines and icons match slothtechsolutions.com (src/config/site.ts); update both together.
class SlothtechApp {
  const SlothtechApp(this.name, this.line, this.icon, this.url);
  final String name, line, icon, url;
}

const slothtechApps = [
  SlothtechApp('PeyCoIn', 'Split any bill with anyone, anywhere, and always know who owes what.', 'assets/apps/peycoin-128.png', 'https://pey.co.in/'),
  SlothtechApp('Valise', 'Dress well and pack light, from the clothes you already own.', 'assets/apps/valise-128.png', 'https://wearvalise.com/'),
  SlothtechApp('Kindstride', 'A voice-first AI coach and physio guide for strength and everyday mobility.', 'assets/apps/kindstride-128.png', 'https://kindstride.app/'),
];

const slothtechSite = 'https://www.slothtechsolutions.com/#products';

/// Tells the site a visit came from OffDoc (nothing about the person).
Uri _withSource(String url) {
  final u = Uri.parse(url);
  return u.replace(queryParameters: {...u.queryParameters, 'utm_source': 'offdoc', 'utm_medium': 'app'});
}

Future<void> openSlothtech(BuildContext context, String url) async {
  final ok = await launchUrl(_withSource(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, 'No browser found to open this link.', error: true);
}

/// "More from Slothtech": the quiet last section of the Tools page.
class MoreFromSlothtech extends StatelessWidget {
  const MoreFromSlothtech({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHead('More from Slothtech'),
      Grouped(children: [
        for (final a in slothtechApps)
          InkWell(
            onTap: () => openSlothtech(context, a.url),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: Image.asset(a.icon, width: 42, height: 42, cacheWidth: 126, filterQuality: FilterQuality.medium),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.name, style: Txt.bodyStrong(context)),
                    Text(a.line, maxLines: 3, overflow: TextOverflow.ellipsis, style: Txt.small(context)),
                  ]),
                ),
                const SizedBox(width: 8),
                Icon(LucideIcons500.externalLink, size: 18, color: t.ink3),
              ]),
            ),
          ),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Center(
          child: TextButton(
            onPressed: () => openSlothtech(context, slothtechSite),
            child: Text('All apps on slothtechsolutions.com', style: manrope(14, 600, color: t.pen)),
          ),
        ),
      ),
    ]);
  }
}
