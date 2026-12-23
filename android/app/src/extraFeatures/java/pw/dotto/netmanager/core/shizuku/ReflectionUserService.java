package pw.dotto.netmanager.core.shizuku;

import static pw.dotto.netmanager.core.sources.telephony.TelephonyCellDataSource.CELL_INFO_UNAVAILABLE;

import android.annotation.SuppressLint;
import android.os.Build;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.PersistableBundle;

import androidx.annotation.RequiresApi;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

import pw.dotto.netmanager.utils.DebugLogger;

//import pw.dotto.netmanager.core.locks.NetworkLockService;

/**
 * NetManager's ReflectionUserService is an advanced NetManager component which
 * makes Shizuku, if available, perform reflection on behalf of NetManager to
 * gather extra cell data & carrier config data on modern Android versions.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public class ReflectionUserService extends IReflectionUserService.Stub {
    private static final String BEARER_MONITOR_IMPLEMENTATION = "pw.dotto.netmanager.core.shizuku.ShizukuBearerMonitor";

    private static volatile boolean useCarrierConfigInstrumentation;
    // private final NetworkLockService networkLockService = new
    // NetworkLockService();

    private final Object lifecycleLock = new Object();
    private int activeCarrierConfigOperations;
    private boolean destroyRequested;

    private static final String[] BOOL_CARRIERCONFIG_KEYS = {
            "carrier_volte_available_bool",
            "carrier_volte_capable_bool",
            "carrier_volte_provisioned_bool",
            "carrier_default_volte_switch_on_bool",
            "carrier_vonr_available_bool",
            "carrier_vonr_enabled_bool",
            "vonr_enabled_bool",
            "vonr_on_by_default_bool",
            "vonr_setting_visibility_bool",
            "carrier_wfc_ims_available_bool",
            "wfc_ims_available_bool",
            "carrier_default_wfc_ims_enabled_bool",
            "carrier_wfc_supports_wifi_only_bool",
            "carrier_vt_available_bool",
            "carrier_cross_sim_ims_available_bool",
            "carrier_allow_emergency_call_over_wfc_bool",
            "carrier_supports_rcs_bool",
            "use_rcs_sip_options_bool",
            "use_rcs_presence_bool",
            "rcs_single_registration_required_bool",
            "carrier_nr_availabilities_loaded_bool",
            "carrier_nr_enabled_bool",
    };

    public ReflectionUserService() {
    }

    private static boolean requireShellExecution() {
        if (android.os.Process.myUid() != 2000) {
            throw new SecurityException(
                    "NetManager Shizuku services requires ADB shell UID 2000.");
        }

        return TelephonyHiddenApiAccess.initializeIfAvailable();
    }

    @Override
    public String startBearerMonitoring(int subId, int slot, IBearerDataListener listener) {
        if (!requireShellExecution()) {
            return "unavailable";
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return "unsupported";
        }

        try {
            Class<?> implementation = Class.forName(BEARER_MONITOR_IMPLEMENTATION);
            Method method = implementation.getMethod("start", int.class, int.class, IBearerDataListener.class);

            return (String) method.invoke(null, subId, slot, listener);
        } catch (ClassNotFoundException unavailable) {
            return "unavailable";
        } catch (InvocationTargetException error) {
            Throwable cause = error.getCause() == null ? error : error.getCause();
            String message = cause.getMessage();

            throw new IllegalStateException("Bearer monitoring failed: " + cause.getClass().getSimpleName()
                    + (message == null || message.isEmpty() ? "." : ": " + message + "."), cause);
        } catch (Exception error) {
            throw new IllegalStateException("Could not start bearer monitoring: " + error.getMessage() + ".", error);
        }
    }

    @Override
    public String stopBearerMonitoring() {
        if (!requireShellExecution()) {
            return "unavailable";
        }

        try {
            Class<?> implementation = Class.forName(BEARER_MONITOR_IMPLEMENTATION);
            Method method = implementation.getMethod("stop");

            return (String) method.invoke(null);
        } catch (ClassNotFoundException unavailable) {
            return "unavailable";
        } catch (InvocationTargetException error) {
            Throwable cause = error.getCause() == null ? error : error.getCause();
            throw new IllegalStateException("Could not stop bearer monitoring: " + cause.getMessage() + ".", cause);
        } catch (Exception error) {
            throw new IllegalStateException("Could not stop bearer monitoring: " + error.getMessage() + ".", error);
        }
    }

    @Override
    public int getExecutionUid() {
        return android.os.Process.myUid();
    }

    @Override
    public String executeNetworkLockCommand(String requestJson) {
        requireShellExecution();
        // return networkLockService.execute(requestJson);
        return "";
    }

    @Override
    public int getHiddenIntField(byte[] signalStrengthBytes, String className, String fieldName) {
        requireShellExecution();

        if (signalStrengthBytes == null)
            return CELL_INFO_UNAVAILABLE;

        Parcel parcel = Parcel.obtain();
        try {
            parcel.unmarshall(signalStrengthBytes, 0, signalStrengthBytes.length);
            parcel.setDataPosition(0);

            Parcelable signalStrength = parcel.readParcelable(getClass().getClassLoader());
            if (signalStrength == null)
                return CELL_INFO_UNAVAILABLE;

            Class<?> targetClass = Class.forName(className);
            if (!targetClass.isInstance(signalStrength))
                return CELL_INFO_UNAVAILABLE;

            Field field = targetClass.getDeclaredField(fieldName);
            field.setAccessible(true);

            return (int) field.get(signalStrength);
        } catch (Exception ignored) {
            return CELL_INFO_UNAVAILABLE;
        } finally {
            parcel.recycle();
        }
    }

    @Override
    public String getAdvancedState(int subId) {
        requireShellExecution();

        StringBuilder sb = new StringBuilder();

        try {
            PersistableBundle cc = loadCarrierConfig(subId);

            if (cc == null) {
                sb.append("error.carrierConfig=bundle-null\n");
                return sb.toString();
            }

            sb.append("info.cc.size=").append(cc.size()).append("\n");

            for (String key : BOOL_CARRIERCONFIG_KEYS) {
                if (cc.containsKey(key)) {
                    sb.append("cc.").append(key).append("=")
                            .append(cc.getBoolean(key, false)).append("\n");
                }
            }

            sb.append("cc.lte_plus_threshold_bandwidth_khz_int=")
                    .append(cc.getInt("lte_plus_threshold_bandwidth_khz_int", 0)).append("\n");

            int[] nr = cc.getIntArray("carrier_nr_availabilities_int_array");
            if (nr != null) {
                StringBuilder arr = new StringBuilder();

                for (int i = 0; i < nr.length; i++) {
                    if (i > 0)
                        arr.append(",");
                    arr.append(nr[i]);
                }

                sb.append("cc.carrier_nr_availabilities_int_array=")
                        .append(arr).append('\n');
            }
        } catch (Throwable t) {
            sb.append("error.carrierConfig=")
                    .append(t.getClass().getSimpleName()).append(":")
                    .append(t.getMessage() == null ? "" : t.getMessage().replace("\n", " "))
                    .append('\n');
        }

        return sb.toString();
    }

    @Override
    public String setCarrierConfig(int subId, String feature, String value, String packageName) {
        requireShellExecution();
        beginCarrierConfigOperation();

        try {
            if (subId <= 0) {
                throw new IllegalArgumentException("No active subscription is selected.");
            }

            if (feature == null || value == null) {
                throw new IllegalArgumentException("Missing carrier configuration option.");
            }

            if (packageName == null || !(packageName.matches("[A-Za-z0-9_]+(\\.[A-Za-z0-9_]+)+"))) {
                throw new IllegalArgumentException("Invalid application package for the instrumentation fallback.");
            }

            try {
                if (Build.VERSION.SDK_INT >= 34 && useCarrierConfigInstrumentation) {
                    return applyCarrierConfigViaInstrumentation(
                            packageName, subId, feature, value);
                }

                Object service = loadCarrierConfigService();
                PersistableBundle current = loadCarrierConfigForSubId(service, subId);
                PersistableBundle updates = CarrierConfigOverrides.build(current, feature, value);

                if (updates.isEmpty()) {
                    throw new IllegalStateException("No supported CarrierConfig keys are available for this option.");
                }

                try {
                    applyCarrierConfigOverride(service, subId, updates);
                } catch (Throwable directFailure) {
                    Throwable cause = CarrierConfigReflectionUtils.unwrapInvocationTarget(directFailure);

                    if (Build.VERSION.SDK_INT >= 34 && isShellOverrideDenied(cause)) {
                        useCarrierConfigInstrumentation = true;

                        DebugLogger.add(
                                "ReflectionUserService: Shell refused CarrierConfig override, switching to instrumentation.");
                        return applyCarrierConfigViaInstrumentation(packageName, subId, feature, value);
                    }

                    throw CarrierConfigReflectionUtils.asException(cause, "CarrierConfig update failed.");
                }

                long deadline = System.currentTimeMillis() + 6000L;
                while (System.currentTimeMillis() < deadline) {
                    PersistableBundle verified = loadCarrierConfigForSubId(service, subId);

                    if (CarrierConfigOverrides.containsValues(verified, updates)) {
                        return "Carrier configuration applied and verified for subscription "
                                + subId + ".";
                    }

                    Thread.sleep(200L);
                }

                throw new IllegalStateException("The system did not apply the requested CarrierConfig values.");
            } catch (RuntimeException e) {
                throw e;
            } catch (Throwable t) {
                Throwable cause = CarrierConfigReflectionUtils.unwrapInvocationTarget(t);
                String message = cause.getMessage();

                throw new IllegalStateException("CarrierConfig update failed: " + cause.getClass().getSimpleName()
                        + (message == null || message.isEmpty() ? "" : ": " + message), cause);
            }
        } finally {
            finishCarrierConfigOperation();
        }
    }

    private void beginCarrierConfigOperation() {
        synchronized (lifecycleLock) {
            activeCarrierConfigOperations++;
        }
    }

    private void finishCarrierConfigOperation() {
        boolean shouldExit;

        synchronized (lifecycleLock) {
            activeCarrierConfigOperations--;
            shouldExit = destroyRequested && activeCarrierConfigOperations == 0;
        }

        if (shouldExit) {
            DebugLogger.add("ReflectionUserService: CarrierConfig operation finished, completing Shizuku shutdown.");
            System.exit(0);
        }
    }

    private static boolean isShellOverrideDenied(Throwable throwable) {
        Throwable cause = CarrierConfigReflectionUtils.unwrapInvocationTarget(throwable);

        if (cause instanceof SecurityException)
            return true;

        String message = cause.getMessage();
        return message != null && message.toLowerCase(Locale.ROOT).contains("cannot be invoked by shell");
    }

    @RequiresApi(api = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private static String applyCarrierConfigViaInstrumentation(String packageName, int subId, String feature,
            String value) throws Exception {
        InstrumentationCommandResult command = runInstrumentationCommand(packageName, subId, feature, value, true);

        if (isNoRestartOptionRejected(command.output)) {
            command = runInstrumentationCommand(packageName, subId, feature, value, false);
        }

        String error = instrumentationResult(command.output, "error");
        String result = instrumentationResult(command.output, "result");
        String code = instrumentationCode(command.output);

        if (error != null) {
            throw new IllegalStateException("CarrierConfig instrumentation failed: " + error + ".");
        }

        if (command.exitCode != 0 || !"-1".equals(code) || result == null) {
            throw new IllegalStateException("CarrierConfig instrumentation did not confirm success.");
        }

        return result;
    }

    @RequiresApi(api = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private static InstrumentationCommandResult runInstrumentationCommand(String packageName, int subId, String feature,
            String value, boolean noRestart) throws Exception {
        String component = packageName + "/" + CarrierConfigInstrumentation.class.getName();
        List<String> command = new ArrayList<>();
        command.add("/system/bin/am");
        command.add("instrument");
        command.add("-w");

        if (noRestart)
            command.add("--no-restart");

        command.add("-e");
        command.add("subId");
        command.add(Integer.toString(subId));
        command.add("-e");
        command.add("feature");
        command.add(feature);
        command.add("-e");
        command.add("value");
        command.add(value);
        command.add(component);

        Process process = new ProcessBuilder(command).redirectErrorStream(true).start();

        ByteArrayOutputStream capturedOutput = new ByteArrayOutputStream();
        FutureTask<Void> outputTask = new FutureTask<>(() -> {
            try (InputStream input = process.getInputStream()) {
                byte[] bytes = new byte[4096];
                int count;

                while ((count = input.read(bytes)) != -1) {
                    synchronized (capturedOutput) {
                        capturedOutput.write(bytes, 0, count);
                    }
                }
            }

            return null;
        });

        Thread outputReader = new Thread(outputTask, "carrier-config-instrumentation-output");
        outputReader.setDaemon(true);
        outputReader.start();

        boolean finished = process.waitFor(45L, TimeUnit.SECONDS);
        if (!finished) {
            process.destroy();

            if (!process.waitFor(1500L, TimeUnit.MILLISECONDS)) {
                process.destroyForcibly();
                process.waitFor(1500L, TimeUnit.MILLISECONDS);
            }

            outputReader.join(1500L);

            String partialOutput;
            synchronized (capturedOutput) {
                partialOutput = capturedOutput.toString(StandardCharsets.UTF_8);
            }

            String stage = instrumentationStage(partialOutput);
            String detail = partialOutput.trim();

            if (detail.length() > 700) {
                detail = detail.substring(detail.length() - 700);
            }

            StringBuilder message = new StringBuilder(
                    "CarrierConfig instrumentation did not finish within 45 seconds.");

            if (stage != null) {
                message.append(" Last reported stage: ").append(stage).append(".");
            } else {
                message.append(" No instrumentation stage was reported, the runner may not have started.");
            }

            if (!detail.isEmpty())
                message.append(" Output: ").append(detail);

            outputTask.cancel(true);
            throw new IllegalStateException(message.toString());
        }

        outputTask.get(5L, TimeUnit.SECONDS);
        String output;
        synchronized (capturedOutput) {
            output = capturedOutput.toString(StandardCharsets.UTF_8);
        }

        return new InstrumentationCommandResult(output, process.exitValue());
    }

    private static boolean isNoRestartOptionRejected(String output) {
        if (output == null)
            return false;

        String normalized = output.toLowerCase(Locale.ROOT);
        return normalized.contains("unknown option: --no-restart")
                || normalized.contains("unknown option --no-restart")
                || normalized.contains("unrecognized option: --no-restart");
    }

    private static final class InstrumentationCommandResult {
        private final String output;
        private final int exitCode;

        private InstrumentationCommandResult(String output, int exitCode) {
            this.output = output;
            this.exitCode = exitCode;
        }
    }

    private static String instrumentationStage(String output) {
        String prefix = "INSTRUMENTATION_STATUS: stage=";
        String stage = null;

        for (String line : output.split("\\r?\\n")) {
            String trimmed = line.trim();
            if (trimmed.startsWith(prefix))
                stage = trimmed.substring(prefix.length());
        }

        return stage;
    }

    private static String instrumentationResult(String output, String key) {
        String prefix = "INSTRUMENTATION_RESULT: " + key + "=";

        for (String line : output.split("\\r?\\n")) {
            String trimmed = line.trim();
            if (trimmed.startsWith(prefix))
                return trimmed.substring(prefix.length());
        }

        return null;
    }

    private static String instrumentationCode(String output) {
        String prefix = "INSTRUMENTATION_CODE:";

        for (String line : output.split("\\r?\\n")) {
            String trimmed = line.trim();
            if (trimmed.startsWith(prefix))
                return trimmed.substring(prefix.length()).trim();
        }

        return null;
    }

    private Object loadCarrierConfigService() throws Exception {
        @SuppressLint("PrivateApi")
        Class<?> serviceManagerClass = Class.forName("android.os.ServiceManager");
        Object binder = serviceManagerClass.getMethod("getService", String.class)
                .invoke(null, "carrier_config");

        if (binder == null) {
            throw new IllegalStateException("The carrier_config system service is unavailable.");
        }

        String descriptor = (String) binder.getClass()
                .getMethod("getInterfaceDescriptor").invoke(binder);
        Class<?> stubClass = Class.forName(descriptor + "$Stub");
        Class<?> binderClass = Class.forName("android.os.IBinder");
        Object service = stubClass.getMethod("asInterface", binderClass).invoke(null, binder);

        if (service == null) {
            throw new IllegalStateException("Could not connect to the carrier_config service.");
        }

        return service;
    }

    private static String getCallingPackageName() {
        return android.os.Process.myUid() == 0 ? "root" : "com.android.shell";
    }

    private PersistableBundle loadCarrierConfigForSubId(Object service, int subId) throws Exception {
        Method method = findMethod(service, "getConfigForSubIdWithFeature", 3);
        Object result = null;

        if (method != null) {
            try {
                result = CarrierConfigReflectionUtils.invokeAndUnwrap(method, service,
                        "CarrierConfig system service call failed.", subId, getCallingPackageName(), null);
            } catch (Exception ignored) {
            }
        }

        if (!(result instanceof PersistableBundle)) {
            method = findMethod(service, "getConfigForSubId", 2);

            if (method != null) {
                try {
                    result = CarrierConfigReflectionUtils.invokeAndUnwrap(method, service,
                            "CarrierConfig system service call failed.", subId, getCallingPackageName());
                } catch (Exception ignored) {
                }
            }
        }

        if (!(result instanceof PersistableBundle)) {
            method = findMethod(service, "getConfigForSubId", 1);

            if (method != null) {
                try {
                    result = CarrierConfigReflectionUtils.invokeAndUnwrap(method, service,
                            "CarrierConfig system service call failed.", subId);
                } catch (Exception ignored) {
                }
            }
        }

        if (!(result instanceof PersistableBundle)) {
            throw new IllegalStateException(
                    "CarrierConfig is not available for the selected subscription " + subId + ".");
        }

        return (PersistableBundle) result;
    }

    private static void applyCarrierConfigOverride(Object service, int subId, PersistableBundle updates)
            throws Exception {
        Method method = CarrierConfigReflectionUtils.findOverrideConfigMethod(service, 3);

        if (method != null) {
            CarrierConfigReflectionUtils.invokeAndUnwrap(method, service, "CarrierConfig system service call failed.",
                    subId, updates, false);
            return;
        }

        method = CarrierConfigReflectionUtils.findOverrideConfigMethod(service, 2);
        if (method != null) {
            CarrierConfigReflectionUtils.invokeAndUnwrap(method, service, "CarrierConfig system service call failed.",
                    subId, updates);
            return;
        }

        throw new UnsupportedOperationException(
                "This Android build does not expose a supported CarrierConfig override method.");
    }

    private static Method findMethod(Object service, String name, int parameterCount) {
        for (Method method : service.getClass().getMethods()) {
            if (!method.getName().equals(name)
                    || method.getParameterTypes().length != parameterCount) {
                continue;
            }

            Class<?>[] parameterTypes = method.getParameterTypes();
            if (parameterCount > 0 && parameterTypes[0] != int.class)
                continue;
            if (name.equals("getConfigForSubIdWithFeature")
                    && (parameterCount != 3
                            || parameterTypes[1] != String.class
                            || parameterTypes[2] != String.class)) {
                continue;
            }
            if (name.equals("getConfigForSubId")
                    && parameterCount == 2
                    && parameterTypes[1] != String.class) {
                continue;
            }
            return method;
        }
        return null;
    }

    private PersistableBundle loadCarrierConfig(int subId) {
        if (subId <= 0)
            return null;

        try {
            Object service = loadCarrierConfigService();
            return loadCarrierConfigForSubId(service, subId);
        } catch (Throwable ignored) {
            return null;
        }
    }

    @Override
    public void destroy() {
        boolean shouldExit;
        synchronized (lifecycleLock) {
            destroyRequested = true;
            shouldExit = activeCarrierConfigOperations == 0;
        }

        if (shouldExit) {
            System.exit(0);
            return;
        }

        DebugLogger.add(
                "ReflectionUserService: Deferring Shizuku shutdown until the CarrierConfig operation has finished.");
    }
}