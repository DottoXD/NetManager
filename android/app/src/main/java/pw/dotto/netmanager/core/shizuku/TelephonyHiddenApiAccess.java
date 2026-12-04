package pw.dotto.netmanager.core.shizuku;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

import pw.dotto.netmanager.utils.DebugLogger;

/**
 * NetManager's TelephonyHiddenApiAccess initializes the hidden API bypass
 * when its implementation is available in the current flavor.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public final class TelephonyHiddenApiAccess {
    private static final String IMPLEMENTATION = "pw.dotto.netmanager.core.shizuku.TelephonyHiddenApiBypass";
    private static volatile String statusDescription = "not initialized";
    private static volatile String lastLoggedStatus;

    private TelephonyHiddenApiAccess() {
    }

    public static boolean initializeIfAvailable() {
        try {
            requireEnabled();
            updateStatus("enabled in this process");

            return true;
        } catch (ClassNotFoundException ignored) {
            updateStatus("implementation is not packaged in this build variant");

            return false;
        } catch (Throwable error) {
            updateStatus("initialization failed: " + error.getClass().getSimpleName() + ": " + error.getMessage());

            return false;
        }
    }

    public static String getStatusDescription() {
        return statusDescription;
    }

    private static void updateStatus(String status) {
        statusDescription = status;

        if (!status.equals(lastLoggedStatus)) {
            lastLoggedStatus = status;
            DebugLogger.add("Telephony hidden API access: " + status + ".");
        }
    }

    public static void requireEnabled() throws Exception {
        Class<?> implementation = Class.forName(IMPLEMENTATION, true, TelephonyHiddenApiAccess.class.getClassLoader());

        Method initialize = implementation.getMethod("initialize");
        Object result;
        try {
            result = initialize.invoke(null);
        } catch (InvocationTargetException e) {
            Throwable cause = e.getCause();

            if (cause instanceof Exception) {
                throw (Exception) cause;
            }

            if (cause instanceof Error) {
                throw (Error) cause;
            }

            throw new IllegalStateException("NetManager hidden API initialization failed.", cause);
        }

        if (!Boolean.TRUE.equals(result)) {
            throw new IllegalStateException(
                    "NetManager's TelephonyHiddenApiBypass could not enable hidden-API exemptions.");
        }
    }
}
