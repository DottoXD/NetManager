import 'package:netmanager/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netmanager/components/base/body/speedtest/speedtest.dart';
import 'package:netmanager/utils/speed_methods.dart';

class LiveView extends StatelessWidget {
  final TestStage stage;
  final int ping;
  final double currentSpeed;
  final int unitIndex;

  const LiveView({
    super.key,
    required this.stage,
    required this.ping,
    required this.currentSpeed,
    required this.unitIndex,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    bool showingLatency = stage == TestStage.LATENCY;

    return Column(
      key: const ValueKey("live"),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          switch (stage) {
            TestStage.IDLE => l.speedtestIdle,
            TestStage.LATENCY => l.speedtestLatency,
            TestStage.DOWNLOAD => l.speedtestDownload,
            TestStage.UPLOAD => l.speedtestUpload,
            TestStage.FINISHED => l.speedtestCompleted,
          },
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            letterSpacing: 1,
            fontWeight: FontWeight.bold,
            color: stage == TestStage.LATENCY
                ? Theme.of(context).colorScheme.secondary
                : (stage == TestStage.UPLOAD
                      ? Theme.of(context).colorScheme.tertiary
                      : Theme.of(context).colorScheme.primary),
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Text(
            showingLatency ? "$ping" : formatSpeed(currentSpeed, unitIndex),
            style: Theme.of(context).textTheme.displayLarge?.copyWith(
              fontSize: 56,
              fontWeight: FontWeight.w300,
              fontFeatures: [const FontFeature.tabularFigures()],
            ),
          ),
        ),
        Text(
          showingLatency ? "ms" : getUnitString(unitIndex),
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: Theme.of(context).colorScheme.outline),
        ),
      ],
    );
  }
}
