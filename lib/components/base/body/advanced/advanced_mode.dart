import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netmanager/components/base/body/advanced/widgets/advanced_subpage.dart';
import 'package:netmanager/components/base/body/advanced/widgets/bearers_page.dart';
import 'package:netmanager/components/base/body/advanced/widgets/carrier_config_page.dart';
import 'package:netmanager/components/base/body/advanced/widgets/diag_hub.dart';
import 'package:netmanager/components/base/body/advanced/widgets/diag_page.dart';
import 'package:netmanager/components/base/body/advanced/widgets/ims_logs_page.dart';
import 'package:netmanager/components/base/body/advanced/widgets/ims_status_page.dart';
import 'package:netmanager/components/base/body/advanced/widgets/lte_serving_cell_page.dart';
//import 'package:netmanager/components/base/body/advanced/widgets/network_lock_page.dart';
import 'package:netmanager/components/base/body/advanced/widgets/page_dots.dart';
import 'package:netmanager/components/base/body/advanced/widgets/shizuku_bearer_hub.dart';
import 'package:netmanager/l10n/app_localizations.dart';

enum _PageType {
  networkLock,
  carrier,
  imsStatus,
  imsLogs,
  lteServing,
  bearers,
  diagUtils,
}

enum _ViewState { loading, error, empty, content }

enum _ErrorType { noResponse, platform, other }

class _FetchError {
  final _ErrorType type;
  final String? message;

  const _FetchError(this.type, [this.message]);

  String text(AppLocalizations appLocalizations) {
    switch (type) {
      case _ErrorType.noResponse:
        return appLocalizations.advancedErrorShizuku;
      case _ErrorType.platform:
        return message ?? appLocalizations.advancedErrorPlatform;
      case _ErrorType.other:
        return message ?? appLocalizations.advancedErrorUnknown;
    }
  }
}

Map<String, dynamic> _decodeJson(String raw) {
  return jsonDecode(raw) as Map<String, dynamic>;
}

class AdvancedModeBody extends StatefulWidget {
  final MethodChannel mainPlatform;
  final ValueNotifier<int> currentSimSlotNotifier;
  final ValueNotifier<int> updateIntervalNotifier;
  final ValueNotifier<bool> autoStartNetManagerDiagOnAdvancedModeNotifier;
  final ValueSetter<VoidCallback>? onUpdateButtonPressed;

  const AdvancedModeBody({
    super.key,
    required this.mainPlatform,
    required this.currentSimSlotNotifier,
    required this.updateIntervalNotifier,
    required this.autoStartNetManagerDiagOnAdvancedModeNotifier,
    this.onUpdateButtonPressed,
  });

  @override
  State<AdvancedModeBody> createState() => _AdvancedModeBodyState();
}

