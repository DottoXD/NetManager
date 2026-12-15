import 'dart:async';

import 'server_lookup.dart';

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:netmanager/components/base/body/speedtest/widgets/hero_gauge.dart';
import 'package:netmanager/components/base/body/speedtest/widgets/quality_metrics.dart';
import 'package:netmanager/components/base/body/speedtest/widgets/speed_results.dart';
import 'package:netmanager/components/dialogs/error.dart';
import 'package:netmanager/components/dialogs/speedtest/schedule_test.dart';
import 'package:netmanager/components/dialogs/speedtest/data_warning.dart';
import 'package:netmanager/components/modals/server_modal.dart';
import 'package:netmanager/components/modals/speedtest_history_modal.dart';
import 'package:netmanager/database/speedtest_database.dart';
import 'package:netmanager/l10n/app_localizations.dart';
import 'package:netmanager/types/device/data.dart';
import 'package:netmanager/types/speedtest/history_result.dart';
import 'package:netmanager/types/speedtest/metrics.dart';
import 'package:netmanager/utils/haptic_service.dart';
import 'package:netmanager/utils/share_speedtest.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TestStage { IDLE, LATENCY, DOWNLOAD, UPLOAD, FINISHED }

class SpeedtestBody extends StatefulWidget {
  final MethodChannel platform;
  final SharedPreferences sharedPreferences;

  final ValueNotifier<int> speedMeasurementUnitNotifier;
  final ValueNotifier<int> speedtestBackendNotifier;
  final ValueNotifier<String> speedtestInstanceUrlNotifier;
  final ValueNotifier<bool> testRunningNotifier;
  final ValueNotifier<bool> scheduleActionNotifier;

  final void Function(VoidCallback) onHistoryButtonPressed;
  final void Function(VoidCallback) onPlanButtonPressed;

  const SpeedtestBody(
    this.platform,
    this.sharedPreferences,
    this.speedMeasurementUnitNotifier,
    this.speedtestBackendNotifier,
    this.speedtestInstanceUrlNotifier,
    this.testRunningNotifier,
    this.scheduleActionNotifier, {
    required this.onHistoryButtonPressed,
    required this.onPlanButtonPressed,
    super.key,
  });

  @override
  State<SpeedtestBody> createState() => _SpeedtestBodyState();
}

class _SpeedtestBodyState extends State<SpeedtestBody> {
  late MethodChannel platform;
  late SharedPreferences sharedPreferences;

  final String defaultSpeedtestServer = "https://librespeed.org";

  final ValueNotifier<SpeedtestMetrics> _metricsNotifier = ValueNotifier(
    SpeedtestMetrics(),
  );
  final ValueNotifier<Map<String, dynamic>?> _selectedServerNotifier =
      ValueNotifier(null);
  final ValueNotifier<bool> _serversLoadingNotifier = ValueNotifier(false);
  final ValueNotifier<SpeedtestHistoryResult?> _lastResultNotifier =
      ValueNotifier(null);
  final ValueNotifier<bool> _canShareResultNotifier = ValueNotifier(false);
  late AppLocalizations _appLocalizations;

  static const MethodChannel _speedTestChannel = MethodChannel(
    "pw.dotto.netmanager/speedtest",
  );

  List<dynamic> _servers = [];

  bool _dialogOpen = false;
  Timer? _serverUrlDebounce;

