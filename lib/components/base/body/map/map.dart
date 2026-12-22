import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:netmanager/components/base/body/map/widgets/live_map.dart';
import 'package:netmanager/components/dialogs/error.dart';
import 'package:netmanager/components/floating/filter_button.dart';
import 'package:netmanager/components/modals/map_filters_modal.dart';
import 'package:netmanager/components/modals/record/record_modal.dart';
import 'package:netmanager/components/modals/record/record_sheet.dart';
import 'package:netmanager/database/cell_database.dart';
import 'package:netmanager/database/speedtest_database.dart';
import 'package:netmanager/l10n/app_localizations.dart';
import 'package:netmanager/types/database/cell_tower.dart';
import 'package:netmanager/types/events/mobile_netmanager_event.dart';
import 'package:netmanager/types/events/netmanager_event.dart';
import 'package:netmanager/types/map/tower_filter.dart';
import 'package:netmanager/utils/cell_utils.dart';
import 'package:netmanager/components/base/body/map/widgets/map_overlay.dart';
import 'package:netmanager/types/cell/sim_data.dart';
import 'package:netmanager/types/recording/recorded_data.dart';
import 'package:netmanager/types/recording/record.dart';
import 'package:netmanager/utils/map_utils.dart';
import 'package:netmanager/utils/record_utils.dart';
import 'package:netmanager/utils/recording_worker.dart';
import 'package:netmanager/utils/simdata_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:latlong2/latlong.dart';

class MapBody extends StatefulWidget {
  const MapBody(
    this.platform,
    this.sharedPreferences,
    this.platformSignalNotifier,
    this.recordingActionNotifier,
    this.updateIntervalNotifier,
    this.metricSystemNotifier,
    this.mapTilesTemplateNotifier,
    this.databaseCellsInMapNotifier,
    this.externalDatabaseNotifier,
    this.bearingLineNotifier, {
    super.key,
    this.onPositionButtonPressed,
    this.onRecordButtonPressed,
    this.isActive = true,
  });

  final MethodChannel platform;
  final SharedPreferences sharedPreferences;
  final ValueNotifier<int> platformSignalNotifier;
  final ValueNotifier<bool> recordingActionNotifier;

  final ValueNotifier<int> updateIntervalNotifier;
  final ValueNotifier<bool> metricSystemNotifier;
  final ValueNotifier<String> mapTilesTemplateNotifier;
  final ValueNotifier<bool> databaseCellsInMapNotifier;
  final ValueNotifier<bool> externalDatabaseNotifier;
  final ValueNotifier<bool> bearingLineNotifier;

  final ValueSetter<VoidCallback>? onPositionButtonPressed;
  final ValueSetter<VoidCallback>? onRecordButtonPressed;
  final bool isActive;

  @override
  State<MapBody> createState() => _MapBodyState();
}

class _MapBodyState extends State<MapBody> with SingleTickerProviderStateMixin {
  late MethodChannel platform;
  late SharedPreferences sharedPreferences;
  late ValueNotifier<bool> recordingActionNotifier;

  late VoidCallback _signalListener;
  late VoidCallback _updateIntervalListener;

  final MapController _mapController = MapController();
  late http.Client _tileHttpClient;
  late NetworkTileProvider _tileProvider;
  late AnimationController _animationController;
  VoidCallback? _cameraAnimationListener;
  late AppLocalizations _appLocalizations;

  RecordedData? _activeReplayData;
  final ValueNotifier<List<Record>> _liveRecordsNotifier = ValueNotifier(
    <Record>[],
  );
  Record? _selectedRecord;

  Timer? _timer;
  Timer? _liveRecordTimer;
  LatLng? _currentLocation;
  final ValueNotifier<LatLng?> _currentLocationNotifier = ValueNotifier(null);
  Timer? _mapLoadingDebounce;

  LatLng? _lastLocation;
  LatLng? _lastSavedLocation;
  DateTime? _lastUpdateTime;
  double _speedKmh = 0.0;

