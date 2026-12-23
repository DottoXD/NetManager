package pw.dotto.netmanager.core.shizuku;

import android.annotation.SuppressLint;
import android.os.Build;
import android.os.IBinder;
import android.telephony.PreciseDataConnectionState;
import android.telephony.TelephonyCallback;

import com.google.gson.Gson;
import com.google.gson.JsonObject;

import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * NetManager's ShizukuBearerMonitor reads data connection callbacks from
 * Telephony's registry to gather advanced bearer data.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public class ShizukuBearerMonitor {
    private static final String SHELL_PACKAGE = "com.android.shell";
    private static final int EVENT_PRECISE_DATA_CONNECTION_STATE = 13;
    private static final Object LOCK = new Object();
    private static final Gson GSON = new Gson();

    private static Registration activeRegistration;

    private ShizukuBearerMonitor() {
    }

    public static String start(int subId, int slot, IBearerDataListener listener) throws Exception {
        if (android.os.Process.myUid() != 2000) {
            throw new SecurityException("Bearer monitoring requires Shizuku shell permissions.");
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return "unsupported";
        }

        if (subId <= 0) {
            return "no_active_subscription";
        }

        if (listener == null) {
            return "missing_listener";
        }

        synchronized (LOCK) {
            stopLocked();

            ExecutorService executor = Executors.newSingleThreadExecutor(r -> {
                Thread thread = new Thread(r, "netmanager-precise-data");
                thread.setDaemon(true);
                return thread;
            });

            BearerCallback callback = new BearerCallback(slot, listener);
            try {
                initializeCallback(callback, executor);
                Object callbackBinder = getCallbackBinder(callback);
                Object registry = getTelephonyRegistry();
                invokeListenWithEventList(registry, true, true, subId, callbackBinder,
                        new int[] { EVENT_PRECISE_DATA_CONNECTION_STATE }, true);

                activeRegistration = new Registration(subId, executor, callback, callbackBinder, registry);

                return "started";
            } catch (Throwable error) {
                executor.shutdownNow();
                throw asException("Could not register the precise data connection callback.", error);
            }
        }
    }

    public static String stop() throws Exception {
        if (android.os.Process.myUid() != 2000) {
            throw new SecurityException("Bearer monitoring requires Shizuku shell permissions.");
        }

        synchronized (LOCK) {
            stopLocked();
        }

        return "stopped";
    }

    private static void stopLocked() {
        Registration current = activeRegistration;
        activeRegistration = null;
        if (current == null) {
            return;
        }

        try {
            invokeListenWithEventList(current.registry, false, false, current.subId, current.callbackBinder, new int[0],
                    true);
        } catch (Throwable ignored) {
        }

        current.executor.shutdownNow();
    }

    @SuppressLint("BlockedPrivateApi")
    private static void initializeCallback(TelephonyCallback callback, Executor executor) throws Exception {
        Method init = TelephonyCallback.class.getDeclaredMethod("init", Executor.class);
        init.setAccessible(true);
        init.invoke(callback, executor);
    }

    @SuppressLint("BlockedPrivateApi")
    private static Object getCallbackBinder(TelephonyCallback callback) throws Exception {
        Field field = TelephonyCallback.class.getDeclaredField("callback");
        field.setAccessible(true);

        Object binder = field.get(callback);
        if (binder == null) {
            throw new IllegalStateException("TelephonyCallback did not create its IPhoneStateListener binder.");
        }

        return binder;
    }

    private static Object getTelephonyRegistry() throws Exception {
        Class<?> serviceManager = Class.forName("android.os.ServiceManager");
        Method getService = serviceManager.getDeclaredMethod("getService", String.class);
        getService.setAccessible(true);

        Object binder = getService.invoke(null, "telephony.registry");
        if (!(binder instanceof IBinder)) {
            throw new IllegalStateException(
                    "The telephony.registry Binder service is unavailable.");
        }

        Class<?> stub = Class.forName("com.android.internal.telephony.ITelephonyRegistry$Stub");
        Method asInterface = stub.getDeclaredMethod("asInterface", IBinder.class);
        asInterface.setAccessible(true);
        Object registry = asInterface.invoke(null, binder);
        if (registry == null) {
            throw new IllegalStateException("Could not obtain ITelephonyRegistry.");
        }

        return registry;
    }

    private static void invokeListenWithEventList(Object registry, boolean renounceFineLocation,
            boolean renounceCoarseLocation, int subId, Object callbackBinder, int[] events, boolean notifyNow)
            throws Exception {
        Method target = findListenWithEventList(registry.getClass(), callbackBinder);

        if (target == null) {
            Class<?> iface = Class.forName("com.android.internal.telephony.ITelephonyRegistry");
            target = findListenWithEventList(iface, callbackBinder);
        }

        if (target == null) {
            throw new NoSuchMethodException(
                    "ITelephonyRegistry.listenWithEventList is unavailable.");
        }

        target.setAccessible(true);
        Object[] args;

        if (target.getParameterTypes().length == 8) {
            args = new Object[] {
                    renounceFineLocation,
                    renounceCoarseLocation,
                    subId,
                    SHELL_PACKAGE,
                    "",
                    callbackBinder,
                    events,
                    notifyNow
            };
        } else {
            args = new Object[] {
                    subId,
                    SHELL_PACKAGE,
                    "",
                    callbackBinder,
                    events,
                    notifyNow
            };
        }

        try {
            target.invoke(registry, args);
        } catch (InvocationTargetException error) {
            throw asException("Telephony registry rejected the callback.", error.getCause());
        }
    }

    private static Method findListenWithEventList(Class<?> owner, Object callbackBinder) {
        for (Method method : owner.getMethods()) {
            if (!"listenWithEventList".equals(method.getName()))
                continue;

            Class<?>[] types = method.getParameterTypes();
            if (types.length == 8
                    && types[0] == boolean.class
                    && types[1] == boolean.class
                    && types[2] == int.class
                    && types[3] == String.class
                    && types[4] == String.class
                    && types[5].isInstance(callbackBinder)
                    && types[6] == int[].class
                    && types[7] == boolean.class) {
                return method;
            }

            if (types.length == 6
                    && types[0] == int.class
                    && types[1] == String.class
                    && types[2] == String.class
                    && types[3].isInstance(callbackBinder)
                    && types[4] == int[].class
                    && types[5] == boolean.class) {
                return method;
            }
        }

        return null;
    }

    private static Exception asException(String prefix, Throwable error) {
        Throwable cause = error;
        while (cause instanceof InvocationTargetException && ((InvocationTargetException) cause).getCause() != null) {
            cause = ((InvocationTargetException) cause).getCause();
        }

        String detail = cause.getMessage();
        return new IllegalStateException(prefix + ": " + cause.getClass().getSimpleName()
                + (detail == null || detail.isEmpty() ? "." : ": " + detail + "."), cause);
    }

    private static Object call(Object target, String methodName) {
        if (target == null) {
            return null;
        }

        try {
            Method method = target.getClass().getMethod(methodName);
            method.setAccessible(true);
            return method.invoke(target);
        } catch (Throwable ignored) {
            try {
                Method method = target.getClass().getDeclaredMethod(methodName);
                method.setAccessible(true);
                return method.invoke(target);
            } catch (Throwable ignoredAgain) {
                return null;
            }
        }
    }

    private static Object callStatic(Class<?> target, String methodName, Class<?> parameterType, Object value) {
        try {
            Method method = target.getDeclaredMethod(methodName, parameterType);
            method.setAccessible(true);
            return method.invoke(null, value);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static void putIfPresent(JsonObject json, String key, Object value) {
        if (value == null) {
            return;
        }

        json.add(key, GSON.toJsonTree(value));
    }

    private static Long asLong(Object value) {
        return value instanceof Number ? ((Number) value).longValue() : null;
    }

    private static void putProtocolIfPresent(JsonObject json, String key, Object value) throws Exception {
        if (!(value instanceof Number))
            return;

        switch (((Number) value).intValue()) {
            case 0:
                json.addProperty(key, "IP");
                break;
            case 1:
                json.addProperty(key, "IPV6");
                break;
            case 2:
                json.addProperty(key, "IPV4V6");
                break;
            case 3:
                json.addProperty(key, "PPP");
                break;
            case 4:
                json.addProperty(key, "NON-IP");
                break;
            case 5:
                json.addProperty(key, "UNSTRUCTURED");
                break;
            default:
                json.add(key, GSON.toJsonTree(value));
                break;
        }
    }

    private static void addBandwidth(JsonObject json, Object qos, String direction) {
        String methodName = direction.equals("dl") ? "getDownlinkBandwidth" : "getUplinkBandwidth";
        Object bandwidth = call(qos, methodName);

        putIfPresent(
                json, "qos_max_" + direction + "_kbps",
                asLong(call(bandwidth, "getMaxBitrateKbps")));
        putIfPresent(
                json, "qos_guaranteed_" + direction + "_kbps",
                asLong(call(bandwidth, "getGuaranteedBitrateKbps")));
    }

    private static JsonObject toJson(int slot, PreciseDataConnectionState state) throws Exception {
        JsonObject json = new JsonObject();
        json.addProperty("event", "shizuku_bearer");
        json.addProperty("source", "telephony");
        json.addProperty("slot", slot);
        json.addProperty("timestamp_ms", System.currentTimeMillis());
        json.addProperty("dedicated", false);
        json.addProperty("identifier_type", "data_connection_id");

        Object id = call(state, "getId");
        putIfPresent(json, "data_connection_id", id);

        Object connectionState = call(state, "getState");
        putIfPresent(json, "state", connectionState);
        int stateValue = connectionState instanceof Number ? ((Number) connectionState).intValue() : -1;

        switch (stateValue) {
            case 0:
                json.addProperty("state_label", "DISCONNECTED");
                break;
            case 1:
                json.addProperty("state_label", "CONNECTING");
                break;
            case 2:
                json.addProperty("state_label", "CONNECTED");
                break;
            case 3:
                json.addProperty("state_label", "SUSPENDED");
                break;
            case 4:
                json.addProperty("state_label", "DISCONNECTING");
                break;
            default:
                json.addProperty("state_label", "UNKNOWN");
                break;
        }

        Object apnSetting = call(state, "getApnSetting");
        Object apnName = call(apnSetting, "getApnName");
        putIfPresent(json, "apn", apnName);

        Object apnMask = call(apnSetting, "getApnTypeBitmask");
        putIfPresent(json, "apn_type_bitmask", apnMask);
        putProtocolIfPresent(json, "apn_protocol", call(apnSetting, "getProtocol"));
        putProtocolIfPresent(json, "apn_roaming_protocol", call(apnSetting, "getRoamingProtocol"));

        if (apnMask instanceof Number) {
            Object typeLabels = callStatic(Class.forName("android.telephony.data.ApnSetting"),
                    "getApnTypesStringFromBitmask", int.class, ((Number) apnMask).intValue());
            putIfPresent(json, "apn_types", typeLabels);
        }

        Object networkType = call(state, "getNetworkType");
        putIfPresent(json, "network_type", networkType);
        if (networkType instanceof Number) {
            int rat = ((Number) networkType).intValue();

            if (rat == 13) {
                json.addProperty("network_label", "LTE");
            } else if (rat == 20) {
                json.addProperty("network_label", "NR");
            }
        }

        Object transportType = call(state, "getTransportType");
        putIfPresent(json, "transport_type", transportType);
        if (transportType instanceof Number) {
            int transport = ((Number) transportType).intValue();

            if (transport == 1) {
                json.addProperty("transport_label", "WWAN");
            } else if (transport == 2) {
                json.addProperty("transport_label", "WLAN");
            }
        }

        putIfPresent(json, "last_cause_code", call(state, "getLastCauseCode"));

        Object qos = call(state, "getDefaultQos");
        if (qos != null) {
            Object qci = call(qos, "getQci");
            Object fiveQi = call(qos, "get5Qi");

            if (qci instanceof Number) {
                json.addProperty("qos_class", "QCI");
                putIfPresent(json, "qci", qci);
            } else if (fiveQi instanceof Number) {
                json.addProperty("qos_class", "5QI");
                putIfPresent(json, "5qi", fiveQi);
            }

            putIfPresent(json, "qfi", call(qos, "getQfi"));
            putIfPresent(json, "qos_averaging_window_ms", call(qos, "getAveragingWindow"));
            addBandwidth(json, qos, "dl");
            addBandwidth(json, qos, "ul");
        }

        boolean active = stateValue == 2 || stateValue == 3 || (stateValue < 0 && apnName != null);
        json.addProperty("active", active);

        return json;
    }

    private static final class Registration {
        final int subId;
        final ExecutorService executor;
        final TelephonyCallback callback;
        final Object callbackBinder;
        final Object registry;

        Registration(int subId, ExecutorService executor, TelephonyCallback callback, Object callbackBinder,
                Object registry) {
            this.subId = subId;
            this.executor = executor;
            this.callback = callback;
            this.callbackBinder = callbackBinder;
            this.registry = registry;
        }
    }

    private static final class BearerCallback extends TelephonyCallback
            implements TelephonyCallback.PreciseDataConnectionStateListener {
        private final int slot;
        private final IBearerDataListener listener;

        BearerCallback(int slot, IBearerDataListener listener) {
            this.slot = slot;
            this.listener = listener;
        }

        @Override
        public void onPreciseDataConnectionStateChanged(PreciseDataConnectionState state) {
            if (state == null) {
                return;
            }

            try {
                listener.onBearerData(toJson(slot, state).toString());
            } catch (Throwable error) {
                try {
                    listener.onBearerError(error.getClass().getSimpleName() + ": " + error.getMessage() + ".");
                } catch (Throwable ignored) {
                }
            }
        }
    }
}