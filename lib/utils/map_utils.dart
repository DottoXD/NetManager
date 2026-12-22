import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:netmanager/types/database/cell_tower.dart';
import 'package:netmanager/types/database/database_cell.dart';

List<CellTower> clusterMapTowers(
  List<CellTower> rawTowers,
  double currentZoom,
) {
  if (rawTowers.isEmpty) return <CellTower>[];

  final processedList = <CellTower>[];
  final clusterCounts = <int>[];
  final clusterKeys = <_GridKey>[];
  final buckets = <_GridKey, List<int>>{};
  const distance = Distance();

  final isZoomedOut = currentZoom < 13.0;
  final distanceThreshold = isZoomedOut ? 1500.0 : 20.0;
  final gridSize = distanceThreshold;

  for (final tower in rawTowers) {
    final towerPosition = tower.getLatLng();
    final towerKey = _gridKey(towerPosition, gridSize);
    final candidates = <int>[];

    for (var dx = -1; dx <= 1; dx++) {
      for (var dy = -1; dy <= 1; dy++) {
        for (var dz = -1; dz <= 1; dz++) {
          final key = _GridKey(
            towerKey.x + dx,
            towerKey.y + dy,
            towerKey.z + dz,
          );
          final bucket = buckets[key];
          if (bucket != null) candidates.addAll(bucket);
        }
      }
    }

    candidates.sort();
    var isMerged = false;

    for (final index in candidates) {
      final existingTower = processedList[index];
      final dist = distance.as(
        LengthUnit.Meter,
        towerPosition,
        existingTower.getLatLng(),
      );

      if (dist > distanceThreshold) continue;

      final oldKey = clusterKeys[index];
      if (isZoomedOut) {
        final currentCount = clusterCounts[index];
        final newCount = currentCount + 1;
        final newLat =
            ((existingTower.latitude * currentCount) + tower.latitude) /
            newCount;
        final newLon =
            ((existingTower.longitude * currentCount) + tower.longitude) /
            newCount;

        processedList[index] = CellTower(
          latitude: newLat,
          longitude: newLon,
          cells: const [],
        );
        clusterCounts[index] = newCount;

        _removeFromBucket(buckets, oldKey, index);

        final newKey = _gridKey(LatLng(newLat, newLon), gridSize);
        clusterKeys[index] = newKey;
        (buckets[newKey] ??= <int>[]).add(index);
      } else {
        final combinedCells = List<DatabaseCell>.from(existingTower.cells)
          ..addAll(tower.cells);
        processedList[index] = CellTower(
          latitude: existingTower.latitude,
          longitude: existingTower.longitude,
          cells: combinedCells,
        );
        clusterCounts[index]++;
      }

      isMerged = true;
      break;
    }

    if (!isMerged) {
      final index = processedList.length;
      processedList.add(
        CellTower(
          latitude: tower.latitude,
          longitude: tower.longitude,
          cells: List<DatabaseCell>.from(tower.cells),
        ),
      );
      clusterCounts.add(1);
      clusterKeys.add(towerKey);
      (buckets[towerKey] ??= <int>[]).add(index);
    }
  }

  return processedList;
}

List<CellTower> clusterMapTowersWorker(List<Object?> message) {
  final towers = message[0] as List<CellTower>;
  final zoom = message[1] as double;

  return clusterMapTowers(towers, zoom);
}

Future<List<CellTower>> clusterMapTowersInBackground(
  List<CellTower> rawTowers,
  double currentZoom,
) {
  return compute<List<Object?>, List<CellTower>>(
    clusterMapTowersWorker,
    <Object?>[rawTowers, currentZoom],
  );
}

void _removeFromBucket(
  Map<_GridKey, List<int>> buckets,
  _GridKey key,
  int index,
) {
  final bucket = buckets[key];

  if (bucket == null) return;

  bucket.remove(index);
  if (bucket.isEmpty) buckets.remove(key);
}

_GridKey _gridKey(LatLng point, double gridSizeMeters) {
  const earthRadiusMeters = 6371000.0;
  final latitude = point.latitude * math.pi / 180.0;
  final longitude = point.longitude * math.pi / 180.0;
  final cosLatitude = math.cos(latitude);

  final x = earthRadiusMeters * cosLatitude * math.cos(longitude);
  final y = earthRadiusMeters * cosLatitude * math.sin(longitude);
  final z = earthRadiusMeters * math.sin(latitude);

  return _GridKey(
    (x / gridSizeMeters).floor(),
    (y / gridSizeMeters).floor(),
    (z / gridSizeMeters).floor(),
  );
}

class _GridKey {
  const _GridKey(this.x, this.y, this.z);

  final int x;
  final int y;
  final int z;

  @override
  bool operator ==(Object other) =>
      other is _GridKey && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);
}
