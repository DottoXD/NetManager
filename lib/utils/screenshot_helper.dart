import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:netmanager/l10n/app_localizations.dart';
import 'package:path_provider/path_provider.dart';

class ScreenshotHelper {
  static Future<void> captureAndShare({
    required BuildContext context,
    required GlobalKey captureKey,
    required MethodChannel platform,
  }) async {
    final AppLocalizations appLocalizations = AppLocalizations.of(context)!;

    try {
      final dir = await getTemporaryDirectory();

      final exportFolder = Directory("${dir.path}/exports");
      if (!exportFolder.existsSync()) {
        await exportFolder.create();
      }

      RenderRepaintBoundary boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;

      if (!context.mounted) return;

      final double devicePixelRatio = MediaQuery.of(context).devicePixelRatio
          .clamp(1.0, 1.5);
      final image = await boundary.toImage(pixelRatio: devicePixelRatio);
      ByteData? byteData = await image.toByteData(format: ImageByteFormat.png);
      image.dispose();
      Uint8List pngBytes = byteData!.buffer.asUint8List();
      final file = File(
        "${exportFolder.path}/${DateTime.now().toIso8601String().replaceAll(":", "-")}.png",
      );
      await file.writeAsBytes(pngBytes);

      try {
        await platform.invokeMethod("share", {"path": file.path});

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(appLocalizations.screenshotSaved(file.path)),
              showCloseIcon: true,
            ),
          );
        }
      } on PlatformException catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "${appLocalizations.shareFileError} (${e.message ?? e.code}).",
              ),
              showCloseIcon: true,
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        await platform.invokeMethod<bool>("showToast", {
          "message": AppLocalizations.of(context)!.unexpectedError,
        });
      }
    }
  }
}
