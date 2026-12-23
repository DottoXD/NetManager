import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netmanager/components/base/body/advanced/widgets/bearer_repository.dart';
import 'package:netmanager/components/base/body/advanced/widgets/diag_hub.dart';
import 'package:netmanager/components/base/body/advanced/widgets/diag_widgets.dart';
import 'package:netmanager/components/base/body/advanced/widgets/info_card.dart';
import 'package:netmanager/components/base/body/advanced/widgets/shizuku_bearer_hub.dart';
import 'package:netmanager/l10n/app_localizations.dart';

class BearersPage extends StatelessWidget {
  final ValueListenable<int> simSlotNotifier;

  const BearersPage({super.key, required this.simSlotNotifier});

  @override
  Widget build(BuildContext context) {
    final diagHub = DiagHub.instance;
    final shizukuHub = ShizukuBearerHub.instance;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 64),
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([diagHub.connState, diagHub.lastError]),
          builder: (context, _) {
            if (diagHub.connState.value == DiagConnState.connecting &&
                diagHub.lastError.value == null) {
              return const SizedBox.shrink();
            }

            return DiagBanner(
              state: diagHub.connState.value,
              error: diagHub.lastError.value,
            );
          },
        ),
        ListenableBuilder(
          listenable: Listenable.merge([
            diagHub.dataRevision,
            diagHub.connState,
            shizukuHub.revision,
            simSlotNotifier,
          ]),
          builder: (context, _) {
            return _Body(
              bearers: BearerRepository.combine(
                netManagerDiag: diagHub.bearersFor(simSlotNotifier.value),
                telephony: shizukuHub.bearersFor(simSlotNotifier.value),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _Body extends StatelessWidget {
  final List<Map<String, dynamic>> bearers;

  const _Body({required this.bearers});

  @override
  Widget build(BuildContext context) {
    final appLocalizations = AppLocalizations.of(context)!;

    if (bearers.isEmpty) {
      return InfoCard(
        title: appLocalizations.advancedModeDataBearers,
        icon: Icons.swap_vert_outlined,
        child: Text(
          appLocalizations.advancedModeBearersWaiting,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < bearers.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _BearerCard(bearer: bearers[i]),
        ],
      ],
    );
  }
}

class _BearerCard extends StatelessWidget {
  final Map<String, dynamic> bearer;

  const _BearerCard({required this.bearer});

  @override
  Widget build(BuildContext context) {
    final appLocalizations = AppLocalizations.of(context)!;
    final bool dedicated = bearer["dedicated"] == true;
    final bool androidTelephony = bearer["source"] == "telephony";
    final int? epsBearerId = (bearer["eps_bearer_id"] as num?)?.toInt();
    final int? dataConnectionId = (bearer["data_connection_id"] as num?)
        ?.toInt();
    final String? apn = bearer["apn"] as String?;
    final String? apnTypes = bearer["apn_types"] as String?;
    final String? apnProtocol = bearer["apn_protocol"] as String?;
    final String? apnRoamingProtocol =
        bearer["apn_roaming_protocol"] as String?;
    final String? pdnType = bearer["pdn_type"] as String?;
    final bool isNr = bearer["qos_class"] == "5QI" || bearer["5qi"] != null;
    final String qosLabel = isNr ? "5QI" : "QCI";
    final qosValue = isNr ? bearer["5qi"] : bearer["qci"];

    return InfoCard(
      title: dedicated
          ? appLocalizations.advancedModeBearerDedicated(
              epsBearerId ?? (androidTelephony ? dataConnectionId ?? -1 : -1),
            )
          : appLocalizations.advancedModeBearerDefault(
              epsBearerId ?? (androidTelephony ? dataConnectionId ?? -1 : -1),
            ),
      icon: dedicated ? Icons.alt_route_outlined : Icons.swap_vert_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (apn != null) ...[
            DiagMetricTile(label: "APN", value: apn, width: null),
            const SizedBox(height: 10),
          ],
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              DiagMetricTile(
                label: qosLabel,
                value: qosValue?.toString() ?? "-",
              ),
              if (bearer["qfi"] != null)
                DiagMetricTile(label: "QFI", value: bearer["qfi"].toString()),
              if (apnTypes != null && apnTypes.isNotEmpty)
                DiagMetricTile(label: "APN types", value: apnTypes)
              else if (bearer["apn_type_bitmask"] != null)
                DiagMetricTile(
                  label: "APN type mask",
                  value: bearer["apn_type_bitmask"].toString(),
                ),
              if (apnProtocol != null)
                DiagMetricTile(label: "APN protocol", value: apnProtocol),
              if (apnRoamingProtocol != null)
                DiagMetricTile(
                  label: "Roaming protocol",
                  value: apnRoamingProtocol,
                ),
              if (pdnType != null)
                DiagMetricTile(label: "PDN", value: pdnType.toUpperCase()),
              if (bearer["network_label"] != null)
                DiagMetricTile(
                  label: "Network",
                  value: bearer["network_label"].toString(),
                ),
              if (bearer["state_label"] != null)
                DiagMetricTile(
                  label: "Data state",
                  value: bearer["state_label"].toString(),
                ),
              if (bearer["transport_label"] != null)
                DiagMetricTile(
                  label: "Transport",
                  value: bearer["transport_label"].toString(),
                ),
              if (bearer["qos_averaging_window_ms"] != null)
                DiagMetricTile(
                  label: "QoS averaging window",
                  value: "${bearer["qos_averaging_window_ms"]}ms",
                ),
              if (!dedicated) ...[
                DiagMetricTile(
                  label: "APN-AMBR DL",
                  value: DiagHub.fmtRate(bearer["apn_ambr_dl_kbps"]),
                ),
                DiagMetricTile(
                  label: "APN-AMBR UL",
                  value: DiagHub.fmtRate(bearer["apn_ambr_ul_kbps"]),
                ),
              ],
              if (bearer["qos_max_dl_kbps"] != null)
                DiagMetricTile(
                  label: "QoS max DL",
                  value: DiagHub.fmtRate(bearer["qos_max_dl_kbps"]),
                ),
              if (bearer["qos_max_ul_kbps"] != null)
                DiagMetricTile(
                  label: "QoS max UL",
                  value: DiagHub.fmtRate(bearer["qos_max_ul_kbps"]),
                ),
              if (bearer["qos_guaranteed_dl_kbps"] != null)
                DiagMetricTile(
                  label: "QoS guaranteed DL",
                  value: DiagHub.fmtRate(bearer["qos_guaranteed_dl_kbps"]),
                ),
              if (bearer["qos_guaranteed_ul_kbps"] != null)
                DiagMetricTile(
                  label: "QoS guaranteed UL",
                  value: DiagHub.fmtRate(bearer["qos_guaranteed_ul_kbps"]),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
