package pw.dotto.netmanager.core.shizuku;

import pw.dotto.netmanager.core.shizuku.IBearerDataListener;

interface IReflectionUserService {
    int getHiddenIntField(in byte[] signalStrengthBytes, String className, String fieldName) = 1;
    String getAdvancedState(int subId) = 2;
    String setCarrierConfig(int subId, String feature, String value, String packageName) = 3;
    int getExecutionUid() = 4;
    String executeNetworkLockCommand(String requestJson) = 5;
    String startBearerMonitoring(int subId, int slot, IBearerDataListener listener) = 6;
    String stopBearerMonitoring() = 7;
    void destroy() = 16777114;
}
