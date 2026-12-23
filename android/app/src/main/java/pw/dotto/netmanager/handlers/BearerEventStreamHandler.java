package pw.dotto.netmanager.handlers;

import android.os.Handler;
import android.os.Looper;

import androidx.annotation.Nullable;

import io.flutter.plugin.common.EventChannel;

/**
 * NetManager's BearerEventStreamHandler forwards Shizuku bearer events to
 * the Flutter side.
 *
 * @author DottoXD
 * @version 0.2.6
 */
public class BearerEventStreamHandler implements EventChannel.StreamHandler {
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private volatile EventChannel.EventSink sink;

    @Override
    public void onListen(Object arguments, EventChannel.EventSink events) {
        sink = events;
    }

    @Override
    public void onCancel(Object arguments) {
        sink = null;
    }

    public void dispose() {
        sink = null;
    }

    public void emit(String json) {
        if (json == null) {
            return;
        }

        mainHandler.post(() -> {
            EventChannel.EventSink current = sink;

            if (current != null) {
                current.success(json);
            }
        });
    }

    public void emitError(String message) {
        mainHandler.post(() -> {
            EventChannel.EventSink current = sink;

            if (current != null) {
                current.error("SHIZUKU_BEARER_ERROR", message, null);
            }
        });
    }
}