class _AdvancedModeBodyState extends State<AdvancedModeBody>
    with WidgetsBindingObserver {
  static const MethodChannel _advancedChn = MethodChannel(
    'pw.dotto.netmanager/advanced',
  );
  static const int _isolateThreshold = 16384;
  static const MethodChannel _networkLockChn = MethodChannel(
    'pw.dotto.netmanager/locks',
  );

  final PageController _pageController = PageController();
  Timer? _timer;

  bool _fetching = false;
  bool _checking = false;
  bool _refetch = false;
  bool _loading = true;
  _FetchError? _error;
  String? _lastRaw;
  Map<String, dynamic> _data = const {};
  bool _shizukuOk = false;
  bool _diagOk = false;
  bool _holdsDiagHub = false;
  bool _shizukuBearerAvailable = false;
  int? _bearerMonitoringSlot;
  int _bearerMonitoringRequestId = 0;
  bool _carrierEditInProgress = false;
  bool _lockAvailable = false;
  int _lockAvailabilityRequestId = 0;

  String _carrierSig = "";
  String _imsSig = "";
  String _logsSig = "";

  final ValueNotifier<_ViewState> _viewStateNotifier = ValueNotifier(
    _ViewState.loading,
  );
  final ValueNotifier<_FetchError?> _errorInfoNotifier = ValueNotifier(null);
  final ValueNotifier<bool> _refreshingNotifier = ValueNotifier(false);
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier(0);
  final ValueNotifier<List<_PageType>> _pagesNotifier = ValueNotifier(const []);
  final ValueNotifier<Map<String, dynamic>> _carrierNotifier = ValueNotifier(
    const {},
  );
  final ValueNotifier<Map<String, dynamic>> _imsNotifier = ValueNotifier(
    const {},
  );
  final ValueNotifier<List<dynamic>> _logsNotifier = ValueNotifier(const []);

  final ValueNotifier<bool> _snackBarVisibleNotifier = ValueNotifier(false);
  int _activeSnackBars = 0;

  late final Map<_PageType, AdvancedSubpage> _descriptors = {
    _PageType.carrier: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.advancedModeCarrierConfig,
      icon: Icons.tune_outlined,
      builder: (_) =>
          CarrierConfigPage(data: _carrierNotifier, onEdit: _setCarrierConfig),
    ),
    _PageType.imsStatus: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.advancedModeImsStatus,
      icon: Icons.cell_tower_outlined,
      builder: (_) => ImsStatusPage(ims: _imsNotifier),
    ),
    /*_PageType.networkLock: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.networkLockTitle,
      icon: Icons.lock_outline,
      builder: (_) =>
          NetworkLockPage(simSlotNotifier: widget.currentSimSlotNotifier),
    ),*/
    _PageType.imsLogs: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.advancedModeImsLogs,
      icon: Icons.list_alt_outlined,
      builder: (_) => ImsLogsPage(logs: _logsNotifier),
    ),
    _PageType.lteServing: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.advancedModeLteServingCell,
      icon: Icons.cell_tower_outlined,
      builder: (_) =>
          LteServingCellPage(simSlotNotifier: widget.currentSimSlotNotifier),
    ),
    _PageType.bearers: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.advancedModeDataBearers,
      icon: Icons.swap_vert_outlined,
      builder: (_) =>
          BearersPage(simSlotNotifier: widget.currentSimSlotNotifier),
    ),
    _PageType.diagUtils: AdvancedSubpage(
      title: (appLocalizations) => appLocalizations.advancedModeDiagUtils,
      icon: Icons.biotech_outlined,
      builder: (_) =>
          DiagUtilsPage(simSlotNotifier: widget.currentSimSlotNotifier),
    ),
  };

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    widget.currentSimSlotNotifier.addListener(_fetchData);
    widget.currentSimSlotNotifier.addListener(_refreshLockAvailability);
    widget.currentSimSlotNotifier.addListener(_restartBearerMonitoring);
    widget.updateIntervalNotifier.addListener(_restartTimer);
    widget.onUpdateButtonPressed?.call(_fetchData);

    _checkAvailability();
  }

  Future<int> _status(String method) async {
    try {
      return await widget.mainPlatform.invokeMethod<int>(method) ?? 3;
    } catch (_) {
      return 3;
    }
  }

  Future<void> _checkAvailability({bool shizukuOnly = false}) async {
    if (_checking) return;
    _checking = true;

    final int shizukuStatus;
    final int diagStatus;

    try {
      if (shizukuOnly) {
        shizukuStatus = await _status("checkShizuku");
        diagStatus = _diagOk ? 0 : 3;
      } else {
        final results = await Future.wait([
          _status("checkShizuku"),
          _status("checkDiag"),
        ]);

        shizukuStatus = results[0];
        diagStatus = results[1];
      }
    } finally {
      _checking = false;
    }
    if (!mounted) return;

    final shizukuNow = shizukuStatus == 0;
    final diagNow = diagStatus == 0;
    final shizukuChanged = shizukuNow != _shizukuOk;
    final diagChanged = diagNow != _diagOk;

    _shizukuOk = shizukuNow;
    _diagOk = diagNow;

    if (diagChanged) {
      if (diagNow && !_holdsDiagHub) {
        _holdsDiagHub = true;
        DiagHub.instance.acquire(
          autoStartNetManagerDiagOnAdvancedModeNotifier:
              widget.autoStartNetManagerDiagOnAdvancedModeNotifier,
        );
      } else if (!diagNow && _holdsDiagHub) {
        _holdsDiagHub = false;
        DiagHub.instance.release();
      }
    }

    if (shizukuChanged) {
      if (shizukuNow) {
        _startTimer();
      } else {
        _timer?.cancel();
        _timer = null;
        _clearShizukuData();
        _lockAvailable = false;
      }
    }

    if (shizukuNow) {
      await _startBearerMonitoring(force: true);
    } else {
      await _stopBearerMonitoring();
    }

    if (!mounted) return;
    await _refreshLockAvailability();
    _loading = false;
    _refreshState();
  }

  Future<void> _refreshLockAvailability() async {
    if (!mounted) return;

    final requestId = ++_lockAvailabilityRequestId;
    bool available = false;

    try {
      if (_shizukuOk) {
        final capabilities = await _networkLockChn
            .invokeMapMethod<String, dynamic>("getCapabilities");

        available =
            capabilities?["visible"] == true ||
            capabilities?["available"] == true;
      }
    } on PlatformException {
      available = false;
    } catch (_) {
      available = false;
    }

    if (!mounted || requestId != _lockAvailabilityRequestId) return;
    if (_lockAvailable != available) {
      _lockAvailable = available;
      _refreshState();
    }
  }

  void _clearShizukuData() {
    _data = const {};
    _lastRaw = null;
    _error = null;
    _carrierSig = "";
    _imsSig = "";
    _logsSig = "";
    _carrierNotifier.value = const {};
    _imsNotifier.value = const {};
    _logsNotifier.value = const [];
    ShizukuBearerHub.instance.clear();
  }

  Future<void> _startBearerMonitoring({bool force = false}) async {
    if (!mounted || !_shizukuOk) return;

    final slot = widget.currentSimSlotNotifier.value;
    if (!force && _bearerMonitoringSlot == slot && _shizukuBearerAvailable) {
      return;
    }

    final requestId = ++_bearerMonitoringRequestId;
    _bearerMonitoringSlot = slot;
    final shizukuBearerHub = ShizukuBearerHub.instance;

    try {
      shizukuBearerHub.clear();
      await shizukuBearerHub.startListening();

      if (!mounted || requestId != _bearerMonitoringRequestId || !_shizukuOk) {
        await shizukuBearerHub.stopListening();
        return;
      }

      final available =
          await _advancedChn.invokeMethod<bool>("startBearerMonitoring", {
            "slot": slot,
          }) ??
          false;

      if (!mounted || requestId != _bearerMonitoringRequestId) return;

      _bearerMonitoringSlot = available ? slot : null;
      _shizukuBearerAvailable = available;

      if (!available) {
        await shizukuBearerHub.stopListening();
      }

      _refreshState();
    } on PlatformException catch (error) {
      if (!mounted || requestId != _bearerMonitoringRequestId) return;

      _bearerMonitoringSlot = null;
      _shizukuBearerAvailable = false;
      shizukuBearerHub.lastError.value = error.message ?? error.code;
      await shizukuBearerHub.stopListening(clearData: false);

      try {
        await _advancedChn.invokeMethod<bool>("stopBearerMonitoring");
      } catch (_) {}

      _refreshState();
    } catch (error) {
      if (!mounted || requestId != _bearerMonitoringRequestId) return;

      _bearerMonitoringSlot = null;
      _shizukuBearerAvailable = false;
      shizukuBearerHub.lastError.value = error.toString();
      await shizukuBearerHub.stopListening(clearData: false);

      try {
        await _advancedChn.invokeMethod<bool>("stopBearerMonitoring");
      } catch (_) {}
      _refreshState();
    }
  }

  Future<void> _stopBearerMonitoring() async {
    _bearerMonitoringRequestId++;
    final wasActive = _bearerMonitoringSlot != null || _shizukuBearerAvailable;
    _bearerMonitoringSlot = null;
    _shizukuBearerAvailable = false;

    if (wasActive) {
      try {
        await _advancedChn.invokeMethod<bool>("stopBearerMonitoring");
      } catch (_) {}
    }

    await ShizukuBearerHub.instance.stopListening();
    if (mounted) _refreshState();
  }

  void _restartBearerMonitoring() {
    if (_shizukuOk) {
      _startBearerMonitoring(force: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAvailability();
  }

  @override
  void dispose() {
    _lockAvailabilityRequestId++;
    WidgetsBinding.instance.removeObserver(this);
    if (_holdsDiagHub) {
      _holdsDiagHub = false;
      DiagHub.instance.release();
    }

    _stopBearerMonitoring();
    _timer?.cancel();
    widget.currentSimSlotNotifier.removeListener(_fetchData);
    widget.currentSimSlotNotifier.removeListener(_refreshLockAvailability);
    widget.currentSimSlotNotifier.removeListener(_restartBearerMonitoring);
    widget.updateIntervalNotifier.removeListener(_restartTimer);
    widget.onUpdateButtonPressed?.call(() {});
    _pageController.dispose();
    _viewStateNotifier.dispose();
    _errorInfoNotifier.dispose();
    _refreshingNotifier.dispose();
    _snackBarVisibleNotifier.dispose();
    _currentPageNotifier.dispose();
    _pagesNotifier.dispose();
    _carrierNotifier.dispose();
    _imsNotifier.dispose();
    _logsNotifier.dispose();

    super.dispose();
  }

  void _startTimer() {
    _fetchData();
    _timer?.cancel();
    _timer = Timer.periodic(
      Duration(seconds: widget.updateIntervalNotifier.value),
      (_) => _fetchData(),
    );
  }

  void _restartTimer() {
    _timer?.cancel();
    if (_shizukuOk) _startTimer();
  }

  Future<Map<String, dynamic>> _decode(String raw) async {
    if (raw.length < _isolateThreshold) return _decodeJson(raw);
    return Isolate.run(() => _decodeJson(raw));
  }

  void _updateSlice<T>(
    ValueNotifier<T> notifier,
    T value,
    String oldSig,
    void Function(String sig) saveSig,
  ) {
    final sig = jsonEncode(value);
    if (sig == oldSig) return;
    saveSig(sig);
    notifier.value = value;
  }

  void _applyData(Map<String, dynamic> parsed) {
    _data = parsed;

    final carrier = <String, dynamic>{
      for (final k in CarrierConfigPage.allKeys)
        if (parsed.containsKey(k)) k: parsed[k],
    };

    final ims = (parsed["ims"] as Map?)?.cast<String, dynamic>() ?? const {};
    final logs = (parsed["imsLogs"] as List?) ?? const [];

    _updateSlice(
      _carrierNotifier,
      carrier,
      _carrierSig,
      (s) => _carrierSig = s,
    );
    _updateSlice(_imsNotifier, ims, _imsSig, (s) => _imsSig = s);
    _updateSlice<List<dynamic>>(
      _logsNotifier,
      logs,
      _logsSig,
      (s) => _logsSig = s,
    );
  }

  void _showAdvancedSnackBar(SnackBar snackBar) {
    final controller = ScaffoldMessenger.of(context).showSnackBar(snackBar);
    _activeSnackBars++;
    _snackBarVisibleNotifier.value = true;

    controller.closed.whenComplete(() {
      if (_activeSnackBars > 0) _activeSnackBars--;
      if (mounted) {
        _snackBarVisibleNotifier.value = _activeSnackBars > 0;
      }
    });
  }

  Future<void> _setCarrierConfig(String feature, String value) async {
    if (!mounted || !_shizukuOk || _carrierEditInProgress) return;
    _carrierEditInProgress = true;
    _refreshingNotifier.value = true;

    try {
      await _advancedChn.invokeMethod<String>("setCarrierConfig", {
        "feature": feature,
        "value": value,
      });

      if (!mounted) return;

      _lastRaw = null;
      _showAdvancedSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.advancedModeCarrierConfigUpdated,
          ),
        ),
      );

      await _fetchData();
    } on PlatformException catch (e) {
      if (!mounted) return;
      _showAdvancedSnackBar(SnackBar(content: Text(e.message ?? e.code)));
    } catch (e) {
      if (!mounted) return;
      _showAdvancedSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      _carrierEditInProgress = false;
      if (mounted) _refreshingNotifier.value = false;
    }
  }

  Future<void> _fetchData() async {
    if (!mounted || !_shizukuOk) return;
    if (_fetching) {
      _refetch = true;
      return;
    }
    _fetching = true;

    if (_data.isEmpty) {
      _loading = true;
      _error = null;
      _refreshState();
    } else {
      _refreshingNotifier.value = true;
    }

    try {
      final String? raw = await _advancedChn.invokeMethod<String>(
        "getAdvancedModeData",
      );
      if (!mounted || !_shizukuOk) return;

      if (raw != null) {
        if (raw != _lastRaw) {
          final parsed = await _decode(raw);
          if (!mounted || !_shizukuOk) return;
          _lastRaw = raw;
          _applyData(parsed);
        }
        _error = null;
      } else {
        _error = const _FetchError(_ErrorType.noResponse);
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      _error = _FetchError(_ErrorType.platform, e.message);
    } catch (e) {
      if (!mounted) return;
      _error = _FetchError(_ErrorType.other, e.toString());
    } finally {
      _fetching = false;

      if (mounted) {
        _loading = false;
        _refreshingNotifier.value = false;
        _refreshState();
        if (_error != null) _checkAvailability(shizukuOnly: true);
        if (_refetch) {
          _refetch = false;
          _fetchData();
        }
      }
    }
  }

  List<_PageType> _computePages() {
    final pageTypes = <_PageType>[];

    if (_shizukuOk) {
      if (CarrierConfigPage.hasKeys(_carrierNotifier.value)) {
        pageTypes.add(_PageType.carrier);
      }
      if (_imsNotifier.value.isNotEmpty) pageTypes.add(_PageType.imsStatus);
    }

    if (_lockAvailable) pageTypes.add(_PageType.networkLock);

    if (_shizukuOk && _logsNotifier.value.isNotEmpty) {
      pageTypes.add(_PageType.imsLogs);
    }

    if (_diagOk) {
      pageTypes.add(_PageType.lteServing);
      pageTypes.add(_PageType.diagUtils);
    }

    if (_diagOk || _shizukuBearerAvailable) {
      pageTypes.add(_PageType.bearers);
    }

    return pageTypes;
  }

  void _refreshState() {
    final pageTypes = _computePages();

    if (!listEquals(pageTypes, _pagesNotifier.value)) {
      _pagesNotifier.value = pageTypes;

      final maxIndex = pageTypes.isEmpty ? 0 : pageTypes.length - 1;
      if (_currentPageNotifier.value > maxIndex) {
        _currentPageNotifier.value = maxIndex;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_pageController.hasClients) return;
          if ((_pageController.page?.round() ?? 0) != maxIndex) {
            _pageController.jumpToPage(maxIndex);
          }
        });
      }
    }

    final _ViewState state;
    if (_data.isEmpty && _loading) {
      state = _ViewState.loading;
    } else if (_data.isEmpty && _error != null) {
      state = _ViewState.error;
    } else if (pageTypes.isEmpty) {
      state = _ViewState.empty;
    } else {
      state = _ViewState.content;
    }

    _errorInfoNotifier.value = _error;
    _viewStateNotifier.value = state;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.only(top: 2.0),
        child: ValueListenableBuilder(
          valueListenable: _viewStateNotifier,
          builder: (context, state, _) {
            switch (state) {
              case _ViewState.loading:
                return const Center(child: CircularProgressIndicator());
              case _ViewState.error:
                return _ErrorView(
                  error: _errorInfoNotifier,
                  onRetry: _fetchData,
                );
              case _ViewState.empty:
                return const _EmptyView();
              case _ViewState.content:
                return ValueListenableBuilder(
                  valueListenable: _pagesNotifier,
                  builder: (context, pages, _) => _buildPager(pages),
                );
            }
          },
        ),
      ),
    );
  }

  Widget _buildPager(List<_PageType> pages) {
    if (pages.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return Column(
      children: [
        SizedBox(
          height: 3,
          child: ValueListenableBuilder(
            valueListenable: _refreshingNotifier,
            builder: (context, refreshing, _) => refreshing
                ? const LinearProgressIndicator()
                : const SizedBox.shrink(),
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: _TitleCard(
            pages: pages,
            descriptors: _descriptors,
            currentPage: _currentPageNotifier,
          ),
        ),
        Expanded(
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              PageView.builder(
                controller: _pageController,
                itemCount: pages.length,
                onPageChanged: (i) => _currentPageNotifier.value = i,
                findChildIndexCallback: (key) {
                  if (key is ValueKey<_PageType>) {
                    final i = pages.indexOf(key.value);
                    return i < 0 ? null : i;
                  }

                  return null;
                },
                itemBuilder: (context, i) => KeyedSubtree(
                  key: ValueKey<_PageType>(pages[i]),
                  child: _descriptors[pages[i]]!.builder(context),
                ),
              ),
              if (pages.length > 1)
                ValueListenableBuilder(
                  valueListenable: _snackBarVisibleNotifier,
                  builder: (context, snackBarVisible, _) => AnimatedPositioned(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    bottom: snackBarVisible ? 70 : 20,
                    child: RepaintBoundary(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.90),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: const [
                            BoxShadow(
                              color: Color.from(
                                alpha: 0.1,
                                red: 0,
                                green: 0,
                                blue: 0,
                              ),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ValueListenableBuilder(
                          valueListenable: _currentPageNotifier,
                          builder: (context, index, _) => PageDots(
                            count: pages.length,
                            currentIndex: index.clamp(0, pages.length - 1),
                            onDotTap: (page) {
                              if (!_pageController.hasClients) return;

                              _pageController.animateToPage(
                                page,
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeInOut,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TitleCard extends StatelessWidget {
  final List<_PageType> pages;
  final Map<_PageType, AdvancedSubpage> descriptors;
  final ValueListenable<int> currentPage;

  const _TitleCard({
    required this.pages,
    required this.descriptors,
    required this.currentPage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appLocalizations = AppLocalizations.of(context)!;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: ValueListenableBuilder(
        valueListenable: currentPage,
        builder: (context, index, _) {
          final current = descriptors[pages[index.clamp(0, pages.length - 1)]]!;
          final title = current.title(appLocalizations);

          return Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  current.icon,
                  size: 18,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  child: Text(
                    title,
                    key: ValueKey(title),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final ValueListenable<_FetchError?> error;
  final VoidCallback onRetry;

  const _ErrorView({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appLocalizations = AppLocalizations.of(context)!;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline_outlined,
                color: theme.colorScheme.onErrorContainer,
                size: 36,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              appLocalizations.advancedErrorTitle,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder(
              valueListenable: error,
              builder: (context, e, _) => Text(
                e?.text(appLocalizations) ??
                    appLocalizations.advancedErrorUnknown,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_outlined),
              label: Text(appLocalizations.advancedModeRetry),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appLocalizations = AppLocalizations.of(context)!;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.info_outlined,
                color: theme.colorScheme.onSurfaceVariant,
                size: 36,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              appLocalizations.advancedModeNoData,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
