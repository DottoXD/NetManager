import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:netmanager/components/dialogs/advanced_mode_status.dart';
import 'package:netmanager/components/dialogs/error.dart';
import 'package:netmanager/components/dialogs/event_log.dart';
import 'package:netmanager/components/modals/info_modal.dart';
import 'package:netmanager/l10n/app_localizations.dart';
import 'package:netmanager/types/base/info_menu_option.dart';
import 'package:netmanager/types/device/data.dart';
import 'package:netmanager/types/events/mobile_netmanager_event.dart';
import 'package:netmanager/types/events/netmanager_event.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TopBar extends StatefulWidget implements PreferredSizeWidget {
  const TopBar(
    this.platform,
    this.sharedPreferences,
    this.platformSignalNotifier,
    this.logsNotifier,
    this.currentSimSlotNotifier,
    this.speedtestRunningNotifier,
    this.isPipActiveNotifier,
    this.advancedModeNotifier,
    this.advancedModeToggleNotifier,
    this.toggleAdvancedModeAutomaticallyNotifier,
    this.onEnterPipRequested, {
    super.key,
  });

  final MethodChannel platform;
  final SharedPreferences sharedPreferences;
  final ValueNotifier<int> platformSignalNotifier;
  final ValueNotifier<bool> logsNotifier;
  final ValueNotifier<int> currentSimSlotNotifier;
  final ValueNotifier<bool> speedtestRunningNotifier;
  final ValueNotifier<bool> isPipActiveNotifier;
  final ValueNotifier<bool> advancedModeNotifier;
  final ValueNotifier<bool> advancedModeToggleNotifier;
  final ValueNotifier<bool> toggleAdvancedModeAutomaticallyNotifier;

  final VoidCallback? onEnterPipRequested;

  @override
  State<TopBar> createState() => _TopBarState();

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}

class _TopBarState extends State<TopBar> with WidgetsBindingObserver {
  late MethodChannel platform;
  late SharedPreferences sharedPreferences;
  late ValueNotifier<int> platformSignalNotifier;
  late ValueNotifier<bool> logsNotifier;
  late ValueNotifier<int> currentSimSlotNotifier;
  late ValueNotifier<bool> speedtestRunningNotifier;
  late ValueNotifier<bool> isPipActiveNotifier;
  late ValueNotifier<bool> advancedModeNotifier;
  late ValueNotifier<bool> advancedModeToggleNotifier;
  late ValueNotifier<bool> toggleAdvancedModeAutomaticallyNotifier;

  Timer? _timer;
  String _carrier = "Unknown";
  String _plmn = "00000";
  int _gen = 0;
  bool _isEmergency = false;
  int _simCount = 0;
  bool _isLoading = true;
  bool _isUpdating = false;
  bool _isAppResumed = true;

  @override
  void initState() {
    super.initState();
    platform = widget.platform;
    sharedPreferences = widget.sharedPreferences;
    platformSignalNotifier = widget.platformSignalNotifier;
    logsNotifier = widget.logsNotifier;
    currentSimSlotNotifier = widget.currentSimSlotNotifier;
    speedtestRunningNotifier = widget.speedtestRunningNotifier;
    isPipActiveNotifier = widget.isPipActiveNotifier;
    advancedModeNotifier = widget.advancedModeNotifier;
    advancedModeToggleNotifier = widget.advancedModeToggleNotifier;
    toggleAdvancedModeAutomaticallyNotifier =
        widget.toggleAdvancedModeAutomaticallyNotifier;

    WidgetsBinding.instance.addObserver(this);

    platformSignalNotifier.addListener(_restartTimer);
    speedtestRunningNotifier.addListener(_onSpeedtestRunningChanged);

    _startTimer();
    _configure();

    if (toggleAdvancedModeAutomaticallyNotifier.value) {
      _toggleAdvancedMode(AppLocalizations.of(context)!);
    }
  }

