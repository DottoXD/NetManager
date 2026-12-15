package pw.dotto.netmanager.updates;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import androidx.core.content.FileProvider;
import org.json.JSONObject;
import org.json.JSONArray;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeUnit;
import io.flutter.plugin.common.MethodChannel;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;

public final class Updates {
    static final ExecutorService WORKER = Executors.newSingleThreadExecutor();
    private static final OkHttpClient CLIENT = new OkHttpClient.Builder()
            .followSslRedirects(false).callTimeout(150, TimeUnit.SECONDS).build();
    private static final String FEED = "https://api.github.com/repos/DottoXD/NetManager/releases/latest";
    private static final String PREFIX = "https://github.com/DottoXD/NetManager/releases/download/";
    private static final String APK = "NetManager-FOSS.apk";

    private Updates() {}

    static boolean supports(Context context) {
        return context.getPackageName().equals("pw.dotto.netmanager.foss");
    }

    private static Response get(String url) throws IOException {
        Response response = CLIENT.newCall(new Request.Builder().url(url).build()).execute();
        if (!response.isSuccessful() || response.body() == null) {
            response.close();
            throw new IOException("HTTP " + response.code());
        }
        return response;
    }

    static Map<String,Object> latest(Context context) throws Exception {
        if (!supports(context)) throw new IOException();
        String installed = context.getPackageManager().getPackageInfo(context.getPackageName(), 0).versionName;
        JSONObject release;
        try (Response response = get(FEED)) {
            release = new JSONObject(response.peekBody(1024 * 1024).string());
        }
        if (release.optBoolean("prerelease") || release.optBoolean("draft")) throw new IOException();
        String tag = release.getString("tag_name");
        Map<String,Object> result = new HashMap<>();
        result.put("tag", tag);
        result.put("installed", installed);
        result.put("notes", release.optString("body", ""));
        result.put("newer", ReleaseVersion.newer(tag, installed));
        JSONArray assets = release.getJSONArray("assets");
        for (int i = 0; i < assets.length(); i++) {
            JSONObject asset = assets.getJSONObject(i);
            if (!APK.equals(asset.optString("name"))) continue;
            String url = asset.getString("browser_download_url");
            String digest = asset.optString("digest");
            if (url.equals(PREFIX + tag + "/" + APK) && digest.matches("sha256:[a-fA-F0-9]{64}")) {
                result.put("url", url);
                result.put("digest", digest.substring(7));
            }
        }
        return result;
    }

    @SuppressWarnings("deprecation")
    private static File download(Context context, String tag) throws Exception {
        Map<String,Object> data = latest(context);
        if (!Boolean.TRUE.equals(data.get("newer")) || !tag.equals(data.get("tag")) ||
                data.get("url") == null) throw new IOException();
        File file = new File(context.getCacheDir(), "netmanager-update.apk");
        MessageDigest hash = MessageDigest.getInstance("SHA-256");
        try (Response response = get((String)data.get("url"));
             InputStream in = response.body().byteStream();
             FileOutputStream out = new FileOutputStream(file)) {
            byte[] buffer = new byte[32768];
            long size = 0;
            int n;
            while ((n = in.read(buffer)) != -1) {
                size += n;
                if (size > 160L * 1024 * 1024) throw new IOException();
                hash.update(buffer, 0, n);
                out.write(buffer, 0, n);
            }
        }
        StringBuilder hex = new StringBuilder();
        for (byte b : hash.digest()) hex.append(String.format("%02x", b & 255));
        if (!hex.toString().equalsIgnoreCase((String)data.get("digest"))) throw new IOException();
        PackageManager pm = context.getPackageManager();
        PackageInfo current = pm.getPackageInfo(context.getPackageName(), PackageManager.GET_SIGNATURES);
        PackageInfo next = pm.getPackageArchiveInfo(file.getAbsolutePath(), PackageManager.GET_SIGNATURES);
        if (next == null || !current.packageName.equals(next.packageName) ||
                next.versionCode <= current.versionCode || current.signatures == null ||
                current.signatures.length == 0 || !Arrays.equals(current.signatures, next.signatures) ||
                !(tag.replaceFirst("^v", "") + "-foss").equals(next.versionName)) throw new IOException();
        return file;
    }

    public static void run(Activity activity, String tag, MethodChannel.Result result) {
        Context context = activity.getApplicationContext();
        WORKER.execute(() -> {
            try {
                if (tag == null) {
                    Map<String,Object> data = latest(context);
                    activity.runOnUiThread(() -> result.success(data));
                    return;
                }
                File file = download(context, tag);
                activity.runOnUiThread(() -> {
                    try {
                        if (activity.isFinishing() || activity.isDestroyed() || !activity.hasWindowFocus())
                            throw new IllegalStateException();
                        Intent install = new Intent(Intent.ACTION_VIEW);
                        install.setDataAndType(FileProvider.getUriForFile(activity,
                                activity.getPackageName() + ".fileprovider", file),
                                "application/vnd.android.package-archive");
                        install.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                        activity.startActivity(install);
                        result.success(null);
                    } catch (Exception e) {
                        result.error("INSTALL", "Installer unavailable", null);
                    }
                });
            } catch (Exception e) {
                activity.runOnUiThread(() -> result.error("UPDATE", "Update check or verification failed", null));
            }
        });
    }
}