  @override
  void initState() {
    super.initState();
    _appLocalizations = AppLocalizations.of(context)!;
    platform = widget.platform;
    sharedPreferences = widget.sharedPreferences;

    widget.speedtestInstanceUrlNotifier.addListener(_onServerUrlChanged);
    widget.speedtestBackendNotifier.addListener(_onServerUrlChanged);

    widget.onHistoryButtonPressed(_openHistoryModal);
    widget.onPlanButtonPressed(_handlePlanTap);

    _fetchServers();
    _checkScheduleStatus();

    _speedTestChannel.setMethodCallHandler((call) async {
      final currentMetrics = _metricsNotifier.value;

      switch (call.method) {
        case "update":
          final String newStageStr = call.arguments["stage"];
          final double newSpeed = (call.arguments["speed"] as num).toDouble();
          final double newProgress =
              (call.arguments["progress"] as num?)?.toDouble() ?? 0.0;
          final double currentLoss =
              (call.arguments["packetLoss"] as num?)?.toDouble() ??
              currentMetrics.packetLoss;

          final TestStage nextStage =
              TestStage.values.asNameMap()[newStageStr] ?? currentMetrics.stage;
          double nextScale = currentMetrics.maxSpeedScale;

          if (currentMetrics.stage == TestStage.DOWNLOAD &&
              nextStage == TestStage.UPLOAD) {
            nextScale = 100.0;
          }

          if (newSpeed > nextScale) {
            nextScale = switch (newSpeed) {
              > 2500 => 5000,
              > 1000 => 2500,
              > 300 => 1000,
              > 100 => 300,
              _ => 100,
            };
          }

          _metricsNotifier.value = currentMetrics.copyWith(
            currentSpeed: newSpeed,
            maxSpeedScale: nextScale,
            stage: nextStage,
            progress: newProgress,
            packetLoss: currentLoss,
          );
          break;

        case "latency":
          _metricsNotifier.value = currentMetrics.copyWith(
            ping: call.arguments["ping"],
            jitter: call.arguments["jitter"],
            packetLoss: (call.arguments["packetLoss"] as num).toDouble(),
            latencyProgress: (call.arguments["progress"] as num).toDouble(),
          );
          break;

        case "complete":
          final double downloadResult = (call.arguments["download"] as num)
              .toDouble();
          final double uploadResult = (call.arguments["upload"] as num)
              .toDouble();

          _metricsNotifier.value = currentMetrics.copyWith(
            downloadResult: downloadResult,
            uploadResult: uploadResult,
            stage: TestStage.FINISHED,
            currentSpeed: 0.0,
            progress: 0.0,
          );

          widget.testRunningNotifier.value = false;

          _saveHistoryResult(downloadResult, uploadResult, currentMetrics);
          break;

        case "error":
          _metricsNotifier.value = currentMetrics.copyWith(
            stage: TestStage.IDLE,
            currentSpeed: 0.0,
            progress: 0.0,
            latencyProgress: 0.0,
          );

          widget.testRunningNotifier.value = false;
          _canShareResultNotifier.value = false;

          _showErrorDialog("${_appLocalizations.speedtest}: ${call.arguments}");
          break;
      }
    });
  }

  @override
  void dispose() {
    _cancelLookup();
    _canShareResultNotifier.dispose();
    _selectedServerNotifier.dispose();
    _metricsNotifier.dispose();
    _serversLoadingNotifier.dispose();
    _lastResultNotifier.dispose();
    _serverUrlDebounce?.cancel();
    _speedTestChannel.setMethodCallHandler(null);
    widget.speedtestInstanceUrlNotifier.removeListener(_onServerUrlChanged);
    widget.speedtestBackendNotifier.removeListener(_onServerUrlChanged);
    super.dispose();
  }

  void _onServerUrlChanged() {
    _cancelLookup();
    _serversLoadingNotifier.value = false;
    _servers = [];
    _selectedServerNotifier.value = null;
    _serverUrlDebounce?.cancel();
    _serverUrlDebounce = Timer(const Duration(milliseconds: 1000), () {
      _fetchServers();
    });
  }

