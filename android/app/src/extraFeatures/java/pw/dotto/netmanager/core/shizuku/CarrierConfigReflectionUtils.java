package pw.dotto.netmanager.core.shizuku;

import android.os.PersistableBundle;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/**
 * NetManager's CarrierConfigReflectionUtils provides shared reflection helpers
 * for CarrierConfig operations.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public final class CarrierConfigReflectionUtils {
    private CarrierConfigReflectionUtils() {
    }

    public static Method findOverrideConfigMethod(Object target, int parameterCount) {
        if (target == null || (parameterCount != 2 && parameterCount != 3))
            return null;

        for (Method method : target.getClass().getMethods()) {
            if (!"overrideConfig".equals(method.getName()))
                continue;

            Class<?>[] parameterTypes = method.getParameterTypes();
            if (parameterTypes.length != parameterCount || parameterTypes[0] != int.class
                    || parameterTypes[1] != PersistableBundle.class) {
                continue;
            }

            if (parameterCount == 2 || parameterTypes[2] == boolean.class)
                return method;
        }

        return null;
    }

    public static Object invokeAndUnwrap(Method method, Object receiver, String errorMessage, Object... args)
            throws Exception {
        try {
            return method.invoke(receiver, args);
        } catch (InvocationTargetException error) {
            throw asException(unwrapInvocationTarget(error.getCause()), errorMessage);
        }
    }

    public static Throwable unwrapInvocationTarget(Throwable throwable) {
        Throwable current = throwable;

        while (current instanceof InvocationTargetException && current.getCause() != null)
            current = current.getCause();

        return current;
    }

    public static Exception asException(Throwable throwable, String errorMessage) {
        if (throwable instanceof Exception)
            return (Exception) throwable;

        if (throwable instanceof Error)
            throw (Error) throwable;

        return new IllegalStateException(errorMessage, throwable);
    }
}
