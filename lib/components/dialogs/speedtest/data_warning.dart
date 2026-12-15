import 'package:material_ui/material_ui.dart';
import 'package:netmanager/l10n/app_localizations.dart';

Future<bool> confirmMobileData(BuildContext context, {int? minutes}) async {
  final l = AppLocalizations.of(context)!;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.signal_cellular_alt),
      title: Text(l.mobileDataTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.mobileDataWarning),
          if (minutes != null) ...[
            const SizedBox(height: 12),
            Text(
              l.mobileDataRepeat(minutes),
              style: Theme.of(ctx).textTheme.titleSmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(minutes == null ? l.speedtestStart : l.schedule),
        ),
      ],
    ),
  );
  return result == true;
}
