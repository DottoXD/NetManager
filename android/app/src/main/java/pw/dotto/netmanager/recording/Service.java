package pw.dotto.netmanager.recording;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Build;
import android.os.IBinder;
import android.service.notification.StatusBarNotification;

import androidx.annotation.Nullable;
import androidx.core.app.NotificationCompat;

import com.google.gson.Gson;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

import io.sentry.Sentry;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import pw.dotto.netmanager.core.Manager;
import pw.dotto.netmanager.core.mobile.SIMData;
import pw.dotto.netmanager.fetchers.Location;
import pw.dotto.netmanager.MainActivity;
import pw.dotto.netmanager.R;
import pw.dotto.netmanager.storage.StorageHandler;

/**
 * NetManager's Recording Service class is the recording component which
 * coordinates all cell coverage recording actions.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public class Service extends android.app.Service {
    private static final String USER_AGENT = "NetManager-DriveTest/Unknown";
    private static final int DEFAULT_RECORDING_INTERVAL_SECONDS = 10;

    private static Service instance = null;
    private static volatile boolean cleanupInProgress;
    private ScheduledExecutorService executorService;
    private final String recordingConsumerId = "recording-" + java.util.UUID.randomUUID();

    private Manager core;

    private final Map<Integer, RecordedData> recordedDataMap = new ConcurrentHashMap<>();
    private final Map<Integer, String> pathMap = new ConcurrentHashMap<>();
    private final Map<Integer, String> exportNameMap = new ConcurrentHashMap<>();
    private String recordingTreeUri;
    private final List<Integer> activeSimSlots = new ArrayList<>();

    private final Object recordedDataLock = new Object();
    private int selectedSim = 0;

    private ScheduledFuture<?> recordingTask;
    private volatile boolean stopping;

    private final Map<Integer, IncrementalWriter> recordingWriters = new HashMap<>();
    private final Set<Integer> failedRecordingSlots = new HashSet<>();

    private final Gson gson = new Gson();
    private int selectedId = -1;
    private boolean trackUsable = false;
    private String usabilityTestUrl = "";

    private static final int DEFAULT_FOREGROUND_ID = 1;
    public static final String NOTIFICATION_CHANNEL = "netmanager-rec";
    private static final String DEFAULT_USABILITY_TEST_URL = "https://connectivitycheck.grapheneos.network/generate_204";

    private final OkHttpClient httpClient = new OkHttpClient.Builder()
            .connectTimeout(2, TimeUnit.SECONDS)
            .readTimeout(2, TimeUnit.SECONDS)
            .writeTimeout(2, TimeUnit.SECONDS)
            .retryOnConnectionFailure(false)
            .followRedirects(false)
            .followSslRedirects(false)
            .addInterceptor(chain -> {
                Request original = chain.request();
                Request withUA = original.newBuilder()
                        .header("User-Agent", USER_AGENT)
                        .build();
                return chain.proceed(withUA);
            })
            .build();

    public static Service getInstance() {
        return instance;
    }

    public static boolean isRecordingBusy() {
        return instance != null || cleanupInProgress;
    }

    @Nullable
    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;

        if (!enterForeground()) {
            stopSelf();
            return;
        }

        try {
            core = new Manager(this, recordingConsumerId, DEFAULT_RECORDING_INTERVAL_SECONDS);
            Location.getInstance(this);
        } catch (Exception e) {
            stopSelf();
        }
    }

    private boolean enterForeground() {
        NotificationManager notificationManager = getSystemService(NotificationManager.class);

        if (notificationManager == null) {
            return false;
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel notificationChannel = notificationManager.getNotificationChannel(NOTIFICATION_CHANNEL);
            if (notificationChannel == null) {
                notificationChannel = new NotificationChannel(
                        NOTIFICATION_CHANNEL,
                        "NetManager Recording Service",
                        NotificationManager.IMPORTANCE_MIN);
                notificationChannel.enableVibration(false);
                notificationManager.createNotificationChannel(notificationChannel);
            }
        }

        int id = DEFAULT_FOREGROUND_ID;

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                for (StatusBarNotification statusBarNotification : notificationManager.getActiveNotifications()) {
                    if (NOTIFICATION_CHANNEL.equals(statusBarNotification.getNotification().getChannelId())) {
                        id = statusBarNotification.getId();
                        break;
                    }
                }
            } catch (Exception ignored) {
            }
        }

        selectedId = id;

        Notification notification = new NotificationCompat.Builder(this, NOTIFICATION_CHANNEL)
                .setContentTitle("NetManager Recording Service")
                .setContentText("Initializing...")
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setSilent(true)
                .setOngoing(true)
                .build();

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(id, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
            } else {
                startForeground(id, notification);
            }

            return true;
        } catch (SecurityException e) {
            stopSelf();
            return false;
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null || core == null) {
            stopSelf();
            return START_NOT_STICKY;
        }

        if (executorService == null || executorService.isShutdown()) {
            executorService = Executors.newSingleThreadScheduledExecutor();
        }

        if (!recordedDataMap.isEmpty()) {
            return START_NOT_STICKY;
        }

        String name = intent.getStringExtra("name");
        int intervalSeconds = intent.getIntExtra("interval", DEFAULT_RECORDING_INTERVAL_SECONDS);
        String basePath = intent.getStringExtra("path");

        if (!StorageHandler.hasWritePermission(this, basePath)) {
            stopSelf();
            return START_NOT_STICKY;
        }
        recordingTreeUri = basePath;

        int selectedSim = intent.getIntExtra("selectedSim", 0);
        boolean dualSimMode = intent.getBooleanExtra("dualSimMode", false);
        boolean trackUsable = intent.getBooleanExtra("trackUsable", false);
        String usabilityTestUrl = intent.getStringExtra("usabilityTestUrl");

        if (core != null)
            core.updateInterval(intervalSeconds);

        if (usabilityTestUrl == null)
            usabilityTestUrl = DEFAULT_USABILITY_TEST_URL;

        this.selectedSim = selectedSim;
        this.trackUsable = trackUsable;
        this.usabilityTestUrl = usabilityTestUrl;

        activeSimSlots.clear();
        activeSimSlots.add(selectedSim);
        if (dualSimMode && core != null && core.getSimCount() > 1) {
            activeSimSlots.add(selectedSim == 0 ? 1 : 0);
        }

        File recordingDirectory = new File(getFilesDir(), "recordings");
        if (!recordingDirectory.exists() && !recordingDirectory.mkdirs()) {
            stopSelf();
            return START_NOT_STICKY;
        }

        String safeName = name == null ? "Recording" : name.replace('/', '_').replace('\\', '_').trim();
        if (safeName.isEmpty() || safeName.equals(".") || safeName.equals(".."))
            safeName = "Recording";
        String sessionId = java.util.UUID.randomUUID().toString();

        pathMap.clear();
        exportNameMap.clear();
        recordedDataMap.clear();
        for (int simSlot : activeSimSlots) {
            String suffix = dualSimMode ? "_SIM" + (simSlot + 1) : "";
            String exportName = safeName + suffix + ".nmr";
            File localFile = new File(recordingDirectory, sessionId + "_" + simSlot + ".nmr");

            pathMap.put(simSlot, localFile.getAbsolutePath());
            exportNameMap.put(simSlot, exportName);
            recordedDataMap.put(simSlot, new RecordedData(core.getSimOperator(simSlot), core.getPlmn(simSlot)));
        }

        Intent closingIntent = new Intent(this, Receiver.class);
        closingIntent.setAction("CLOSE_RECORDING_NOTIFICATION");
        closingIntent.putExtra("id", selectedId);
        PendingIntent closingPendingIntent = PendingIntent.getBroadcast(this, 0, closingIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent openIntent = new Intent(this, MainActivity.class);
        PendingIntent openPendingIntent = PendingIntent.getActivity(this, 0, openIntent,
                PendingIntent.FLAG_IMMUTABLE);

        String notificationMessage = dualSimMode
                ? "You are currently recording all Dual SIM cell data (" + name + ")"
                : "You are currently recording all cell data (" + name + ")";

        Notification recordingNotification = new NotificationCompat.Builder(this, NOTIFICATION_CHANNEL)
                .setContentTitle("NetManager Recording Service")
                .setContentText(notificationMessage)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setSilent(true)
                .setOngoing(true)
                .setContentIntent(openPendingIntent)
                .addAction(R.drawable.ic_launcher_monochrome, "Close", closingPendingIntent)
                .build();

        NotificationManager notificationManager = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        if (notificationManager != null) {
            notificationManager.notify(selectedId, recordingNotification);
        }

        try {
            recordingTask = executorService.scheduleWithFixedDelay(
                    () -> {
                        try {
                            record();
                        } catch (RuntimeException e) {
                            Sentry.captureException(e);
                        }
                    },
                    0,
                    Math.max(1, intervalSeconds),
                    TimeUnit.SECONDS);
        } catch (Exception e) {
            stopSelf();
        }

        return START_NOT_STICKY;
    }

    private void record() {
        Manager recordingCore = core;

        if (stopping || recordingCore == null)
            return;

        Location locationFetcher = Location.getInstance(this);
        if (locationFetcher == null) {
            return;
        }

        android.location.Location loc = locationFetcher.getLastLocation();
        if (loc == null) {
            return;
        }

        boolean isUsable = true;
        if (trackUsable) {
            isUsable = testUsability();
        }

        if (stopping) {
            return;
        }

        for (int simSlot : activeSimSlots) {
            SIMData data = recordingCore.getSimNetworkData(simSlot);

            if (data == null) {
                continue;
            }

            Record record = new Record(isUsable, loc.getLatitude(), loc.getLongitude(), data);

            synchronized (recordedDataLock) {
                RecordedData targetData = recordedDataMap.get(simSlot);
                if (targetData != null) {
                    targetData.addRecord(record);

                    IncrementalWriter writer = recordingWriters.get(simSlot);

                    if (writer == null && !failedRecordingSlots.contains(simSlot)) {
                        try {
                            String path = pathMap.get(simSlot);

                            if (path == null) {
                                throw new IOException("No recording path.");
                            }

                            File localFile = new File(path);
                            StorageHandler.registerRecording(this, localFile, exportNameMap.get(simSlot),
                                    recordingTreeUri);
                            writer = new IncrementalWriter(localFile, targetData, gson);
                            recordingWriters.put(simSlot, writer);

                        } catch (IOException | RuntimeException e) {
                            failedRecordingSlots.add(simSlot);
                            Sentry.captureException(e);
                        }
                    }

                    if (writer != null) {
                        try {
                            writer.append(record);
                        } catch (IOException | RuntimeException e) {
                            failedRecordingSlots.add(simSlot);
                            recordingWriters.remove(simSlot);

                            Sentry.captureException(e);

                            try {
                                writer.close();
                            } catch (IOException closeError) {
                                Sentry.captureException(closeError);
                            }
                        }
                    }
                }
            }
        }
    }

    private void saveToFile(int simSlot) {
        String filePath = pathMap.get(simSlot);
        RecordedData recData = recordedDataMap.get(simSlot);
        if (filePath == null || recData == null)
            return;

        synchronized (recordedDataLock) {
            File destination = new File(filePath);
            File temporary = null;

            try {
                temporary = File.createTempFile("recording-", ".tmp", destination.getParentFile());

                try (FileOutputStream output = new FileOutputStream(temporary);
                        OutputStreamWriter writer = new OutputStreamWriter(output, StandardCharsets.UTF_8)) {
                    gson.toJson(recData, writer);
                    writer.flush();
                    output.getFD().sync();
                }

                if (!temporary.renameTo(destination))
                    throw new IOException("Could not finish local recording file");
                StorageHandler.registerRecording(this, destination, exportNameMap.get(simSlot), recordingTreeUri);
            } catch (IOException | RuntimeException e) {
                Sentry.captureException(e, scope -> scope.setExtra("feature", "Service saveToFile SIM" + simSlot));
            } finally {
                if (temporary != null)
                    temporary.delete();
            }
        }
    }

    private boolean testUsability() {
        ConnectivityManager manager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        if (manager == null)
            return false;

        Network[] networks = manager.getAllNetworks();

        for (Network network : networks) {
            NetworkCapabilities capabilities = manager.getNetworkCapabilities(network);
            if (capabilities != null && capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) {
                if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                    return ping(network);
                }
            }
        }

        return false;
    }

    private boolean ping(Network network) {
        OkHttpClient networkClient = httpClient;

        if (network != null) {
            networkClient = httpClient.newBuilder().socketFactory(network.getSocketFactory()).build();
        }

        Request request = new Request.Builder().url(usabilityTestUrl).build();

        try (Response response = networkClient.newCall(request).execute()) {
            return response.code() == 204 || response.code() == 200;
        } catch (Exception e) {
            return false;
        }
    }

    private void finishRecording() {
        Set<Integer> fallbackSlots = new HashSet<>(failedRecordingSlots);

        for (int simSlot : activeSimSlots) {
            if (!recordingWriters.containsKey(simSlot)) {
                fallbackSlots.add(simSlot);
            }
        }

        for (Map.Entry<Integer, IncrementalWriter> entry : recordingWriters.entrySet()) {
            try {
                entry.getValue().close();
            } catch (IOException e) {
                fallbackSlots.add(entry.getKey());
                Sentry.captureException(e);
            }
        }

        recordingWriters.clear();

        for (int simSlot : fallbackSlots) {
            saveToFile(simSlot);
        }

        failedRecordingSlots.clear();

        for (int simSlot : activeSimSlots) {
            String filePath = pathMap.get(simSlot);
            if (filePath == null)
                continue;

            File localFile = new File(filePath);
            if (!localFile.isFile())
                continue;

            try {
                StorageHandler.exportPendingRecording(this, localFile);
            } catch (IOException | RuntimeException e) {
                Sentry.captureException(e, scope -> scope.setExtra("feature", "Service exportRecording SIM" + simSlot));
            }
        }
    }

    public void getRecordedDataJson(
            int simSlot,
            Consumer<String> callback) {
        ScheduledExecutorService worker = executorService;

        if (stopping || worker == null || worker.isShutdown()) {
            callback.accept(null);
            return;
        }

        try {
            worker.execute(() -> {
                String json = null;

                try {
                    RecordedData data = recordedDataMap.get(simSlot);

                    if (data == null && pathMap.containsKey(simSlot)) {
                        data = new RecordedData("NetManager", "00000");
                    }

                    if (data != null) {
                        json = gson.toJson(data);
                    }
                } catch (RuntimeException e) {
                    Sentry.captureException(e);
                }

                callback.accept(json);
            });

        } catch (Exception e) {
            callback.accept(null);
        }
    }

    @Override
    public void onDestroy() {
        stopping = true;
        cleanupInProgress = true;
        instance = null;

        if (recordingTask != null) {
            recordingTask.cancel(false);
            recordingTask = null;
        }

        final Manager coreToDispose = core;
        core = null;

        Runnable cleanup = () -> {
            try {
                finishRecording();
            } finally {
                try {
                    if (coreToDispose != null)
                        coreToDispose.dispose();
                } catch (RuntimeException e) {
                    Sentry.captureException(e);
                } finally {
                    cleanupInProgress = false;
                }
            }
        };

        ExecutorService worker = executorService;

        if (worker == null || worker.isShutdown()) {
            worker = Executors.newSingleThreadExecutor();
        }

        executorService = null;

        worker.execute(cleanup);
        worker.shutdown();

        Location locationFetcher = Location.getInstance(this);

        if (locationFetcher != null) {
            locationFetcher.dispose();
        }

        stopForeground(STOP_FOREGROUND_REMOVE);
        super.onDestroy();
    }
}