  bool _follow = true;
  bool _dialogOpen = false;

  Timer? _cellTimer;
  String cellId = "N/A";
  String signalStrength = "N/A";
  String signalStrengthString = "N/A";

  LatLngBounds? _cachedBounds;
  String _lastPlmn = "";
  bool _isMapReady = false;
  double? _lastQueryZoom;
  bool _towerQueryInProgress = false;
  Timer? _towerDebounce;

  final ValueNotifier<CellTower?> _connectedTowerNotifier = ValueNotifier(null);

  final ValueNotifier<List<CellTower>> _cellTowersNotifier = ValueNotifier([]);

  final ValueNotifier<TowerFilter> _towerFilterNotifier = ValueNotifier(
    const TowerFilter(),
  );

  final ValueNotifier<List<String>> _displayTitlesNotifier = ValueNotifier([
    "N/A",
    "N/A",
    "N/A",
  ]);
  final ValueNotifier<List<String>> _displayValuesNotifier = ValueNotifier([
    "N/A",
    "N/A",
    "N/A",
  ]);

  final ValueNotifier<bool> _mapOverlayNotifier = ValueNotifier(true);
  final ValueNotifier<bool> _mapLoadingNotifier = ValueNotifier(false);
  bool _initialised = false;

  bool get _metricSystem => widget.metricSystemNotifier.value;
  int get _updateInterval => widget.updateIntervalNotifier.value;

  @override
  void initState() {
    super.initState();
    _appLocalizations = AppLocalizations.of(context)!;

    _displayTitlesNotifier.value = <String>[
      _appLocalizations.mapSpeed,
      _appLocalizations.mapCellId,
      _appLocalizations.mapSignal,
    ];

    _animationController = AnimationController(vsync: this);

    platform = widget.platform;
    sharedPreferences = widget.sharedPreferences;
    recordingActionNotifier = widget.recordingActionNotifier;

    _tileHttpClient = RetryClient(http.Client());
    _tileProvider = NetworkTileProvider(httpClient: _tileHttpClient);
    _restoreLastMapLocation();

    widget.databaseCellsInMapNotifier.addListener(_onTowerSettingsChanged);
    widget.externalDatabaseNotifier.addListener(_onTowerSettingsChanged);
    widget.bearingLineNotifier.addListener(_onTowerSettingsChanged);
    _cellTowersNotifier.addListener(_onCellTowersChanged);

    _updateIntervalListener = () {
      _cellTimer?.cancel();
      _timer?.cancel();

      if (widget.isActive && _initialised) {
        startCellTimer();
        updateLocation();
      }
    };

    widget.updateIntervalNotifier.addListener(_updateIntervalListener);

    widget.onRecordButtonPressed?.call(() async {
      if (_activeReplayData != null) {
        _displayTitlesNotifier.value = <String>[
          _appLocalizations.mapSpeed,
          _appLocalizations.mapCellId,
          _appLocalizations.mapSignal,
        ];
        _displayValuesNotifier.value = <String>["N/A", "N/A", "N/A"];

        setState(() {
          _activeReplayData = null;
          recordingActionNotifier.value = false;

          _cellTimer?.cancel();
          startCellTimer();

          _timer?.cancel();
          updateLocation();

          _selectedRecord = null;
          _liveRecordsNotifier.value = <Record>[];
        });

        if (mounted) recenterMap();

        return;
      }

      if (recordingActionNotifier.value == true) {
        try {
          await platform.invokeMethod("stopRecording");
          recordingActionNotifier.value = false;

          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(_appLocalizations.mapRecordingStopped)),
            );

            recenterMap();
            _selectedRecord = null;
            _liveRecordsNotifier.value = <Record>[];
            _liveRecordTimer?.cancel();
            _liveRecordTimer = null;
          }
        } catch (e) {
          if (!_dialogOpen && mounted) {
            _dialogOpen = true;
            showDialog(
              context: context,
              builder: (BuildContext context) {
                return ErrorDialog(
                  e: "${_appLocalizations.mapStopRecording}: $e",
                );
              },
            ).then((_) {
              _dialogOpen = false;
            });
          }
        }

        return;
      }

