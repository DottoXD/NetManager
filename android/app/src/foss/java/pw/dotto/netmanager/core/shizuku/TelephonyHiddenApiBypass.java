
/*
 * Copyright (C) 2021-2025 LSPosed.
 *
 * Derived from the ART offset-discovery and CoreOjClassLoader fallback used by
 * LSPosed/AndroidHiddenApiBypass (Apache License 2.0).
 * https://github.com/LSPosed/AndroidHiddenApiBypass
 *
 * Adapted for NetManager.
 */
package pw.dotto.netmanager.core.shizuku;

import android.os.Build;

import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

/**
 * NetManager's TelephonyHiddenApiBypass enables hidden API access in the
 * current process for advanced telephony features.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public final class TelephonyHiddenApiBypass {
    private static final String[] EXEMPTIONS = {
            "Landroid/telephony/",
            "Lcom/android/internal/telephony/",
            "Lcom/mediatek/",
            "Landroid/os/ServiceManager;"
    };

    private static volatile boolean initialized;
    private static volatile boolean enabled;

    private TelephonyHiddenApiBypass() {
    }

    public static boolean initialize() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            enabled = true;
            initialized = true;
            return true;
        }

        if (initialized) {
            return enabled;
        }

        synchronized (TelephonyHiddenApiBypass.class) {
            if (initialized) {
                return enabled;
            }

            try {
                ArtRuntimeAccess art = ArtRuntimeAccess.create();
                Class<?> vmRuntimeClass = Class.forName(
                        "dalvik.system.VMRuntime", false, null);
                Object runtime = art.invoke(vmRuntimeClass, null, "getRuntime");

                art.invoke(vmRuntimeClass, runtime, "setHiddenApiExemptions",
                        (Object) EXEMPTIONS);

                enabled = true;
            } catch (Throwable error) {
                enabled = false;
            } finally {
                initialized = true;
            }

            return enabled;
        }
    }

    public static boolean isEnabled() {
        return initialized && enabled;
    }

    static class ArtAccessibleObjectMirror {
        private boolean override;
    }

    static final class ArtExecutableMirror extends ArtAccessibleObjectMirror {
        private ArtClassMirror declaringClass;
        private ArtClassMirror declaringClassOfOverriddenMethod;
        private Object[] parameters;
        private long artMethod;
        private int accessFlags;
    }

    static final class ArtMethodHandleMirror {
        private final java.lang.invoke.MethodType type = null;
        private java.lang.invoke.MethodType nominalType;
        private java.lang.invoke.MethodHandle cachedSpreadInvoker;
        protected final int handleKind = 0;
        protected final long artFieldOrMethod = 0;
    }

    static final class ArtClassMirror {
        private transient ClassLoader classLoader;
        private transient ArtClassMirror componentType;
        private transient Object dexCache;
        private transient Object extData;
        private transient Object[] ifTable;
        private transient String name;
        private transient ArtClassMirror superClass;
        private transient Object vtable;
        private transient long iFields;
        private transient long methods;
        private transient long sFields;
        private transient int accessFlags;
        private transient int classFlags;
        private transient int classSize;
        private transient int clinitThreadId;
        private transient int dexClassDefIndex;
        private transient volatile int dexTypeIndex;
        private transient int numReferenceInstanceFields;
        private transient int numReferenceStaticFields;
        private transient int objectSize;
        private transient int objectSizeAllocFastPath;
        private transient int primitiveType;
        private transient int referenceInstanceOffsets;
        private transient int status;
        private transient short copiedMethodsOffset;
        private transient short virtualMethodsOffset;
    }

    @SuppressWarnings("EmptyMethod")
    static final class ArtNeverCall {
        private static void a() {
        }

        private static void b() {
        }

        @SuppressWarnings("unused")
        private static int s;
        @SuppressWarnings("unused")
        private static int t;
        @SuppressWarnings("unused")
        private int i;
        @SuppressWarnings("unused")
        private int j;
    }

    static final class ArtInvokeStub {
        private static Object invoke(Object... args) {
            throw new IllegalStateException("ART method pointer was not installed");
        }

        private ArtInvokeStub(Object... args) {
            throw new IllegalStateException("ART constructor pointer was not installed");
        }
    }

    private static final class ArtRuntimeAccess {
        private final UnsafeAccess unsafe;
        private final long methodOffset;
        private final long methodsOffset;
        private final long artMethodSize;
        private final long artMethodBias;

        private ArtRuntimeAccess(UnsafeAccess unsafe,
                long methodOffset,
                long methodsOffset,
                long artMethodSize,
                long artMethodBias) {
            this.unsafe = unsafe;
            this.methodOffset = methodOffset;
            this.methodsOffset = methodsOffset;
            this.artMethodSize = artMethodSize;
            this.artMethodBias = artMethodBias;
        }

        static ArtRuntimeAccess create() throws Throwable {
            UnsafeAccess unsafe = UnsafeAccess.create();

            ClassLoader coreOj = new CoreLibraryClassLoader();

            Class<?> executableClass = coreOj.loadClass(
                    java.lang.reflect.Executable.class.getName());
            Class<?> methodHandleClass = coreOj.loadClass(
                    MethodHandle.class.getName());
            Class<?> classClass = coreOj.loadClass(Class.class.getName());

            long methodOffset = unsafe.objectFieldOffset(
                    executableClass.getDeclaredField("artMethod"));
            long artOffset = unsafe.objectFieldOffset(
                    methodHandleClass.getDeclaredField("artFieldOrMethod"));
            long methodsOffset = unsafe.objectFieldOffset(
                    classClass.getDeclaredField("methods"));

            long[] runtimeLayout = readRuntimeLayout(
                    unsafe, artOffset, methodsOffset);

            if (runtimeLayout[0] <= 0) {
                throw new IllegalStateException("Invalid ART method size: "
                        + runtimeLayout[0]);
            }

            return new ArtRuntimeAccess(unsafe, methodOffset,
                    methodsOffset, runtimeLayout[0], runtimeLayout[1]);
        }

        private static long[] readRuntimeLayout(UnsafeAccess unsafe,
                long artOffset,
                long methodsOffset) throws Throwable {
            Method methodA = ArtNeverCall.class.getDeclaredMethod("a");
            Method methodB = ArtNeverCall.class.getDeclaredMethod("b");
            methodA.setAccessible(true);
            methodB.setAccessible(true);

            MethodHandles.Lookup lookup = MethodHandles.lookup();
            MethodHandle handleA = lookup.unreflect(methodA);
            MethodHandle handleB = lookup.unreflect(methodB);

            long addressA = unsafe.getLong(handleA, artOffset);
            long addressB = unsafe.getLong(handleB, artOffset);
            long methodsArray = unsafe.getLong(ArtNeverCall.class, methodsOffset);

            if (methodsArray == 0) {
                throw new IllegalStateException("ART returned a null method table");
            }

            long methodSize = addressB - addressA;
            long methodBias = addressA - methodsArray - methodSize;

            if (methodSize <= 0) {
                throw new IllegalStateException("Invalid ArtMethod size: " + methodSize);
            }

            return new long[] { methodSize, methodBias };
        }

        Object invoke(Class<?> targetClass, Object receiver,
                String methodName, Object... args) throws Throwable {
            Method stub = ArtInvokeStub.class.getDeclaredMethod(
                    "invoke", Object[].class);
            stub.setAccessible(true);

            long methodsArray = unsafe.getLong(targetClass, methodsOffset);
            if (methodsArray == 0) {
                throw new NoSuchMethodException(
                        "No ART method table for " + targetClass.getName());
            }

            int methodCount = unsafe.getInt(methodsArray);
            if (methodCount <= 0 || methodCount > 65536) {
                throw new IllegalStateException("Invalid ART method count for "
                        + targetClass.getName() + ": " + methodCount);
            }

            for (int index = 0; index < methodCount; index++) {
                long artMethod = methodsArray
                        + (long) index * artMethodSize + artMethodBias;
                unsafe.putLong(stub, methodOffset, artMethod);

                if (!methodName.equals(stub.getName())) {
                    continue;
                }

                if (matches(stub.getParameterTypes(), args)) {
                    return stub.invoke(receiver, args);
                }
            }

            throw new NoSuchMethodException("Cannot find "
                    + targetClass.getName() + "." + methodName
                    + " with " + args.length + " argument(s)");
        }

        private static boolean matches(Class<?>[] parameterTypes, Object[] args) {
            if (parameterTypes.length != args.length) {
                return false;
            }

            for (int index = 0; index < parameterTypes.length; index++) {
                Class<?> type = parameterTypes[index];
                Object value = args[index];

                if (value == null) {
                    if (type.isPrimitive()) {
                        return false;
                    }
                } else if (type.isPrimitive()) {
                    if (!isPrimitiveWrapper(type, value)) {
                        return false;
                    }
                } else if (!type.isInstance(value)) {
                    return false;
                }
            }

            return true;
        }

        private static boolean isPrimitiveWrapper(Class<?> type, Object value) {
            if (type == boolean.class)
                return value instanceof Boolean;
            if (type == byte.class)
                return value instanceof Byte;
            if (type == char.class)
                return value instanceof Character;
            if (type == short.class)
                return value instanceof Short;
            if (type == int.class)
                return value instanceof Integer;
            if (type == long.class)
                return value instanceof Long;
            if (type == float.class)
                return value instanceof Float;
            if (type == double.class)
                return value instanceof Double;
            return false;
        }
    }

    private static final class UnsafeAccess {
        private final MethodHandle objectFieldOffset;
        private final MethodHandle getLongObject;
        private final MethodHandle getIntAddress;
        private final MethodHandle putLongObject;

        private UnsafeAccess(MethodHandle objectFieldOffset,
                MethodHandle getLongObject,
                MethodHandle getIntAddress,
                MethodHandle putLongObject) {
            this.objectFieldOffset = objectFieldOffset;
            this.getLongObject = getLongObject;
            this.getIntAddress = getIntAddress;
            this.putLongObject = putLongObject;
        }

        static UnsafeAccess create() throws Throwable {
            Class<?> unsafeClass = Class.forName("sun.misc.Unsafe");
            Object unsafe = acquireUnsafe(unsafeClass);
            MethodHandles.Lookup lookup = MethodHandles.lookup();

            Method objectFieldOffset = unsafeClass.getMethod(
                    "objectFieldOffset", Field.class);
            Method getLongObject = unsafeClass.getMethod(
                    "getLong", Object.class, long.class);
            Method getIntAddress = unsafeClass.getMethod("getInt", long.class);
            Method putLongObject = unsafeClass.getMethod(
                    "putLong", Object.class, long.class, long.class);

            return new UnsafeAccess(
                    lookup.unreflect(objectFieldOffset).bindTo(unsafe),
                    lookup.unreflect(getLongObject).bindTo(unsafe),
                    lookup.unreflect(getIntAddress).bindTo(unsafe),
                    lookup.unreflect(putLongObject).bindTo(unsafe));
        }

        private static Object acquireUnsafe(Class<?> unsafeClass) throws Throwable {
            try {
                Method getUnsafe = unsafeClass.getDeclaredMethod("getUnsafe");
                return getUnsafe.invoke(null);
            } catch (Throwable getUnsafeFailure) {
                for (String fieldName : new String[] { "theUnsafe", "THE_ONE" }) {
                    try {
                        Field field = unsafeClass.getDeclaredField(fieldName);
                        field.setAccessible(true);
                        Object value = field.get(null);
                        if (value != null) {
                            return value;
                        }
                    } catch (Throwable ignored) {
                    }
                }
                throw getUnsafeFailure;
            }
        }

        long objectFieldOffset(Field field) throws Throwable {
            return (long) objectFieldOffset.invokeWithArguments(field);
        }

        long getLong(Object object, long offset) throws Throwable {
            return (long) getLongObject.invokeWithArguments(object, offset);
        }

        int getInt(long address) throws Throwable {
            return (int) getIntAddress.invokeWithArguments(address);
        }

        void putLong(Object object, long offset, long value) throws Throwable {
            putLongObject.invokeWithArguments(object, offset, value);
        }
    }
}
