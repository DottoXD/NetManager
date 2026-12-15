import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netmanager/components/base/body/speedtest/widgets/live_view.dart';
import 'package:netmanager/components/base/body/speedtest/speedtest.dart';
import 'package:netmanager/l10n/app_localizations.dart';

void main() {
  testWidgets('Spanish speed test phases', (tester) async {
    for (final stage in TestStage.values) {
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body:LiveView(stage:stage,ping:0,currentSpeed:0,unitIndex:0)),
      ));
      await tester.pumpAndSettle();
      expect(find.text(['En espera','Latencia','Descarga','Subida','FINALIZADA'][stage.index]),findsOneWidget);
    }
  });
}
