package pw.dotto.netmanager.handlers;

import android.annotation.SuppressLint;

import androidx.annotation.NonNull;

import java.lang.ref.WeakReference;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import pw.dotto.netmanager.core.shizuku.ShizukuClient;
import pw.dotto.netmanager.MainActivity;
import pw.dotto.netmanager.core.shizuku.ShizukuReflectionBridge;
import pw.dotto.netmanager.utils.Permissions;

/**
 * NetManager's AdvancedChannelHandler is a channel handler for most advanced
 * mode platform calls across NetManager.
 * This class handles advanced mode cell data fetching from the Flutter side.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public class AdvancedChannelHandler implements MethodChannel.MethodCallHandler {
    private static final ExecutorService BEARER_EXECUTOR = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "netmanager-bearers");
        thread.setDaemon(true);
        return thread;
    });

    private final WeakReference<MainActivity> activityReference;
    private final BearerEventStreamHandler bearerEventStreamHandler;

    public AdvancedChannelHandler(MainActivity activity, BearerEventStreamHandler bearerEventStreamHandler) {
        activityReference = new WeakReference<>(activity);
        this.bearerEventStreamHandler = bearerEventStreamHandler;
    }

    @SuppressLint("MissingPermission")
    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        MainActivity activity = activityReference.get();
        if (activity == null)
            return;

        switch (call.method) {
            case "startBearerMonitoring":
                if (!activity.isAdvancedMode()) {
                    result.error("ADVANCED_MODE_DISABLED", "Advanced mode is not enabled.", null);
                    return;
                }

                int requestedSlot = activity.getSelectedSim();
                if (call.arguments instanceof Map) {
                    Object slotArgument = ((Map<?, ?>) call.arguments).get("slot");

                    if (slotArgument instanceof Number) {
                        requestedSlot = ((Number) slotArgument).intValue();
                    }
                }

                final int slot = requestedSlot;
                final int bearerSubId = activity.getCore() != null ? activity.getCore().getSubscriptionId(slot) : -1;
                if (bearerSubId <= 0) {
                    result.success(false);
                    return;
                }

                BEARER_EXECUTOR.execute(() -> {
                    boolean started = ShizukuReflectionBridge.startBearerMonitoring(bearerSubId, slot,
                            new ShizukuReflectionBridge.BearerDataCallback() {
                                @Override
                                public void onData(String json) {
                                    bearerEventStreamHandler.emit(json);
                                }

                                @Override
                                public void onError(String message) {
                                    bearerEventStreamHandler.emitError(message);
                                }
                            });

                    MainActivity current = activityReference.get();
                    if (current != null) {
                        current.runOnUiThread(() -> result.success(started));
                    }
                });
                break;

            case "stopBearerMonitoring":
                BEARER_EXECUTOR.execute(() -> {
                    ShizukuReflectionBridge.stopBearerMonitoring();
                    MainActivity current = activityReference.get();

                    if (current != null) {
                        current.runOnUiThread(() -> result.success(true));
                    }
                });
                break;

            case "getAdvancedModeData":
                if (!activity.isAdvancedMode()) {
                    result.error("ADVANCED_MODE_DISABLED", "Advanced mode is not enabled.", null);
                    return;
                }

                ImsRuntime imsRuntime = activity.getImsRuntime();
                WeakReference<MainActivity> activityReference = this.activityReference;

                new Thread(() -> {
                    try {
                        MainActivity currentActivity = activityReference.get();
                        if (currentActivity == null)
                            return;

                        int selectedSim = currentActivity.getSelectedSim();
                        int subId = currentActivity.getCore() != null
                                ? currentActivity.getCore().getSubscriptionId(selectedSim)
                                : -1;

                        Map<String, Object> advancedData = ShizukuClient.fetch(subId, selectedSim);

                        Map<String, Object> runtimeIms = null;
                        currentActivity = activityReference.get();

                        if (currentActivity != null && Permissions.check(activity))
                            runtimeIms = imsRuntime.readImsRuntimeState();

                        @SuppressWarnings("unchecked")
                        Map<String, Object> imsMap = (Map<String, Object>) advancedData.get("ims");
                        if (imsMap == null) {
                            imsMap = new HashMap<>();
                            advancedData.put("ims", imsMap);
                        }

                        if (runtimeIms != null)
                            imsMap.putAll(runtimeIms);

                        currentActivity = activityReference.get();
                        if (currentActivity != null) {
                            MainActivity finalActivity = currentActivity;
                            finalActivity
                                    .runOnUiThread(() -> result.success(finalActivity.getGson().toJson(advancedData)));
                        }
                    } catch (Exception e) {
                        MainActivity finalActivity = activityReference.get();
                        if (finalActivity != null) {
                            finalActivity
                                    .runOnUiThread(() -> result.error("ADVANCED_DATA_ERROR", e.getMessage(), null));
                        }
                    }
                }).start();
                break;

            case "setCarrierConfig":
                if (!activity.isAdvancedMode()) {
                    result.error("ADVANCED_MODE_DISABLED", "Advanced mode is not enabled.", null);
                    return;
                }

                if (!(call.arguments instanceof Map)) {
                    result.error("INVALID_ARGUMENTS", "Missing carrier configuration options.", null);
                    return;
                }

                Map<?, ?> arguments = (Map<?, ?>) call.arguments;
                Object featureValue = arguments.get("feature");
                Object configValue = arguments.get("value");

                if (!(featureValue instanceof String) || !(configValue instanceof String)) {
                    result.error("INVALID_ARGUMENTS", "Invalid carrier configuration options.", null);
                    return;
                }

                String feature = (String) featureValue;
                String value = (String) configValue;
                WeakReference<MainActivity> editActivityReference = this.activityReference;

                new Thread(() -> {
                    try {
                        MainActivity currentActivity = editActivityReference.get();

                        if (currentActivity == null)
                            return;

                        if (!currentActivity.isAdvancedMode()) {
                            currentActivity.runOnUiThread(() -> result.error(
                                    "ADVANCED_MODE_DISABLED",
                                    "Advanced mode is not enabled.",
                                    null));
                            return;
                        }

                        int selectedSim = currentActivity.getSelectedSim();
                        int subId = currentActivity.getCore() != null
                                ? currentActivity.getCore().getSubscriptionId(selectedSim)
                                : -1;

                        if (subId <= 0) {
                            throw new IllegalStateException(
                                    "No active subscription is available for the selected SIM.");
                        }

                        String response = ShizukuReflectionBridge.setCarrierConfig(subId, feature, value,
                                currentActivity.getPackageName());
                        MainActivity finalActivity = editActivityReference.get();

                        if (finalActivity != null) {
                            finalActivity.runOnUiThread(() -> result.success(response));
                        }
                    } catch (Exception e) {
                        MainActivity finalActivity = editActivityReference.get();

                        if (finalActivity != null) {
                            finalActivity.runOnUiThread(() -> result.error(
                                    "CARRIER_CONFIG_UPDATE_ERROR",
                                    e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage(),
                                    null));
                        }
                    }
                }).start();
                break;

            default:
                result.notImplemented();
                break;
        }
    }
}
