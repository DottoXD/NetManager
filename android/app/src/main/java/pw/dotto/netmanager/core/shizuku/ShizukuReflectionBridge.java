package pw.dotto.netmanager.core.shizuku;

import static pw.dotto.netmanager.core.sources.telephony.TelephonyCellDataSource.CELL_INFO_UNAVAILABLE;
import static pw.dotto.netmanager.MainActivity.PACKAGE_NAME;

import android.content.ComponentName;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

import pw.dotto.netmanager.utils.DebugLogger;
import pw.dotto.netmanager.utils.Permissions;
import rikka.shizuku.Shizuku;

/**
 * NetManager's ShizukuReflectionBridge is the bridge component which can be
 * called across the codebase to perform reflection with Shizuku.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public class ShizukuReflectionBridge {
    private static final int USER_SERVICE_VERSION = 12;
    private static final String USER_SERVICE_CLASS = "pw.dotto.netmanager.core.shizuku.ReflectionUserService";
    private static final long BIND_TIMEOUT_MS = 10000;
    private static final Object bindLock = new Object();

    private static volatile IReflectionUserService service;
    private static volatile IBearerDataListener.Stub bearerDataListener;
    private static volatile boolean bindInFlight = false;

    public interface BearerDataCallback {
        void onData(String json);

        void onError(String message);
    }

    public static int getHiddenIntField(Parcelable signalStrength, String className, String fieldName) {
        IReflectionUserService current = ensureServiceIsRunning();

        if (current == null)
            return CELL_INFO_UNAVAILABLE;

        byte[] bytes = marshal(signalStrength);
        if (bytes == null)
            return CELL_INFO_UNAVAILABLE;

        try {
            return current.getHiddenIntField(bytes, className, fieldName);
        } catch (Exception e) {
            invalidateService("getHiddenIntField", e);
            return CELL_INFO_UNAVAILABLE;
        }
    }

    public static String getAdvancedState(int subId) {
        IReflectionUserService current = ensureServiceIsRunning();
        if (current == null)
            return null;

        try {
            return current.getAdvancedState(subId);
        } catch (Exception e) {
            invalidateService("getAdvancedState", e);
            return null;
        }
    }

    public static String setCarrierConfig(int subId, String feature, String value, String packageName) {
        IReflectionUserService current = ensureServiceIsRunning();

        if (current == null) {
            throw new IllegalStateException("Shizuku reflection service is unavailable.");
        }

        try {
            return current.setCarrierConfig(subId, feature, value, packageName);
        } catch (Exception e) {
            invalidateService("setCarrierConfig", e);
            throw new IllegalStateException(e.getMessage() == null ? "CarrierConfig update failed." : e.getMessage(),
                    e);
        }
    }

    public static boolean startBearerMonitoring(int subId, int slot, BearerDataCallback callback) {
        IReflectionUserService current = ensureServiceIsRunning();
        if (current == null || callback == null) {
            return false;
        }

        try {
            IBearerDataListener.Stub listener = new IBearerDataListener.Stub() {
                @Override
                public void onBearerData(String json) {
                    callback.onData(json);
                }

                @Override
                public void onBearerError(String message) {
                    callback.onError(message);
                }
            };

            String status = current.startBearerMonitoring(subId, slot, listener);
            boolean started = "started".equals(status);
            bearerDataListener = started ? listener : null;
            DebugLogger.add("Shizuku bearer monitoring: " + status + ".");
            return started;
        } catch (Exception error) {
            bearerDataListener = null;
            invalidateService("startBearerMonitoring", error);
            return false;
        }
    }

    public static void stopBearerMonitoring() {
        IReflectionUserService current = service;
        bearerDataListener = null;
        if (current == null) {
            return;
        }

        try {
            if (current.asBinder().pingBinder()) {
                current.stopBearerMonitoring();
            }
        } catch (Exception error) {
            DebugLogger.add("Shizuku bearer monitor stop failed: " + error.getMessage() + ".");
        }
    }

    public static boolean isShellSessionAvailable() {
        return ensureServiceIsRunning() != null;
    }

    public static boolean isShellSessionKnownAvailable() {
        IReflectionUserService current = service;

        if (current == null)
            return false;

        try {
            return current.asBinder().pingBinder() && current.getExecutionUid() == 2000;
        } catch (Throwable ignored) {
            service = null;
            return false;
        }
    }

    public static String executeNetworkLockCommand(String requestJson) {
        IReflectionUserService current = ensureServiceIsRunning();

        if (current == null) {
            throw new IllegalStateException(
                    "Shizuku must be running with ADB/shell permissions. Root Shizuku is not supported.");
        }

        try {
            return current.executeNetworkLockCommand(requestJson);
        } catch (Exception e) {
            invalidateService("networkLock", e);
            throw new IllegalStateException(e.getMessage() == null ? "Network lock request failed." : e.getMessage(),
                    e);
        }
    }

    private static void invalidateService(String component, Exception e) {
        service = null;
        bearerDataListener = null;

        DebugLogger.add("ShizukuReflectionBridge: " + component
                + " failed (" + e.getClass().getSimpleName()
                + "): " + e.getMessage() + ".");
    }

    private static IReflectionUserService ensureServiceIsRunning() {
        if (!Permissions.checkShizuku()) {
            return null;
        }

        IReflectionUserService current = service;
        if (current != null) {
            try {
                if (current.asBinder().pingBinder()) {
                    int executionUid = current.getExecutionUid();
                    if (executionUid == 2000)
                        return current;
                    DebugLogger.add("ShizukuReflectionBridge: refusing UID " + executionUid + ".");
                }
            } catch (Throwable ignored) {
            }

            service = null;
        }

        return bindBlocking();
    }

    private static void unbindRejectedService(Shizuku.UserServiceArgs args, ServiceConnection connection) {
        try {
            Shizuku.unbindUserService(args, connection, true);
        } catch (Throwable error) {
            DebugLogger.add("ShizukuReflectionBridge: could not remove rejected user service: "
                    + error.getClass().getSimpleName() + ": " + error.getMessage() + ".");
        }
    }

    private static byte[] marshal(Parcelable parcelable) {
        Parcel parcel = Parcel.obtain();

        try {
            parcel.writeParcelable(parcelable, 0);
            return parcel.marshall();
        } catch (Exception e) {
            DebugLogger.add("ShizukuReflectionBridge marshal failed: " + e.getMessage() + ".");
            return null;
        } finally {
            parcel.recycle();
        }
    }

    private static IReflectionUserService bindBlocking() {
        synchronized (bindLock) {
            if (service != null)
                return service;
            if (bindInFlight)
                return null;

            bindInFlight = true;
        }

        try {
            int perm = Shizuku.checkSelfPermission();

            DebugLogger.add("ShizukuReflectionBridge: version "
                    + Shizuku.getVersion()
                    + ", pingBinder " + Shizuku.pingBinder()
                    + ", permission " + (perm == PackageManager.PERMISSION_GRANTED
                            ? "granted"
                            : "denied (" + perm + ")")
                    + ".");
        } catch (Throwable t) {
            DebugLogger.add("ShizukuReflectionBridge: Shizuku probe threw "
                    + t.getClass().getSimpleName() + ": " + t.getMessage() + ".");
        }

        final CountDownLatch latch = new CountDownLatch(1);
        final AtomicReference<IBinder> resultBinder = new AtomicReference<>();
        final AtomicReference<String> disconnectReason = new AtomicReference<>();
        final AtomicBoolean bindWaitTimedOut = new AtomicBoolean(false);

        Shizuku.UserServiceArgs args = new Shizuku.UserServiceArgs(
                new ComponentName(PACKAGE_NAME, USER_SERVICE_CLASS))
                .daemon(false)
                .processNameSuffix("reflection")
                .debuggable(false)
                .version(USER_SERVICE_VERSION);

        ServiceConnection connection = new ServiceConnection() {
            @Override
            public void onServiceConnected(ComponentName name, IBinder binder) {
                DebugLogger.add("ShizukuReflectionBridge: onServiceConnected fired, binder is "
                        + (binder == null ? "null" : "alive") + ".");

                try {
                    if (binder == null) {
                        disconnectReason.set("null binder");
                        return;
                    }

                    IReflectionUserService candidate = IReflectionUserService.Stub.asInterface(binder);
                    int executionUid = candidate.getExecutionUid();

                    if (executionUid != 2000 || bindWaitTimedOut.get()) {
                        disconnectReason.set(executionUid != 2000 ? "rejected UID " + executionUid
                                : "connection arrived after bind timeout");
                        unbindRejectedService(args, this);
                        return;
                    }

                    resultBinder.set(binder);
                } catch (Throwable error) {
                    disconnectReason.set("could not verify service UID: " + error.getClass().getSimpleName());
                    unbindRejectedService(args, this);
                } finally {
                    latch.countDown();
                }
            }

            @Override
            public void onServiceDisconnected(ComponentName name) {
                DebugLogger.add("ShizukuReflectionBridge: onServiceDisconnected.");
                disconnectReason.set("onServiceDisconnected");
                service = null;
            }

            @Override
            public void onBindingDied(ComponentName name) {
                DebugLogger.add("ShizukuReflectionBridge: onBindingDied (service process died).");
                disconnectReason.set("onBindingDied");
                service = null;
                latch.countDown();
            }

            @Override
            public void onNullBinding(ComponentName name) {
                DebugLogger.add("ShizukuReflectionBridge: onNullBinding (service returned null binder).");
                disconnectReason.set("onNullBinding");
                latch.countDown();
            }
        };

        long start = System.currentTimeMillis();
        try {
            DebugLogger.add("ShizukuReflectionBridge: calling bindUserService with version "
                    + USER_SERVICE_VERSION + "!");
            Shizuku.bindUserService(args, connection);
        } catch (Throwable e) {
            DebugLogger.add("ShizukuReflectionBridge: bindUserService threw "
                    + e.getClass().getSimpleName() + ": " + e.getMessage() + ".");
            synchronized (bindLock) {
                bindInFlight = false;
            }

            return null;
        }

        boolean connectedInTime = false;

        try {
            connectedInTime = latch.await(BIND_TIMEOUT_MS, TimeUnit.MILLISECONDS);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        } finally {
            if (!connectedInTime) {
                bindWaitTimedOut.set(true);
                unbindRejectedService(args, connection);
            }
            synchronized (bindLock) {
                bindInFlight = false;
            }
        }

        long elapsed = System.currentTimeMillis() - start;

        if (!connectedInTime) {
            DebugLogger.add("ShizukuReflectionBridge: binding did not complete within " + BIND_TIMEOUT_MS + "ms.");
            return null;
        }

        IBinder binder = resultBinder.get();
        if (binder == null) {
            DebugLogger.add("ShizukuReflectionBridge: no binder after " + elapsed
                    + "ms, " + disconnectReason.get() + ".");

            return null;
        }
        if (!binder.pingBinder()) {
            DebugLogger.add("ShizukuReflectionBridge: binder dead on arrival ("
                    + elapsed + "ms).");

            return null;
        }

        DebugLogger.add("ShizukuReflectionBridge: bound in " + elapsed + "ms.");
        IReflectionUserService bound = IReflectionUserService.Stub.asInterface(binder);

        try {
            int executionUid = bound.getExecutionUid();

            if (executionUid != 2000) {
                DebugLogger.add("ShizukuReflectionBridge: refusing Shizuku user service UID " + executionUid + ".");
                unbindRejectedService(args, connection);
                return null;
            }
        } catch (Throwable error) {
            DebugLogger.add("ShizukuReflectionBridge: could not verify Shizuku UID: " + error.getClass().getSimpleName()
                    + ": " + error.getMessage() + ".");
            unbindRejectedService(args, connection);
            return null;
        }

        service = bound;

        return bound;
    }
}