package pw.dotto.netmanager.core.shizuku;

import static pw.dotto.netmanager.core.sources.telephony.TelephonyCellDataSource.CELL_INFO_UNAVAILABLE;

/**
 * NetManager's ReflectionUserService is an advanced NetManager component which
 * makes Shizuku, if available, perform reflection on behalf of NetManager to
 * gather extra cell data & carrier config data on modern Android versions.
 * This is a modified version for the restricted Google Play policy-compliant
 * build.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public class ReflectionUserService extends IReflectionUserService.Stub {
    @Override
    public int getHiddenIntField(byte[] signalStrengthBytes, String className, String fieldName) {
        return CELL_INFO_UNAVAILABLE;
    }

    @Override
    public String getAdvancedState(int subId) {
        return "error.hiddenApiAccess=unavailable\n";
    }

    @Override
    public String setCarrierConfig(int subId, String feature, String value, String packageName) {
        throw new UnsupportedOperationException(
                "CarrierConfig advanced access is not included in this build variant.");
    }

    @Override
    public int getExecutionUid() {
        return android.os.Process.myUid();
    }

    @Override
    public String executeNetworkLockCommand(String requestJson) {
        return "";
    }

    @Override
    public String startBearerMonitoring(int subId, int slot, IBearerDataListener listener) {
        return "unavailable";
    }

    @Override
    public String stopBearerMonitoring() {
        return "unavailable";
    }

    @Override
    public void destroy() {
    }
}
