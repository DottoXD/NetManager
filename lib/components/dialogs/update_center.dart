import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netmanager/l10n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

class UpdateCenter extends StatefulWidget {
  const UpdateCenter({super.key, required this.channel});
  final MethodChannel channel;

  @override
  State<UpdateCenter> createState() => _UpdateCenterState();
}

class _UpdateCenterState extends State<UpdateCenter> {
  Map<String, dynamic>? release;
  bool busy = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run({bool install = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      if (install) {
        await widget.channel.invokeMethod<void>('installRelease', {
          'tag': release!['tag'],
        });
      } else {
        release = await widget.channel.invokeMapMethod<String, dynamic>(
          'latestRelease',
        );
        failed = release == null;
      }
    } on PlatformException {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final data = release;
    return AlertDialog(
      title: Text(l.settingsUpdatesTitle),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) const LinearProgressIndicator(),
          if (failed) Text(l.updateCheckFailed),
          if (data != null) ...[
            Text(data['newer'] == true ? l.updateAvailable : l.updateCurrent),
            Text("NetManager ${data['installed']}"),
            const SizedBox(height: 12),
            Text(
              "${data['tag']}",
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(data['notes'] as String),
            if (data['newer'] == true && data['digest'] == null)
              Text(l.updateCheckFailed),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => launchUrl(
            Uri.parse(
              const String.fromEnvironment(
                'RELEASE_HISTORY',
                defaultValue: 'https://github.com/DottoXD/NetManager/releases',
              ),
            ),
            mode: LaunchMode.externalApplication,
          ),
          child: Text(l.releaseHistory),
        ),
        if (!busy && failed && data == null)
          TextButton(
            onPressed: () => _run(),
            child: Text(l.settingsUpdatesTitle),
          ),
        if (!busy && data?['newer'] == true && data?['digest'] != null)
          FilledButton(
            onPressed: () => _run(install: true),
            child: Text(l.downloadUpdate),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.close),
        ),
      ],
    );
  }
}
