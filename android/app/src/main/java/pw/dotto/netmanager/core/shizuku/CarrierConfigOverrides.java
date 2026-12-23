/*
 * Copyright (C) 2026 DottoXD.
 *
 * Derived from PixelPatchesServer (GNU General Public License 3.0 or later):
 * https://github.com/DottoXD/PixelPatchesServer
 *
 * Adapted for NetManager.
 */
package pw.dotto.netmanager.core.shizuku;

import android.os.PersistableBundle;

import java.util.Arrays;

/**
 * NetManager's CarrierConfigOverrides builds and verifies supported
 * CarrierConfig changes.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public final class CarrierConfigOverrides {
    private CarrierConfigOverrides() {
    }

    static PersistableBundle build(PersistableBundle current, String feature, String value) {
        if (current == null) {
            throw new IllegalStateException("CarrierConfig is not available for the selected SIM.");
        }

        PersistableBundle updates = new PersistableBundle();

        switch (feature) {
            case "nr":
                switch (value) {
                    case "off":
                        updates.putIntArray("carrier_nr_availabilities_int_array", new int[0]);
                        break;
                    case "nsa":
                        updates.putIntArray("carrier_nr_availabilities_int_array", new int[] { 1 });
                        break;
                    case "sa":
                        updates.putIntArray("carrier_nr_availabilities_int_array", new int[] { 2 });
                        break;
                    case "nsa_sa":
                        updates.putIntArray("carrier_nr_availabilities_int_array", new int[] { 1, 2 });
                        break;
                    default:
                        throw new IllegalArgumentException("Unsupported 5G NR mode: " + value);
                }
                requireCarrierConfigKey(current, "carrier_nr_availabilities_int_array");
                break;

            case "volte": {
                boolean enabled = parseBooleanValue(value);
                requireCarrierConfigKey(current, "carrier_volte_available_bool");
                putBooleanIfPresent(current, updates, "carrier_volte_available_bool", enabled);
                putBooleanIfPresent(current, updates, "enhanced_4g_lte_on_by_default_bool", enabled);
                putBooleanIfPresent(current, updates, "hide_enhanced_4g_lte_bool", !enabled);
                putBooleanIfPresent(current, updates, "editable_enhanced_4g_lte_bool", enabled);
                putBooleanIfPresent(current, updates, "carrier_volte_provisioned_bool", enabled);
                putBooleanIfPresent(current, updates, "carrier_volte_provisioning_required_bool", false);
                putBooleanIfPresent(current, updates, "carrier_default_volte_switch_on_bool", enabled);
                break;
            }

            case "wfc": {
                boolean enabled = parseBooleanValue(value);
                requireCarrierConfigKey(current, "carrier_wfc_ims_available_bool");
                putBooleanIfPresent(current, updates, "carrier_wfc_ims_available_bool", enabled);
                putBooleanIfPresent(current, updates, "wfc_ims_available_bool", enabled);
                putBooleanIfPresent(current, updates, "carrier_default_wfc_ims_enabled_bool", enabled);
                putBooleanIfPresent(current, updates, "carrier_wfc_ims_provisioned_bool", enabled);
                putBooleanIfPresent(current, updates, "editable_wfc_mode_bool", enabled);
                putBooleanIfPresent(current, updates, "editable_wfc_roaming_mode_bool", enabled);
                putBooleanIfPresent(current, updates, "carrier_default_wfc_ims_roaming_enabled_bool", enabled);
                break;
            }

            case "vonr": {
                boolean enabled = parseBooleanValue(value);
                boolean hasSupportedKey = false;

                if (current.containsKey("vonr_enabled_bool")) {
                    updates.putBoolean("vonr_enabled_bool", enabled);
                    hasSupportedKey = true;
                }

                putBooleanIfPresent(current, updates, "vonr_on_by_default_bool", enabled);
                putBooleanIfPresent(current, updates, "vonr_setting_visibility_bool", enabled);

                if (current.containsKey("carrier_vonr_available_bool")) {
                    updates.putBoolean("carrier_vonr_available_bool", enabled);
                    hasSupportedKey = true;
                }
                if (current.containsKey("carrier_vonr_enabled_bool")) {
                    updates.putBoolean("carrier_vonr_enabled_bool", enabled);
                    hasSupportedKey = true;
                }

                if (!hasSupportedKey) {
                    throw new IllegalStateException(
                            "This carrier bundle does not expose a VoNR enable key. 5G SA support alone does not provide one.");
                }
                break;
            }

            default:
                throw new IllegalArgumentException("Unsupported carrier configuration feature: " + feature + ".");
        }

        return updates;
    }

    static boolean containsValues(PersistableBundle actual, PersistableBundle expected) {
        if (actual == null || expected == null)
            return false;

        for (String key : expected.keySet()) {
            Object expectedValue = expected.get(key);
            Object actualValue = actual.get(key);

            if (expectedValue instanceof int[]) {
                if (!(actualValue instanceof int[])
                        || !Arrays.equals((int[]) expectedValue, (int[]) actualValue)) {
                    return false;
                }
            } else if (expectedValue instanceof boolean[]) {
                if (!(actualValue instanceof boolean[])
                        || !Arrays.equals((boolean[]) expectedValue, (boolean[]) actualValue)) {
                    return false;
                }
            } else if (expectedValue instanceof Boolean) {
                if (!(actualValue instanceof Boolean)
                        || !expectedValue.equals(actualValue)) {
                    return false;
                }
            } else if (expectedValue == null || !expectedValue.equals(actualValue)) {
                return false;
            }
        }
        return true;
    }

    static boolean parseBooleanValue(String value) {
        if ("true".equals(value))
            return true;
        if ("false".equals(value))
            return false;

        throw new IllegalArgumentException("Expected an enabled or disabled value.");
    }

    private static void requireCarrierConfigKey(PersistableBundle bundle, String key) {
        if (!bundle.containsKey(key)) {
            throw new IllegalStateException("This device does not expose the CarrierConfig key " + key + ".");
        }
    }

    private static void putBooleanIfPresent(PersistableBundle current, PersistableBundle updates, String key,
            boolean value) {
        if (current.containsKey(key))
            updates.putBoolean(key, value);
    }
}