  void _showErrorDialog(String message) {
    if (!_dialogOpen && mounted) {
      _dialogOpen = true;

      if (context.mounted) {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: message);
          },
        ).then((_) => _dialogOpen = false);
      }
    }
  }

  Future<void> _saveHistoryResult(
    double download,
    double upload,
    SpeedtestMetrics latencyMetrics,
  ) async {
    try {
      final String carrier =
          (await platform.invokeMethod<String>("getCarrier")) ?? "Unknown";
      final String plmn =
          (await platform.invokeMethod<String>("getPlmn")) ?? "00000";
      final int networkGen =
          await platform.invokeMethod<int>("getNetworkGen") ?? 0;

      String? serverName;
      final server = _selectedServerNotifier.value;
      final backend = widget.speedtestBackendNotifier.value;

      if (server != null) {
        if (backend == 1) {
          final sponsorName = server["sponsorName"];
          serverName = sponsorName != null
              ? "$sponsorName (${(server["name"]).toString().replaceAll(" ($sponsorName)", "")})"
              : server["name"]?.toString();
        } else {
          serverName = server["name"]?.toString();
        }
      }

      double? latitude;
      double? longitude;
      try {
        final String? rawLocation = await platform.invokeMethod<String>(
          "getLocation",
        );

        if (rawLocation != null) {
          final List<dynamic> coords = json.decode(rawLocation);
          if (coords.length == 2) {
            final double lat = (coords[0] as num).toDouble();
            final double lng = (coords[1] as num).toDouble();

            if (!(lat == 0.0 && lng == 0.0)) {
              latitude = lat;
              longitude = lng;
            }
          }
        }
      } on PlatformException catch (e) {
        await Sentry.captureException(e, stackTrace: e.stacktrace);
      }

      String? deviceModel;
      String? rawDeviceData = sharedPreferences.getString("deviceData");
      if (rawDeviceData != null) {
        final device = json.decode(rawDeviceData);
        if (device is Map<String, dynamic>) {
          try {
            final deviceData = DeviceData.fromJson(device);
            deviceModel = deviceData.model;
          } catch (_) {}
        }
      }

      final SpeedtestHistoryResult historyResult = SpeedtestHistoryResult(
        timestamp: DateTime.now(),
        download: download,
        upload: upload,
        ping: latencyMetrics.ping,
        jitter: latencyMetrics.jitter,
        packetLoss: latencyMetrics.packetLoss,
        carrier: carrier,
        plmn: plmn,
        networkGen: networkGen > 0 ? networkGen : 0,
        serverName: serverName,
        latitude: latitude,
        longitude: longitude,
        deviceModel: deviceModel,
      );

      await SpeedtestDatabase.insertResult(historyResult);

      _lastResultNotifier.value = historyResult;
      _canShareResultNotifier.value = true;
    } on PlatformException catch (e) {
      await Sentry.captureException(e, stackTrace: e.stacktrace);
    }
  }

  void _stopTest() {
    platform.invokeMethod("stopTest");
    _metricsNotifier.value = SpeedtestMetrics(
      stage: TestStage.IDLE,
      currentSpeed: 0.0,
      progress: 0.0,
    );
    widget.testRunningNotifier.value = false;
    _canShareResultNotifier.value = false;
  }

  void _shareResult() async {
    final SpeedtestHistoryResult? result = _lastResultNotifier.value;
    if (result == null) return;

    await shareSpeedtestResult(
      context: context,
      platform: platform,
      result: result,
      unitIndex: widget.speedMeasurementUnitNotifier.value,
    );
  }

  void _openHistoryModal() async {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
      ),
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (BuildContext context) {
        return SpeedtestHistoryModal(
          platform: platform,
          speedMeasurementUnitNotifier: widget.speedMeasurementUnitNotifier,
          sharedPreferences: sharedPreferences,
        );
      },
    );
  }

  http.Client? _lookup;
  void _cancelLookup() {
    _lookup?.close();
    _lookup = null;
  }

  Future<void> _configureServer({
    bool failed = false,
    String? attempted,
  }) async {
    if (!mounted || _dialogOpen || widget.testRunningNotifier.value) return;
    _dialogOpen = true;
    final l = _appLocalizations;
    final backend = widget.speedtestBackendNotifier.value;
    var url = attempted ?? widget.speedtestInstanceUrlNotifier.value.trim();
    final form = GlobalKey<FormState>();
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l.speedtestConfigure),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (failed) Text(l.speedtestServerUnreachable),
              if (backend == 1) ...[
                const Text('LibreSpeed · https://librespeed.org'),
                FilledButton.tonal(
                  onPressed: () => Navigator.pop(ctx, defaultSpeedtestServer),
                  child: Text(l.speedtestRecommended),
                ),
              ],
              TextFormField(
                initialValue: url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: l.settingsSpeedInstanceTitle,
                  hintText: backend == 0 ? 'https://…;https://…' : 'https://…',
                ),
                onChanged: (s) => url = s.trim(),
                validator: (s) {
                  final parts = (s ?? '').split(';');
                  return parts.length == (backend == 0 ? 2 : 1) &&
                          parts.every((part) => validServerUrl(part.trim()))
                      ? null
                      : (backend == 0 ? 'https://…;https://…' : 'https://…');
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, url);
            },
            child: Text(l.speedtestCheck),
          ),
        ],
      ),
    );
    _dialogOpen = false;
    if (!mounted ||
        choice == null ||
        backend != widget.speedtestBackendNotifier.value) {
      return;
    }
    await _fetchServers(candidate: choice);
  }

  Future<void> _fetchServers({String? candidate}) async {
    if (!mounted || widget.testRunningNotifier.value) return;
    _serverUrlDebounce?.cancel();
    _cancelLookup();
    final backend = widget.speedtestBackendNotifier.value;
    final raw = candidate ?? widget.speedtestInstanceUrlNotifier.value.trim();
    final base = raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    if (candidate == null) {
      _servers = [];
      _selectedServerNotifier.value = null;
    }
    if (base.isEmpty) {
      _serversLoadingNotifier.value = false;
      return;
    }
    final client = http.Client();
    _lookup = client;
    bool current() => mounted && identical(_lookup, client);
    _serversLoadingNotifier.value = true;
    List<Map<String, dynamic>> found = [];
    try {
      if (backend == 1) {
        found = await findServers(client, base, current);
      } else {
        final parts = raw.split(';').map((s) => s.trim()).toList();
        if (backend == 0 &&
            parts.length == 2 &&
            parts.every((s) => s.isNotEmpty)) {
          found = [
            {
              'name': Uri.tryParse(parts.first)?.host ?? parts.first,
              'server': '',
              'pingURL': parts.first,
              'dlURL': parts.first,
              'ulURL': parts.last,
              'isCustom': true,
            },
          ];
        } else if (backend == 2) {
          final host = base.contains('://') ? base : 'https://$base';
          found = [
            {
              'name': 'OpenSpeedTest',
              'server': host,
              'pingURL': '/empty',
              'dlURL': '/downloading',
              'ulURL': '/upload',
              'isOpenSpeedTest': true,
            },
          ];
        }
        if (candidate != null && found.isNotEmpty) {
          final ping = backend == 0 ? parts.first : '$base/empty';
          if (await probeServer(client, Uri.parse(ping)) == null) found = [];
        }
      }
      if (!current()) return;
      if (found.isNotEmpty) {
        if (candidate != null) {
          await sharedPreferences.setString('speedtestInstance', candidate);
          if (!mounted || !current()) return;
          widget.speedtestInstanceUrlNotifier.removeListener(
            _onServerUrlChanged,
          );
          widget.speedtestInstanceUrlNotifier.value = candidate;
          widget.speedtestInstanceUrlNotifier.addListener(_onServerUrlChanged);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${_appLocalizations.speedtestConnected} · ${found.first["name"]}',
              ),
            ),
          );
        }
        setState(() {
          _servers = found;
          _selectedServerNotifier.value = found.first;
        });
      }
    } finally {
      if (current()) {
        _serversLoadingNotifier.value = false;
        _cancelLookup();
      }
    }
    if (mounted && found.isEmpty && candidate != null) {
      _configureServer(failed: true, attempted: candidate);
    }
  }

  Future<void> _checkScheduleStatus() async {
    final bool active =
        await widget.platform.invokeMethod("isScheduleActive") ?? false;

    widget.scheduleActionNotifier.value = active;
  }

  Future<void> _handlePlanTap() async {
    if (widget.scheduleActionNotifier.value) {
      await widget.platform.invokeMethod("stopScheduledTest");
      widget.scheduleActionNotifier.value = false;

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_appLocalizations.speedtestPlanStop)),
        );
      }
    } else {
      final server = _selectedServerNotifier.value;

      if (_serversLoadingNotifier.value) return;
      if (server == null) {
        _configureServer();
        return;
      }

      String serverName;
      String pingUrl, dlUrl, ulUrl;

      if (server["isCustom"] == true) {
        serverName = server["name"]?.toString() ?? "Custom";
        pingUrl = server["pingURL"] ?? "";
        dlUrl = server["dlURL"] ?? "";
        ulUrl = server["ulURL"] ?? "";
      } else {
        String baseUrl = server["server"] ?? "";
        if (!baseUrl.endsWith("/")) baseUrl += "/";
        if (baseUrl.startsWith("//")) baseUrl = "https:$baseUrl";

        String resolveUrl(String path) {
          if (path.startsWith("//")) path = "https:$path";
          if (path.startsWith("http://") || path.startsWith("https://")) {
            return path;
          }
          if (path.startsWith("/")) path = path.substring(1);

          return baseUrl + path;
        }

        serverName = server["name"]?.toString() ?? "Custom";
        pingUrl = resolveUrl(server["pingURL"] ?? "");
        dlUrl = resolveUrl(server["dlURL"] ?? "");
        ulUrl = resolveUrl(server["ulURL"] ?? "");
      }

      final int? scheduledMinutes = await ScheduleSpeedtestDialog.show(
        context,
        platform: widget.platform,
        serverName: serverName,
        pingUrl: pingUrl,
        downloadUrl: dlUrl,
        uploadUrl: ulUrl,
      );

      if (scheduledMinutes != null && mounted) {
        widget.scheduleActionNotifier.value = true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_appLocalizations.speedtestPlanned(scheduledMinutes)),
          ),
        );
      }
    }
  }

  Future<void> _startTest() async {
    if (!mounted || _dialogOpen || widget.testRunningNotifier.value) return;
    final server = _selectedServerNotifier.value;
    if (_serversLoadingNotifier.value) return;
    if (server == null) {
      _configureServer();
      return;
    }

    _dialogOpen = true;
    final confirmed = await confirmMobileData(context);
    _dialogOpen = false;
    if (!mounted ||
        !confirmed ||
        widget.testRunningNotifier.value ||
        _serversLoadingNotifier.value ||
        server != _selectedServerNotifier.value) {
      return;
    }
    _metricsNotifier.value = SpeedtestMetrics(stage: TestStage.LATENCY);
    widget.testRunningNotifier.value = true;
    _canShareResultNotifier.value = false;
    _lastResultNotifier.value = null;

    if (server["isCustom"] == true) {
      platform.invokeMethod("startTest", {
        "pingUrl": server["pingURL"],
        "downloadUrl": server["dlURL"],
        "uploadUrl": server["ulURL"],
      });

      return;
    }

    String baseUrl = server["server"] ?? "";
    if (!baseUrl.endsWith("/")) baseUrl += "/";
    if (baseUrl.startsWith("//")) baseUrl = "https:$baseUrl";

    String resolveUrl(String path) {
      if (path.startsWith("//")) path = "https:$path";
      if (path.startsWith("http://") || path.startsWith("https://")) {
        return path;
      }
      if (path.startsWith("/")) path = path.substring(1);

      return baseUrl + path;
    }

    platform.invokeMethod("startTest", {
      "pingUrl": resolveUrl(server["pingURL"] ?? ""),
      "downloadUrl": resolveUrl(server["dlURL"] ?? ""),
      "uploadUrl": resolveUrl(server["ulURL"] ?? ""),
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          children: [
            ValueListenableBuilder(
              valueListenable: _serversLoadingNotifier,
              builder: (context, isLoading, child) {
                return isLoading
                    ? const LinearProgressIndicator()
                    : const SizedBox(height: 4);
              },
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, innerConstraints) {
                  final double availableHeight = innerConstraints.maxHeight;
                  final bool isCompact = availableHeight < 500;
                  final bool isTiny = availableHeight < 400;

                  final double gaugeSize = (availableHeight * 0.425).clamp(
                    220.0,
                    320.0,
                  );
                  final double gaugeSpacer = (availableHeight * 0.07).clamp(
                    16.0,
                    56.0,
                  );
                  final double serverSelectorPadding = isCompact ? 8 : 16;

                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0),
                    child: Column(
                      children: [
                        SizedBox(height: isCompact ? 8 : 16),
                        ValueListenableBuilder(
                          valueListenable: widget.speedtestBackendNotifier,
                          builder: (context, backend, child) {
                            return ValueListenableBuilder(
                              valueListenable: _selectedServerNotifier,
                              builder: (context, selectedServer, child) {
                                return ValueListenableBuilder(
                                  valueListenable: _metricsNotifier,
                                  builder: (context, metrics, child) {
                                    final bool isRunning =
                                        metrics.stage != TestStage.IDLE &&
                                        metrics.stage != TestStage.FINISHED;

                                    String buttonLabel;
                                    bool canSelectServer = false;

                                    if (backend == 1) {
                                      canSelectServer =
                                          !isRunning && _servers.length > 1;
                                      if (selectedServer != null) {
                                        final sponsorName =
                                            selectedServer["sponsorName"];
                                        buttonLabel = sponsorName != null
                                            ? "$sponsorName (${(selectedServer["name"]).toString().replaceAll(" ($sponsorName)", "")})"
                                            : selectedServer["name"]
                                                      ?.toString() ??
                                                  _appLocalizations
                                                      .noSpeedtestServer;
                                      } else {
                                        buttonLabel =
                                            _appLocalizations.noSpeedtestServer;
                                      }
                                    } else if (backend == 2) {
                                      buttonLabel = "OpenSpeedTest";
                                    } else {
                                      buttonLabel = selectedServer != null
                                          ? selectedServer["name"].toString()
                                          : _appLocalizations.noSpeedtestServer;
                                    }

                                    return Padding(
                                      padding: EdgeInsets.only(
                                        bottom: serverSelectorPadding,
                                      ),
                                      child: Row(
                                        children: [
                                          AnimatedSize(
                                            duration: const Duration(
                                              milliseconds: 300,
                                            ),
                                            curve: Curves.fastOutSlowIn,
                                            child: isRunning
                                                ? Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          right: 8.0,
                                                        ),
                                                    child: IconButton.outlined(
                                                      tooltip: _appLocalizations
                                                          .speedtestStop,
                                                      onPressed: () async {
                                                        await HapticService()
                                                            .triggerHaptic(
                                                              HapticType.light,
                                                              context,
                                                            );

                                                        _stopTest();
                                                      },
                                                      icon: const Icon(
                                                        Icons.close_outlined,
                                                        size: 18,
                                                      ),
                                                      style: IconButton.styleFrom(
                                                        shape: RoundedRectangleBorder(
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                12,
                                                              ),
                                                        ),
                                                      ),
                                                    ),
                                                  )
                                                : const SizedBox.shrink(),
                                          ),
                                          Expanded(
                                            child: OutlinedButton.icon(
                                              onPressed: canSelectServer
                                                  ? () async {
                                                      await HapticService()
                                                          .triggerHaptic(
                                                            HapticType
                                                                .selection,
                                                            context,
                                                          );

                                                      if (context.mounted) {
                                                        showModalBottomSheet(
                                                          context: context,
                                                          showDragHandle: true,
                                                          shape: const RoundedRectangleBorder(
                                                            borderRadius:
                                                                BorderRadius.vertical(
                                                                  top:
                                                                      Radius.circular(
                                                                        24.0,
                                                                      ),
                                                                ),
                                                          ),
                                                          backgroundColor:
                                                              Theme.of(context)
                                                                  .colorScheme
                                                                  .surface,
                                                          builder: (BuildContext context) {
                                                            return ServerModal(
                                                              servers: _servers,
                                                              selectedServerNotifier:
                                                                  _selectedServerNotifier,
                                                            );
                                                          },
                                                        );
                                                      }
                                                    }
                                                  : selectedServer == null &&
                                                        !isRunning
                                                  ? () {
                                                      if (!_serversLoadingNotifier
                                                          .value) {
                                                        _configureServer();
                                                      }
                                                    }
                                                  : null,
                                              icon: const Icon(
                                                Icons.dns_outlined,
                                                size: 18,
                                              ),
                                              label: AnimatedSwitcher(
                                                duration: const Duration(
                                                  milliseconds: 300,
                                                ),
                                                child: Text(
                                                  buttonLabel,
                                                  key: ValueKey(buttonLabel),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              style: OutlinedButton.styleFrom(
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (!isRunning)
                                            ValueListenableBuilder(
                                              valueListenable:
                                                  _serversLoadingNotifier,
                                              builder: (context, busy, child) =>
                                                  IconButton(
                                                    tooltip: _appLocalizations
                                                        .speedtestConfigure,
                                                    onPressed: busy
                                                        ? null
                                                        : () =>
                                                              _configureServer(),
                                                    icon: const Icon(
                                                      Icons.settings_outlined,
                                                    ),
                                                  ),
                                            ),
                                          ValueListenableBuilder(
                                            valueListenable:
                                                _canShareResultNotifier,
                                            builder: (context, canShare, child) {
                                              return AnimatedSize(
                                                duration: const Duration(
                                                  milliseconds: 300,
                                                ),
                                                curve: Curves.fastOutSlowIn,
                                                child: canShare
                                                    ? Padding(
                                                        padding:
                                                            const EdgeInsets.only(
                                                              left: 8.0,
                                                            ),
                                                        child: IconButton.outlined(
                                                          tooltip: _appLocalizations
                                                              .speedtestShareResult,
                                                          onPressed: () async {
                                                            await HapticService()
                                                                .triggerHaptic(
                                                                  HapticType
                                                                      .light,
                                                                  context,
                                                                );
                                                            _shareResult();
                                                          },
                                                          icon: const Icon(
                                                            Icons
                                                                .share_outlined,
                                                            size: 18,
                                                          ),
                                                          style: IconButton.styleFrom(
                                                            shape: RoundedRectangleBorder(
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    12,
                                                                  ),
                                                            ),
                                                          ),
                                                        ),
                                                      )
                                                    : const SizedBox.shrink(),
                                              );
                                            },
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                );
                              },
                            );
                          },
                        ),
                        Expanded(
                          child: Center(
                            child: ValueListenableBuilder(
                              valueListenable:
                                  widget.speedMeasurementUnitNotifier,
                              builder: (context, unitIndex, child) {
                                return ValueListenableBuilder(
                                  valueListenable: _metricsNotifier,
                                  builder: (context, metrics, child) {
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        HeroGauge(
                                          stage: metrics.stage,
                                          latencyProgress:
                                              metrics.latencyProgress,
                                          currentSpeed: metrics.currentSpeed,
                                          maxSpeedScale: metrics.maxSpeedScale,
                                          ping: metrics.ping,
                                          downloadResult:
                                              metrics.downloadResult,
                                          uploadResult: metrics.uploadResult,
                                          unitIndex: unitIndex,
                                          size: gaugeSize,
                                        ),
                                        if (!isTiny) ...[
                                          SizedBox(height: gaugeSpacer),
                                          QualityMetrics(
                                            ping: metrics.ping,
                                            jitter: metrics.jitter,
                                            packetLoss: metrics.packetLoss,
                                          ),
                                        ],
                                      ],
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            ValueListenableBuilder(
              valueListenable: widget.speedMeasurementUnitNotifier,
              builder: (context, unitIndex, child) {
                return ValueListenableBuilder(
                  valueListenable: _metricsNotifier,
                  builder: (context, metrics, child) {
                    return SpeedResults(
                      stage: metrics.stage,
                      downloadResult: metrics.downloadResult,
                      uploadResult: metrics.uploadResult,
                      progress: metrics.progress,
                      startTest: _startTest,
                      unitIndex: unitIndex,
                      isCompact: constraints.maxHeight < 480,
                    );
                  },
                );
              },
            ),
            ValueListenableBuilder(
              valueListenable: widget.speedtestBackendNotifier,
              builder: (context, backend, child) {
                if (backend == 0) return const SizedBox.shrink();

                String bannerText = "";
                if (backend == 1) {
                  final String urlValue = widget
                      .speedtestInstanceUrlNotifier
                      .value
                      .trim();

                  if (urlValue.isEmpty || urlValue == defaultSpeedtestServer) {
                    bannerText = _appLocalizations.speedtestLibrespeed;
                  } else {
                    return const SizedBox.shrink();
                  }
                } else if (backend == 2) {
                  bannerText = _appLocalizations.speedtestOpenSpeedTest;
                }

                return Container(
                  width: double.maxFinite,
                  padding: EdgeInsets.fromLTRB(
                    12.0,
                    constraints.maxHeight < 640 ? 2.0 : 4.0,
                    12.0,
                    constraints.maxHeight < 640 ? 8.0 : 20.0,
                  ),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.05),
                      Theme.of(context).colorScheme.surface,
                    ),
                  ),
                  child: Text(
                    bannerText,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}