      showModalBottomSheet(
        context: context,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
        ),
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (BuildContext context) {
          return RecordModal(
            platform: platform,
            recordingActionNotifier: recordingActionNotifier,
            onDataLoaded: (data) {
              try {
                if (data.records.isNotEmpty) {
                  _displayTitlesNotifier.value = [
                    _appLocalizations.mapCarrier,
                    _appLocalizations.mapPlmn,
                    _appLocalizations.mapDate,
                  ];
                  _displayValuesNotifier.value = [
                    data.operator,
                    data.network,
                    _metricSystem
                        ? "${data.date.day}/${data.date.month}"
                        : "${data.date.month}/${data.date.day}",
                  ];

                  setState(() {
                    _activeReplayData = data;
                    recordingActionNotifier.value = true;
                  });
                  if (_currentLocation != null) {
                    animatedUpdate(
                      _mapController.camera.center,
                      LatLng(data.records.first.lat, data.records.first.lon),
                      _mapController.camera.zoom,
                      _mapController.camera.zoom,
                      const Duration(milliseconds: 500),
                    );
                  } else {
                    _mapController.move(
                      LatLng(data.records.first.lat, data.records.first.lon),
                      _mapController.camera.zoom,
                    );
                  }
                }
              } catch (e) {
                if (!_dialogOpen && mounted) {
                  _dialogOpen = true;
                  showDialog(
                    context: context,
                    builder: (BuildContext context) {
                      return ErrorDialog(
                        e: _appLocalizations.mapSelectRecording,
                      );
                    },
                  ).then((_) {
                    _dialogOpen = false;
                  });
                }
              }

              _timer?.cancel();
              _cellTimer?.cancel();
            },
            onRecordingStarted: () {
              if (mounted) setState(() {});
              liveRecordDataPoller();
            },
          );
        },
      );
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onPositionButtonPressed?.call(() {
        if (mounted) recenterMap();
      });
    });

    _signalListener = restartTimer;
    widget.platformSignalNotifier.addListener(_signalListener);
  }

  @override
  void didUpdateWidget(covariant MapBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive == widget.isActive) return;

    if (!widget.isActive) {
      _timer?.cancel();
      _timer = null;
      _cellTimer?.cancel();
      _cellTimer = null;
      _liveRecordTimer?.cancel();
      _liveRecordTimer = null;
      _towerDebounce?.cancel();
      _towerDebounce = null;

      final animationListener = _cameraAnimationListener;
      if (animationListener != null) {
        _animationController.removeListener(animationListener);
        _cameraAnimationListener = null;
      }

      _animationController.stop(canceled: false);
      return;
    }

    if (!_initialised) return;

    if (_activeReplayData == null) {
      unawaited(setLocation(false));
      updateLocation();
      startCellTimer();
    }

    if (recordingActionNotifier.value && _activeReplayData == null) {
      liveRecordDataPoller();
    }

    if (_isMapReady &&
        widget.externalDatabaseNotifier.value &&
        widget.databaseCellsInMapNotifier.value) {
      checkAndLoadTowers(_mapController.camera.visibleBounds);
    }
  }

  void _restoreLastMapLocation() {
    final lat = sharedPreferences.getDouble("mapLastLatitude");
    final lon = sharedPreferences.getDouble("mapLastLongitude");

    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
      return;
    }

    final cached = LatLng(lat, lon);
    if (!cached.isValid) return;

    _currentLocation = cached;
    _lastSavedLocation = cached;
    _currentLocationNotifier.value = cached;
  }

  Future<void> _saveLastMapLocation(LatLng location) async {
    try {
      await sharedPreferences.setDouble("mapLastLatitude", location.latitude);
      await sharedPreferences.setDouble("mapLastLongitude", location.longitude);
    } catch (_) {}
  }

  void _lazyInit() {
    if (_initialised) return;
    _initialised = true;

    if (widget.isActive) {
      unawaited(setLocation(false));
      updateLocation();
      startCellTimer();
    }

    _checkExistingRecording();
  }

  Future<void> _checkExistingRecording() async {
    if (_activeReplayData != null) return;

    try {
      final jsonStr = await platform.invokeMethod("getLiveRecording");

      if (jsonStr != null && jsonStr.toString().isNotEmpty) {
        final existingRecords = await parseLiveRecordingRecordsInBackground(
          jsonStr,
        );

        if (mounted) {
          _liveRecordsNotifier.value = existingRecords;
          setState(() {
            recordingActionNotifier.value = true;
          });

          liveRecordDataPoller();
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    _cellTimer?.cancel();
    _liveRecordTimer?.cancel();
    _mapLoadingDebounce?.cancel();
    _towerDebounce?.cancel();

    widget.platformSignalNotifier.removeListener(_signalListener);
    widget.updateIntervalNotifier.removeListener(_updateIntervalListener);

    widget.databaseCellsInMapNotifier.removeListener(_onTowerSettingsChanged);
    widget.externalDatabaseNotifier.removeListener(_onTowerSettingsChanged);
    widget.bearingLineNotifier.removeListener(_onTowerSettingsChanged);
    _cellTowersNotifier.removeListener(_onCellTowersChanged);

    _mapController.dispose();
    _currentLocationNotifier.dispose();
    _animationController.dispose();
    _tileHttpClient.close();

    _cellTowersNotifier.dispose();
    _liveRecordsNotifier.dispose();
    _displayTitlesNotifier.dispose();
    _displayValuesNotifier.dispose();
    _mapOverlayNotifier.dispose();
    _mapLoadingNotifier.dispose();
    _connectedTowerNotifier.dispose();
    _towerFilterNotifier.dispose();

    super.dispose();
  }

  Future<void> setLocation(bool init) async {
    if (_activeReplayData != null) return;

    try {
      final String? jsonString = await platform.invokeMethod<String>(
        "getLocation",
      );

      if (!mounted ||
          !widget.isActive ||
          jsonString == null ||
          jsonString.trim().isEmpty) {
        return;
      }

      final decoded = json.decode(jsonString);
      if (decoded is! List ||
          decoded.length < 2 ||
          decoded[0] is! num ||
          decoded[1] is! num) {
        return;
      }

      final lat = (decoded[0] as num).toDouble();
      final lon = (decoded[1] as num).toDouble();
      if (!lat.isFinite || !lon.isFinite) {
        return;
      }

      final newLocation = LatLng(lat, lon);
      if (!newLocation.isValid) return;

      final oldLocation = _currentLocation;

      if (_lastLocation != null && _lastUpdateTime != null) {
        if (newLocation.latitude != _lastLocation!.latitude ||
            newLocation.longitude != _lastLocation!.longitude) {
          final dist = const Distance().as(
            LengthUnit.Meter,
            _lastLocation!,
            newLocation,
          );
          final elapsed =
              DateTime.now().difference(_lastUpdateTime!).inMilliseconds /
              1000.0;
          if (elapsed > 0) {
            _speedKmh = (dist / elapsed) * 3.6;
            if (_speedKmh > 500) _speedKmh = 0;
          }
          _lastLocation = newLocation;
          _lastUpdateTime = DateTime.now();
        } else if (DateTime.now().difference(_lastUpdateTime!).inSeconds > 10) {
          _speedKmh = 0.0;
        }
      } else {
        _lastLocation = newLocation;
        _lastUpdateTime = DateTime.now();
      }

      _currentLocation = newLocation;
      _currentLocationNotifier.value = newLocation;

      final lastSavedLocation = _lastSavedLocation;
      final shouldSaveLocation =
          lastSavedLocation == null ||
          const Distance().as(
                LengthUnit.Meter,
                lastSavedLocation,
                newLocation,
              ) >=
              50.0;

      if (shouldSaveLocation) {
        _lastSavedLocation = newLocation;
        unawaited(_saveLastMapLocation(newLocation));
      }

      if (widget.isActive && _isMapReady && (init || _follow)) {
        final distanceFromCamera = const Distance().as(
          LengthUnit.Meter,
          _mapController.camera.center,
          newLocation,
        );

        final minimumMoveMeters = init ? 3.0 : 15.0;
        if (distanceFromCamera >= minimumMoveMeters) {
          if (oldLocation == null) {
            _mapController.move(newLocation, _mapController.camera.zoom);
          } else {
            animatedUpdate(
              _mapController.camera.center,
              newLocation,
              _mapController.camera.zoom,
              _mapController.camera.zoom,
              const Duration(milliseconds: 500),
            );
          }
        }
      }
    } catch (e) {
      if (!_dialogOpen && mounted && widget.isActive) {
        _dialogOpen = true;
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: "${_appLocalizations.map}: $e");
          },
        ).then((_) {
          _dialogOpen = false;
        });
      }
    }
  }

  void recenterMap() {
    setState(() {
      _follow = true;
    });

    setLocation(true);
  }

  void updateLocation() {
    _timer?.cancel();
    if (!mounted || !widget.isActive) {
      _timer = null;
      return;
    }

    _timer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (mounted && widget.isActive) unawaited(setLocation(false));
    });
  }

  void updateCellInfo() async {
    try {
      final jsonStr = await platform.invokeMethod("getNetworkData");
      if (!mounted || !widget.isActive || jsonStr == null) return;

      final SIMData? simData;

      try {
        simData = await compute<String, SIMData?>(parseSimData, jsonStr);
      } catch (e) {
        return;
      }

      if (!mounted || !widget.isActive || simData == null) return;

      final String currentPlmn = simData.networkPlmn;
      final bool plmnChanged = _lastPlmn != currentPlmn;
      _lastPlmn = currentPlmn;

      signalStrength = "${simData.primaryCell.processedSignal}dBm";
      signalStrengthString = simData.primaryCell.processedSignalString;
      cellId = simData.primaryCell.cellIdentifier;

      if (!isValidInt(simData.primaryCell.processedSignal) ||
          signalStrengthString.trim() == "") {
        if (isValidString(simData.primaryCell.rawSignalString) &&
            isValidInt(simData.primaryCell.rawSignal)) {
          signalStrength = "${simData.primaryCell.rawSignal}dBm";
          signalStrengthString = simData.primaryCell.rawSignalString;
        } else {
          signalStrength = "N/A";
          signalStrengthString = "N/A";
        }
      }

      if (!isValidString(cellId)) {
        cellId = "N/A";
      }

      _connectedTowerNotifier.value = _findConnectedTower(cellId);

      _displayTitlesNotifier.value = [
        _appLocalizations.mapSpeed,
        _appLocalizations.mapCellId,
        signalStrengthString,
      ];
      _displayValuesNotifier.value = [
        (_metricSystem
            ? "${_speedKmh.toStringAsFixed(1)}km/h"
            : "${(_speedKmh / 1.609).toStringAsFixed(1)}mph"),
        cellId,
        signalStrength,
      ];

      if (plmnChanged) {
        _cachedBounds = null;
        _lastQueryZoom = null;

        if (_isMapReady) {
          checkAndLoadTowers(_mapController.camera.visibleBounds);
        }
      }
    } catch (e) {
      if (!_dialogOpen) {
        _dialogOpen = true;
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: "${_appLocalizations.mapCells}: $e");
          },
        ).then((_) {
          _dialogOpen = false;
        });
      }
    }
  }

  void animatedUpdate(
    LatLng from,
    LatLng to,
    double fromZoom,
    double toZoom,
    Duration duration,
  ) {
    final previousListener = _cameraAnimationListener;

    if (previousListener != null) {
      _animationController.removeListener(previousListener);
      _cameraAnimationListener = null;
    }

    _animationController.stop(canceled: false);
    _animationController.duration = duration;

    final latTween = Tween(begin: from.latitude, end: to.latitude);
    final lngTween = Tween(begin: from.longitude, end: to.longitude);
    final zoomTween = Tween(begin: fromZoom, end: toZoom);

    late VoidCallback listener;

    listener = () {
      if (mounted) {
        _mapController.move(
          LatLng(
            latTween.evaluate(_animationController),
            lngTween.evaluate(_animationController),
          ),
          zoomTween.evaluate(_animationController),
        );
      }
    };

    _cameraAnimationListener = listener;
    _animationController.addListener(listener);

    _animationController.forward(from: 0.0).then((_) {
      _animationController.removeListener(listener);
      if (identical(_cameraAnimationListener, listener)) {
        _cameraAnimationListener = null;
      }
    });
  }

  void liveRecordDataPoller() {
    if (!mounted || !widget.isActive || _liveRecordTimer != null) return;
    _liveRecordTimer = Timer.periodic(const Duration(seconds: 3), (
      timer,
    ) async {
      if (!mounted || !widget.isActive) return;

      if (recordingActionNotifier.value && _activeReplayData == null) {
        try {
          final jsonStr = await platform.invokeMethod("getLiveRecording");
          if (jsonStr != null && mounted && widget.isActive) {
            final records = await parseLiveRecordingRecordsInBackground(
              jsonStr,
            );

            if (mounted &&
                widget.isActive &&
                !_sameRecordSnapshot(_liveRecordsNotifier.value, records)) {
              _liveRecordsNotifier.value = records;
            }
          }
        } catch (e) {
          if (!_dialogOpen && mounted && widget.isActive) {
            _dialogOpen = true;
            showDialog(
              context: context,
              builder: (BuildContext context) {
                return ErrorDialog(
                  e: "${_appLocalizations.mapLiveRecording}: $e",
                );
              },
            ).then((_) {
              _dialogOpen = false;
            });
          }
        }
      }
    });
  }

  bool _sameRecordSnapshot(List<Record> current, List<Record> next) {
    if (identical(current, next)) return true;
    if (current.length != next.length) return false;
    if (current.isEmpty) return true;

    final previousLast = current.last;
    final nextLast = next.last;

    return previousLast.dateTime == nextLast.dateTime &&
        previousLast.lat == nextLast.lat &&
        previousLast.lon == nextLast.lon;
  }

  void _onTowerSettingsChanged() {
    if (!widget.databaseCellsInMapNotifier.value ||
        !widget.externalDatabaseNotifier.value) {
      _cellTowersNotifier.value = [];
      _cachedBounds = null;
      _lastQueryZoom = null;
    } else if (_isMapReady && widget.isActive) {
      checkAndLoadTowers(_mapController.camera.visibleBounds);
    }
  }

  void _scheduleTowerCheck(LatLngBounds visibleBounds) {
    if (!widget.isActive) return;

    _towerDebounce?.cancel();
    _towerDebounce = Timer(const Duration(milliseconds: 300), () {
      checkAndLoadTowers(visibleBounds);
    });
  }

  Future<List<NetmanagerEvent>> _fetchAndMatchEvents(Record record) async {
    try {
      final String? rawLogs = await platform.invokeMethod("getEvents");
      if (rawLogs == null || rawLogs.trim().isEmpty) return [];

      final List<dynamic> jsonList = json.decode(rawLogs);
      final List<NetmanagerEvent> events = [];

      for (final item in jsonList) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          if (map.containsKey("simSlot") && map.containsKey("network")) {
            events.add(MobileNetmanagerEvent.fromJson(map));
          } else {
            events.add(NetmanagerEvent.fromJson(map));
          }
        }
      }

      final allRecords =
          _activeReplayData?.records ?? _liveRecordsNotifier.value;

      return getEventsForRecord(
        currentRecord: record,
        sortedRecords: allRecords,
        events: events,
      );
    } catch (e) {
      return [];
    }
  }

  void checkAndLoadTowers(LatLngBounds visibleBounds) async {
    if (!widget.isActive ||
        _towerQueryInProgress ||
        !widget.externalDatabaseNotifier.value ||
        !widget.databaseCellsInMapNotifier.value) {
      return;
    }
    _towerQueryInProgress = true;

    try {
      if (_lastPlmn.isEmpty) return;

      final double currentZoom = _mapController.camera.zoom;
      final bool zoomChanged =
          _lastQueryZoom == null || (currentZoom - _lastQueryZoom!).abs() > 0.5;

      if (!zoomChanged &&
          _cachedBounds != null &&
          visibleBounds.southWest.latitude >=
              _cachedBounds!.southWest.latitude &&
          visibleBounds.northEast.latitude <=
              _cachedBounds!.northEast.latitude &&
          visibleBounds.southWest.longitude >=
              _cachedBounds!.southWest.longitude &&
          visibleBounds.northEast.longitude <=
              _cachedBounds!.northEast.longitude) {
        return;
      }

      const double spatialPadding = 0.03;
      final double minLat = visibleBounds.southWest.latitude - spatialPadding;
      final double maxLat = visibleBounds.northEast.latitude + spatialPadding;
      final double minLng = visibleBounds.southWest.longitude - spatialPadding;
      final double maxLng = visibleBounds.northEast.longitude + spatialPadding;

      int cellsLimit = 1000;
      if (currentZoom < 10) {
        cellsLimit = 1500;
      } else if (currentZoom >= 10 && currentZoom < 13) {
        cellsLimit = 1000;
      } else if (currentZoom >= 13 && currentZoom < 15) {
        cellsLimit = 800;
      } else {
        cellsLimit = 700;
      }

      final rawTowers = await CellDatabase.fetchMapCellTowers(
        _lastPlmn,
        minLat,
        maxLat,
        minLng,
        maxLng,
        cellsLimit,
      );

      final towers = await clusterMapTowersInBackground(rawTowers, currentZoom);

      _cachedBounds = LatLngBounds(
        LatLng(minLat, minLng),
        LatLng(maxLat, maxLng),
      );

      _lastQueryZoom = currentZoom;

      if (!listEquals(towers, _cellTowersNotifier.value)) {
        _cellTowersNotifier.value = towers;
      }
    } finally {
      _towerQueryInProgress = false;
    }
  }

  CellTower? _findConnectedTower(String cellIdentifier) {
    if (cellIdentifier == "N/A" || cellIdentifier.isEmpty) return null;

    final int? cid = int.tryParse(cellIdentifier);
    if (cid == null) return null;

    for (final tower in _cellTowersNotifier.value) {
      if (tower.cells.any((cell) => cell.cid == cid)) {
        return tower;
      }
    }

    return null;
  }

  void _onCellTowersChanged() {
    _connectedTowerNotifier.value = _findConnectedTower(cellId);
  }

  void _openTowerFilters() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
      ),
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (BuildContext context) {
        return MapFilters(
          filterNotifier: _towerFilterNotifier,
          mapOverlayNotifier: _mapOverlayNotifier,
          bearingLineNotifier: widget.bearingLineNotifier,
          cellTowersNotifier: widget.databaseCellsInMapNotifier,
          externalDatabaseNotifier: widget.externalDatabaseNotifier,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        ValueListenableBuilder(
          valueListenable: _mapLoadingNotifier,
          builder: (context, isLoading, _) {
            return isLoading
                ? const LinearProgressIndicator()
                : const SizedBox(height: 4);
          },
        ),
        Expanded(
          child: Stack(
            children: [
              LiveMap(
                mapController: _mapController,
                currentLocationNotifier: _currentLocationNotifier,
                tileProvider: _tileProvider,
                selectedRecord: _selectedRecord,
                recordingActive: recordingActionNotifier.value,
                liveRecordsNotifier: _liveRecordsNotifier,
                activeReplayData: _activeReplayData,
                followUser: _follow,
                sharedPreferences: sharedPreferences,
                cellTowersNotifier: _cellTowersNotifier,
                onPositionChanged: (camera) {
                  _scheduleTowerCheck(camera.visibleBounds);
                },
                onMarkerTap: (record) async {
                  setState(() {
                    _selectedRecord = record;
                    _follow = false;
                  });

                  animatedUpdate(
                    _mapController.camera.center,
                    LatLng(record.lat, record.lon),
                    _mapController.camera.zoom,
                    _mapController.camera.zoom,
                    const Duration(milliseconds: 500),
                  );

                  final matchedEvents = await _fetchAndMatchEvents(record);

                  final allSpeedtests = await SpeedtestDatabase.fetchHistory();
                  final allRecords =
                      _activeReplayData?.records ?? _liveRecordsNotifier.value;
                  final matchedSpeedtests = getSpeedtestsForRecord(
                    currentRecord: record,
                    sortedRecords: allRecords,
                    speedtests: allSpeedtests,
                  );

                  if (!context.mounted) return;

                  showModalBottomSheet(
                    context: context,
                    showDragHandle: true,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24.0),
                      ),
                    ),
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    builder: (context) {
                      return RecordSheet(
                        record: record,
                        matchedEvents: matchedEvents,
                        matchedSpeedtests: matchedSpeedtests,
                      );
                    },
                  ).then((_) {
                    if (mounted) {
                      setState(() => _selectedRecord = null);
                    }
                  });
                },
                onMapInteraction: (shouldUnfollow) {
                  if (shouldUnfollow && _follow) {
                    setState(() => _follow = false);
                  }
                },
                onMapReady: () {
                  _isMapReady = true;
                  _lazyInit();
                  checkAndLoadTowers(_mapController.camera.visibleBounds);
                },
                onMapLoading: (loading) {
                  if (loading) {
                    _mapLoadingDebounce ??= Timer(
                      const Duration(milliseconds: 150),
                      () {
                        _mapLoadingNotifier.value = true;
                        _mapLoadingDebounce = null;
                      },
                    );
                  } else {
                    _mapLoadingDebounce?.cancel();
                    _mapLoadingDebounce = null;
                    _mapLoadingNotifier.value = false;
                  }
                },
                onClearSelection: () => setState(() => _selectedRecord = null),
                onTowerTap: (LatLng towerLatLng, bool isCluster) {
                  setState(() {
                    _follow = false;
                  });

                  if (isCluster) {
                    animatedUpdate(
                      _mapController.camera.center,
                      towerLatLng,
                      _mapController.camera.zoom,
                      _mapController.camera.zoom + 1.5,
                      const Duration(milliseconds: 500),
                    );
                  } else {
                    animatedUpdate(
                      _mapController.camera.center,
                      towerLatLng,
                      _mapController.camera.zoom,
                      _mapController.camera.zoom,
                      const Duration(milliseconds: 500),
                    );
                  }
                },
                connectedTowerNotifier: _connectedTowerNotifier,
                towerFilterNotifier: _towerFilterNotifier,
                showBearingLine: widget.bearingLineNotifier.value,
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ValueListenableBuilder(
                      valueListenable: _mapOverlayNotifier,
                      builder: (context, showOverlay, _) {
                        if (!showOverlay) return const SizedBox.shrink();

                        return MapOverlay(
                          titlesNotifier: _displayTitlesNotifier,
                          valuesNotifier: _displayValuesNotifier,
                        );
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 8.0, right: 16.0),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FilterButton(onPressed: _openTowerFilters),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void startCellTimer() {
    if (!mounted || !widget.isActive) return;
    updateCellInfo();

    _cellTimer = Timer.periodic(Duration(seconds: _updateInterval), (
      timer,
    ) async {
      if (mounted) updateCellInfo();
    });
  }

  void restartTimer() {
    if (!widget.isActive || _cellTimer == null) return;

    _cellTimer?.cancel();
    startCellTimer();
  }
}
