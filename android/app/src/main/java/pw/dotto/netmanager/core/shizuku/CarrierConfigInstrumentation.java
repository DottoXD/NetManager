package pw.dotto.netmanager.core.shizuku;

import android.Manifest;
import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Context;
import android.os.Build;
import android.os.Bundle;
import android.os.PersistableBundle;
import android.telephony.CarrierConfigManager;

import androidx.annotation.RequiresApi;
import androidx.annotation.RequiresPermission;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.concurrent.TimeUnit;

import pw.dotto.netmanager.utils.Permissions;

/**
 * NetManager's CarrierConfigInstrumentation applies CarrierConfig changes
 * through Android instrumentation.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public class CarrierConfigInstrumentation extends Instrumentation {
    private static final int UI_AUTOMATION_ATTEMPTS = 5;
    private static final long UI_AUTOMATION_RETRY_MS = 500L;
    private static final long VERIFY_TIMEOUT_MS = 10000L;
    private static final long VERIFY_INTERVAL_MS = 200L;

    private Bundle arguments = Bundle.EMPTY;
    private volatile String currentStage = "created";

    @RequiresPermission(Manifest.permission.READ_PHONE_STATE)
    @RequiresApi(api = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        this.arguments = arguments == null ? Bundle.EMPTY : new Bundle(arguments);

        Thread worker = new Thread(() -> applyCarrierConfig(this.arguments), "carrier-config-instrumentation");
        worker.setDaemon(false);
        worker.start();
    }

    @RequiresPermission(Manifest.permission.READ_PHONE_STATE)
    @RequiresApi(api = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private void applyCarrierConfig(Bundle args) {
        Bundle result = new Bundle();
        int resultCode = 0;
        UiAutomation automation = null;

        try {
            int subId = Integer.parseInt(args.getString("subId", "-1"));
            String feature = args.getString("feature");
            String value = args.getString("value");
            if (subId <= 0 || feature == null || value == null) {
                throw new IllegalArgumentException("Missing CarrierConfig instrumentation arguments.");
            }

            reportStage("waiting_for_ui_automation");
            automation = awaitUiAutomation();

            if (automation == null) {
                throw new IllegalStateException("UiAutomation not available.");
            }

            automation.adoptShellPermissionIdentity();
            reportStage("shell_permissions_adopted");

            TelephonyHiddenApiAccess.requireEnabled();
            reportStage("hidden_api_ready");

            Context context = getTargetContext();
            if (context == null) {
                throw new IllegalStateException("Instrumentation target context is unavailable.");
            }

            CarrierConfigManager manager = context.getSystemService(CarrierConfigManager.class);
            if (manager == null) {
                throw new IllegalStateException("CarrierConfigManager is unavailable.");
            }

            reportStage("reading_carrier_config");

            PersistableBundle current = null;
            if (Permissions.check(context))
                current = manager.getConfigForSubId(subId);
            if (current == null) {
                throw new IllegalStateException(
                        "CarrierConfig is unavailable for subscription " + subId + ".");
            }

            reportStage("building_override");
            PersistableBundle updates = CarrierConfigOverrides.build(current, feature, value);
            if (updates.isEmpty()) {
                throw new IllegalStateException("No supported CarrierConfig keys are available for this option.");
            }

            applyCarrierConfigOverride(manager, subId, updates);
            reportStage("override_config_returned");

            reportStage("verifying_override");
            if (!verifyOverride(manager, subId, updates)) {
                throw new IllegalStateException(
                        "The framework returned from overrideConfig, but the updated values were not visible for subscription "
                                + subId + ".");
            }

            reportStage("override_verified");
            result.putString("result", "Carrier configuration applied and verified for subscription " + subId + ".");
            resultCode = Activity.RESULT_OK;
        } catch (Throwable throwable) {
            Throwable cause = unwrap(throwable);
            String message = cause.getMessage();
            result.putString("failedAt", currentStage);
            result.putString("error",
                    cause.getClass().getSimpleName() + (message == null || message.isEmpty() ? "" : ": " + message));
        } finally {
            if (automation != null) {
                reportStage("dropping_shell_identity");

                try {
                    automation.dropShellPermissionIdentity();
                } catch (Throwable ignored) {
                }
            }
        }

        reportStage("finishing");
        finish(resultCode, result);
    }

    private UiAutomation awaitUiAutomation() throws InterruptedException {
        for (int attempt = 0; attempt < UI_AUTOMATION_ATTEMPTS; attempt++) {
            try {
                UiAutomation automation = getUiAutomation();
                if (automation != null)
                    return automation;
            } catch (Throwable ignored) {
            }

            if (attempt + 1 < UI_AUTOMATION_ATTEMPTS)
                TimeUnit.MILLISECONDS.sleep(UI_AUTOMATION_RETRY_MS);
        }

        return null;
    }

    private void reportStage(String stage) {
        currentStage = stage;
        Bundle status = new Bundle();
        status.putString("stage", stage);

        try {
            sendStatus(1, status);
        } catch (Throwable ignored) {
        }
    }

    private static void applyCarrierConfigOverride(CarrierConfigManager manager, int subId, PersistableBundle updates)
            throws Exception {
        Method method = findOverrideMethod(manager, 3);

        if (method != null) {
            invokeAndUnwrap(method, manager, subId, updates, false);
            return;
        }

        method = findOverrideMethod(manager, 2);

        if (method != null) {
            invokeAndUnwrap(method, manager, subId, updates);
            return;
        }

        throw new UnsupportedOperationException("overrideConfig is not available on this Android build.");
    }

    private static Method findOverrideMethod(Object manager, int parameterCount) {
        for (Method method : manager.getClass().getMethods()) {
            if (!"overrideConfig".equals(method.getName()))
                continue;

            Class<?>[] parameterTypes = method.getParameterTypes();
            if (parameterTypes.length != parameterCount || parameterTypes[0] != int.class
                    || parameterTypes[1] != PersistableBundle.class) {
                continue;
            }

            if (parameterCount == 2 || (parameterCount == 3 && parameterTypes[2] == boolean.class)) {
                return method;
            }
        }

        return null;
    }

    @RequiresPermission(Manifest.permission.READ_PHONE_STATE)
    private static boolean verifyOverride(CarrierConfigManager manager, int subId, PersistableBundle updates)
            throws InterruptedException {
        long deadline = System.currentTimeMillis() + VERIFY_TIMEOUT_MS;

        while (System.currentTimeMillis() < deadline) {
            PersistableBundle actual;

            try {
                actual = manager.getConfigForSubId(subId);
            } catch (Exception ignored) {
                return false;
            }

            if (CarrierConfigOverrides.containsValues(actual, updates))
                return true;

            Thread.sleep(VERIFY_INTERVAL_MS);
        }

        return false;
    }

    private static Object invokeAndUnwrap(Method method, Object receiver, Object... args) throws Exception {
        try {
            return method.invoke(receiver, args);
        } catch (InvocationTargetException e) {
            Throwable cause = e.getCause();

            if (cause instanceof Exception) {
                throw (Exception) cause;
            }

            if (cause instanceof Error) {
                throw (Error) cause;
            }

            throw new IllegalStateException("CarrierConfigManager call failed.", cause);
        }
    }

    private static Throwable unwrap(Throwable throwable) {
        Throwable current = throwable;

        while (current instanceof InvocationTargetException && current.getCause() != null)
            current = current.getCause();

        return current;
    }
}