  @override
  void dispose() {
    widget.platformSignalNotifier.removeListener(_restartTimer);
    widget.speedtestRunningNotifier.removeListener(_onSpeedtestRunningChanged);

    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _isAppResumed = false;

      _timer?.cancel();
      _timer = null;

      return;
    }

    _isAppResumed = true;
    _restartTimer();
  }

  Future<void> _configure() async {
    final count = await platform.invokeMethod("getSimCount") ?? 0;
    if (mounted && count != _simCount) setState(() => _simCount = count);

    if (count > 0) {
      final activeSelected =
          await platform.invokeMethod("isActiveSubscriptionSelected") ?? true;

      if (!activeSelected) _switchSim(force: true);
    }
  }

  void _onSpeedtestRunningChanged() {
    if (speedtestRunningNotifier.value) {
      _configure();
    }
  }

  Future<void> update() async {
    if (_isUpdating || !mounted) {
      return;
    }

    _isUpdating = true;

    try {
      if (isPipActiveNotifier.value) {
        await _configure();
        return;
      }

      final snapshot = await platform.invokeMapMethod<String, dynamic>(
        "getTopBarSnapshot",
      );

      if (!mounted || snapshot == null) {
        return;
      }

      setState(() {
        _carrier = snapshot["carrier"] as String? ?? "Unknown";
        _plmn = snapshot["plmn"] as String? ?? "00000";
        _gen = (snapshot["networkGen"] as num?)?.toInt() ?? -1;
        _isEmergency = snapshot["emergencyOnly"] as bool? ?? false;
        _simCount = (snapshot["simCount"] as num?)?.toInt() ?? 0;
        _isLoading = false;
      });
    } on PlatformException catch (e) {
      if (e.code == "BACKEND_PERMISSIONS") {
        return;
      }

      await Sentry.captureException(
        e,
        stackTrace: e.stacktrace,
        message: SentryMessage(e.message ?? ""),
      );
    } finally {
      _isUpdating = false;
    }
  }

  void _switchSim({bool force = false}) async {
    if (!force && speedtestRunningNotifier.value) return;

    await platform.invokeMethod("switchSim");
    await update();

    platformSignalNotifier.value++;
    currentSimSlotNotifier.value = currentSimSlotNotifier.value == 0 ? 1 : 0;
  }

  void _openInfo(AppLocalizations appLocalizations) async {
    await sharedPreferences.reload();

    String? rawDeviceData = sharedPreferences.getString("deviceData");
    if (rawDeviceData == null) {
      await platform.invokeMethod("openRadioInfo");
      return;
    }

    final device = json.decode(rawDeviceData);
    if (device is! Map<String, dynamic>) {
      return;
    }

    final Map<String, dynamic> map = device;
    late final DeviceData deviceData;

    try {
      deviceData = DeviceData.fromJson(map);
    } catch (e) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: "${appLocalizations.topBar}: $e");
          },
        );
      }

      return;
    }

    final menuOptions = _resolveMenuOptions(deviceData);
    if (!mounted) return;

    if (menuOptions.length <= 1) {
      await platform.invokeMethod(menuOptions.first.method);
    } else {
      showModalBottomSheet(
        context: context,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
        ),
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (BuildContext context) {
          return InfoModal(platform: platform, options: menuOptions);
        },
      );
    }
  }

  void _openLogs(AppLocalizations appLocalizations) async {
    try {
      final String logs = await platform.invokeMethod("getEvents");
      if (logs.trim().isEmpty) return;

      final List<dynamic> jsonList = json.decode(logs);
      final List<NetmanagerEvent> events = jsonList.map<NetmanagerEvent>((e) {
        if (e.containsKey("simSlot") && e.containsKey("network")) {
          return MobileNetmanagerEvent.fromJson(e);
        } else {
          return NetmanagerEvent.fromJson(e);
        }
      }).toList();

      if (!mounted) return;

      if (events.isEmpty) {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: appLocalizations.noEvents);
          },
        );

        return;
      }

      showDialog(
        context: context,
        builder: (BuildContext context) {
          return EventLogDialog(events: events, platform: platform);
        },
      );
    } catch (e) {
      showDialog(
        context: context,
        builder: (BuildContext context) {
          return ErrorDialog(e: "${appLocalizations.topBar}: $e");
        },
      );
    }
  }

  Future<void> _toggleAdvancedMode(AppLocalizations appLocalizations) async {
    if (advancedModeToggleNotifier.value) {
      advancedModeToggleNotifier.value = false;
      return;
    }

    try {
      final results = await Future.wait([
        platform.invokeMethod("checkShizuku"),
        platform.invokeMethod("checkDiag"),
      ]);

      int shizukuStatus = (results[0] as int?) ?? 3;
      int diagStatus = (results[1] as int?) ?? 3;

      final isShizuku = shizukuStatus == 0;
      final isDiag = diagStatus == 0;

      if (!isShizuku && !isDiag && mounted) {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return AdvancedModeStatusDialog(
              shizukuStatus: shizukuStatus,
              diagStatus: diagStatus,
            );
          },
        );
        return;
      }

      advancedModeToggleNotifier.value = true;
    } catch (e) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: "${appLocalizations.topBar}: $e");
          },
        );
      }
    }
  }

  Future<void> _enterPip(AppLocalizations appLocalizations) async {
    try {
      widget.onEnterPipRequested?.call();
      bool advancedModeToggled = advancedModeToggleNotifier.value;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        isPipActiveNotifier.value = true;
        advancedModeToggleNotifier.value = false;

        try {
          await platform.invokeMethod("enterPip");
        } catch (e) {
          isPipActiveNotifier.value = false;
          if (advancedModeToggled) {
            advancedModeToggleNotifier.value = true;
          }

          if (mounted) {
            showDialog(
              context: context,
              builder: (BuildContext context) {
                return ErrorDialog(e: "${appLocalizations.topBar}: $e");
              },
            );
          }
        }
      });
    } catch (e) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return ErrorDialog(e: "${appLocalizations.topBar}: $e");
          },
        );
      }
    }
  }

  List<InfoMenuOption> _resolveMenuOptions(DeviceData? deviceData) {
    final List<InfoMenuOption> options = [
      const InfoMenuOption(
        title: "Radio Info",
        icon: Icons.settings_input_antenna_outlined,
        method: "openRadioInfo",
      ),
    ];

    if (deviceData == null) return options;

    final manufacturer = deviceData.manufacturer.toLowerCase().trim();
    final modem = deviceData.modem.toLowerCase().trim();

    if (manufacturer == "samsung") {
      options.add(
        const InfoMenuOption(
          title: "Samsung ServiceMode",
          icon: Icons.engineering_outlined,
          method: "openSamsungInfo",
        ),
      );
    }

    if (modem.startsWith("mt") || manufacturer == "mediatek") {
      options.add(
        const InfoMenuOption(
          title: "MTK Engineer Mode",
          icon: Icons.build_circle_outlined,
          method: "openMediatekInfo",
        ),
      );
    }

    if (manufacturer == "huawei" || manufacturer == "honor") {
      options.add(
        const InfoMenuOption(
          title: "Huawei ProjectMenu",
          icon: Icons.analytics_outlined,
          method: "openHuaweiInfo",
        ),
      );
    }

    if (manufacturer == "xiaomi" ||
        manufacturer == "redmi" ||
        manufacturer == "poco") {
      options.add(
        const InfoMenuOption(
          title: "MIUI BandMode",
          icon: Icons.cell_tower_outlined,
          method: "openXiaomiInfo",
        ),
      );
    }

    return options;
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations appLocalizations = AppLocalizations.of(context)!;

    return ValueListenableBuilder(
      valueListenable: isPipActiveNotifier,
      builder: (context, isPipActive, _) {
        if (isPipActive) return const SizedBox.shrink();

        String titleText;
        if (_isLoading) {
          titleText = appLocalizations.topBarLoading;
        } else {
          String displayCarrier =
              (_carrier == "Unknown" ||
                  _carrier.trim().isEmpty ||
                  _carrier == "NetManager")
              ? appLocalizations.unknown
              : _carrier;

          if (_isEmergency) {
            String genString = _gen > 0 ? "${_gen}G " : "";

            if (displayCarrier == appLocalizations.unknown &&
                _plmn != "00000") {
              displayCarrier = _plmn;
            }

            titleText =
                "$displayCarrier $genString(${appLocalizations.onlyEmergency})";
          } else if (_gen > 0 &&
              _carrier != "Unknown" &&
              _carrier.trim().isNotEmpty) {
            String extraData = _plmn;
            titleText = "$displayCarrier ${_gen}G ($extraData)";
          } else {
            titleText = appLocalizations.noService;
          }
        }

        return AppBar(
          title: Text(titleText),
          actions: [
            IconButton(
              onPressed: () => _openInfo(appLocalizations),
              icon: const Icon(Icons.info_outlined),
              tooltip: appLocalizations.radioInfoSettings,
            ),
            if (_simCount > 1)
              ValueListenableBuilder(
                valueListenable: speedtestRunningNotifier,
                builder: (context, isTestRunning, _) {
                  return IconButton(
                    onPressed: isTestRunning ? null : _switchSim,
                    icon: const Icon(Icons.sim_card_outlined),
                    tooltip: appLocalizations.switchSim,
                  );
                },
              ),
            ListenableBuilder(
              listenable: Listenable.merge([
                logsNotifier,
                advancedModeNotifier,
              ]),
              builder: (context, _) {
                final showLogs = logsNotifier.value;
                final showAdvanced = advancedModeNotifier.value;

                if (!showLogs && !showAdvanced) {
                  return IconButton(
                    onPressed: () => _enterPip(appLocalizations),
                    icon: const Icon(Icons.picture_in_picture_alt_outlined),
                    tooltip: appLocalizations.pictureInPicture,
                  );
                }

                return PopupMenuButton(
                  icon: const Icon(Icons.more_vert_outlined),
                  onSelected: (value) {
                    if (value == "logs") {
                      _openLogs(appLocalizations);
                    } else if (value == "advanced") {
                      _toggleAdvancedMode(appLocalizations);
                    } else if (value == "pip") {
                      _enterPip(appLocalizations);
                    }
                  },
                  itemBuilder: (BuildContext context) => [
                    if (showLogs)
                      PopupMenuItem(
                        value: "logs",
                        child: Row(
                          children: [
                            const Icon(Icons.my_library_books_outlined),
                            const SizedBox(width: 12),
                            Text(appLocalizations.eventLogs),
                          ],
                        ),
                      ),
                    if (showAdvanced)
                      PopupMenuItem(
                        value: "advanced",
                        child: Row(
                          children: [
                            const Icon(Icons.tune_outlined),
                            const SizedBox(width: 12),
                            Text(appLocalizations.settingsAdvancedModeTitle),
                          ],
                        ),
                      ),
                    PopupMenuItem(
                      value: "pip",
                      child: Row(
                        children: [
                          const Icon(Icons.picture_in_picture_alt_outlined),
                          const SizedBox(width: 12),
                          Text(appLocalizations.pictureInPicture),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }

  void _startTimer() {
    _timer?.cancel();

    if (!mounted || !_isAppResumed) {
      return;
    }

    unawaited(update());

    final interval = sharedPreferences.getInt("updateInterval") ?? 3;

    _timer = Timer.periodic(Duration(seconds: interval), (Timer t) {
      if (_isUpdating || !_isAppResumed) {
        return;
      }

      unawaited(update());
    });
  }

  void _restartTimer() {
    if (!_isAppResumed) return;

    _startTimer();
  }
}
