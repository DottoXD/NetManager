import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:netmanager/types/database/cell_import_result.dart';
import 'package:netmanager/utils/format_utils.dart';
import 'package:sqflite/sqflite.dart';

const int cellImportBatchSize = 500;

Future<CellImportResult> importCellFile({
  required Database database,
  required String path,
  required bool isClf,
  required void Function(int convertedCells) onProgress,
}) async {
  final ReceivePort messages = ReceivePort();
  Isolate? worker;
  SendPort? ackPort;
  int convertedCells = 0;

  try {
    worker = await Isolate.spawn<List<Object>>(
      _parseCellFile,
      <Object>[path, isClf, messages.sendPort],
      onError: messages.sendPort,
      onExit: messages.sendPort,
      errorsAreFatal: true,
    );

    await for (final dynamic message in messages) {
      if (message is List) {
        throw StateError("Cell parser isolate failed: ${message.first}.");
      }

      if (message == null) {
        throw StateError("Cell parser isolate exited before finishing.");
      }

      if (message is! Map) {
        throw StateError("Unexpected message from cell parser isolate.");
      }

      switch (message["type"]) {
        case "ready":
          ackPort = message["replyTo"] as SendPort;
          break;
        case "batch":
          final List<dynamic> rows = message["rows"] as List<dynamic>;
          final Batch batch = database.batch();

          for (final dynamic rawRow in rows) {
            final List<dynamic> row = rawRow as List<dynamic>;
            batch.insert("cells", {
              "networkgen": row[0] as int,
              "plmn": row[1] as String,
              "cid": row[2] as int,
              "latitude": row[3] as double,
              "longitude": row[4] as double,
              "description": row[5] as String,
              "channelnumber": row[6] as int?,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }

          await batch.commit(noResult: true);
          convertedCells += rows.length;
          onProgress(convertedCells);
          ackPort!.send(true);
          break;
        case "done":
          return CellImportResult(
            convertedCells: convertedCells,
            importedPlmns: (message["plmns"] as List<dynamic>)
                .cast<String>()
                .toSet(),
          );
        case "error":
          throw StateError("Cell parser failed: ${message["error"]}");
        default:
          throw StateError("Unknown cell parser message: ${message["type"]}");
      }
    }

    throw StateError("Cell parser stopped without returning a result");
  } finally {
    worker?.kill(priority: Isolate.immediate);
    messages.close();
  }
}

void _parseCellFile(List<Object> args) async {
  final String path = args[0] as String;
  final bool isClf = args[1] as bool;
  final SendPort output = args[2] as SendPort;
  final ReceivePort acknowledgements = ReceivePort();
  final StreamIterator<dynamic> iterator = StreamIterator<dynamic>(
    acknowledgements,
  );

  try {
    output.send({"type": "ready", "replyTo": acknowledgements.sendPort});

    final Set<String> importedPlmns = {};
    List<List<Object?>> rows = [];

    final Stream<String> lines = File(path)
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    await for (final line in lines) {
      if (line.trim().isEmpty || line.startsWith("#")) continue;

      try {
        final List<String> parts = decodeRow(line, ";");
        String currentPlmn = "";

        if (isClf) {
          if (parts.isNotEmpty && parts[0].length >= 5) {
            currentPlmn = parts[0];
          } else {
            continue;
          }
        } else {
          if (parts.length >= 3) {
            currentPlmn = "${parts[1]}${parts[2]}";
          } else {
            continue;
          }
        }

        if (currentPlmn.trim().isEmpty) continue;

        int networkGen = -1;
        int cid = -1;
        double latitude = 0.0;
        double longitude = 0.0;
        String description = "";
        int? channelNumber;

        if (isClf) {
          if (parts.length < 9) continue;

          final int sys = int.tryParse(parts[8]) ?? 0;
          if (sys == 1) networkGen = 2;
          if (sys == 3) networkGen = 3;
          if (sys == 4) networkGen = 4;
          if (sys == 5) networkGen = 5;

          cid = int.parse(parts[1]);
          latitude = double.parse(parts[4]);
          longitude = double.parse(parts[5]);
          description = parts[7].isNotEmpty
              ? parts[7]
              : (parts.length > 9 ? parts[9] : "");
          channelNumber = null;
        } else {
          if (parts.length < 10) continue;

          final String type = parts[0].toUpperCase();
          if (type == "2G") {
            networkGen = 2;
          } else if (type == "3G") {
            networkGen = 3;
          } else if (type == "4G") {
            networkGen = 4;
          } else if (type == "5G") {
            networkGen = 5;
          }

          latitude = double.parse(parts[7]);
          longitude = double.parse(parts[8]);
          description = parts[9];
          channelNumber = parts.length > 10 ? int.tryParse(parts[10]) : null;

          if (type == "4G") {
            final int tempCi = int.parse(parts[3]);
            final int eNb = int.parse(parts[5]);
            cid = (eNb * 256) + tempCi;
          } else {
            cid = int.parse(parts[3]);
          }
        }

        rows.add([
          networkGen,
          currentPlmn,
          cid,
          latitude,
          longitude,
          description,
          channelNumber,
        ]);
        importedPlmns.add(currentPlmn);
      } catch (_) {
        continue;
      }

      if (rows.length >= cellImportBatchSize) {
        output.send({"type": "batch", "rows": rows});
        if (!await iterator.moveNext()) {
          throw StateError("Database writer stopped acknowledging batches");
        }
        rows = [];
      }
    }

    if (rows.isNotEmpty) {
      output.send({"type": "batch", "rows": rows});
      if (!await iterator.moveNext()) {
        throw StateError(
          "Database writer stopped acknowledging the last batch",
        );
      }
    }

    output.send({"type": "done", "plmns": importedPlmns.toList()});
  } catch (e) {
    output.send({"type": "error", "error": e.toString()});
  } finally {
    await iterator.cancel();
    acknowledgements.close();
  }
}
