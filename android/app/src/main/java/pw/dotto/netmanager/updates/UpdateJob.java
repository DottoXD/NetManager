package pw.dotto.netmanager.updates;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.PersistableBundle;
import java.util.Map;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

public final class UpdateJob extends JobService {
    private static final int ID = 742319;
    private static final String CHANNEL = "updates";
    private Future<?> running;

    public static boolean configure(Context context, boolean enabled, String label) {
        if (!Updates.supports(context)) return false;
        JobScheduler jobs = context.getSystemService(JobScheduler.class);
        if (!enabled) {
            jobs.cancel(ID);
            context.getSystemService(NotificationManager.class).cancel(ID);
            return true;
        }
        PersistableBundle extras = new PersistableBundle();
        extras.putString("label", label);
        JobInfo job = new JobInfo.Builder(ID, new ComponentName(context, UpdateJob.class))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(TimeUnit.DAYS.toMillis(1))
                .setPersisted(true).setExtras(extras).build();
        return jobs.schedule(job) == JobScheduler.RESULT_SUCCESS;
    }

    @Override public boolean onStartJob(JobParameters params) {
        running = Updates.WORKER.submit(() -> {
            try {
                Map<String,Object> release = Updates.latest(this);
                NotificationManager manager = getSystemService(NotificationManager.class);
                if (Boolean.TRUE.equals(release.get("newer")) && manager.areNotificationsEnabled()
                        && !Thread.currentThread().isInterrupted() &&
                        getSystemService(JobScheduler.class).getPendingJob(ID) != null) {
                    String title = params.getExtras().getString("label", "NetManager");
                    Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
                    PendingIntent open = PendingIntent.getActivity(this, ID, launch, PendingIntent.FLAG_IMMUTABLE);
                    Notification.Builder builder;
                    if (Build.VERSION.SDK_INT >= 26) {
                        manager.createNotificationChannel(new NotificationChannel(CHANNEL, title,
                                NotificationManager.IMPORTANCE_DEFAULT));
                        builder = new Notification.Builder(this, CHANNEL);
                    } else {
                        builder = new Notification.Builder(this);
                    }
                    manager.notify(ID, builder.setSmallIcon(android.R.drawable.stat_sys_download_done)
                            .setContentTitle(title).setContentText("NetManager " + release.get("tag"))
                            .setAutoCancel(true).setContentIntent(open).build());
                }
            } catch (Exception ignored) {
                // A failed check must never trigger a download or an update alert.
            } finally {
                jobFinished(params, false);
            }
        });
        return true;
    }

    @Override public boolean onStopJob(JobParameters params) {
        if (running != null) running.cancel(true);
        return false;
    }
}
