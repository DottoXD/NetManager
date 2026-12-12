package pw.dotto.netmanager.storage;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;

import androidx.annotation.NonNull;

import com.google.gson.Gson;
import com.google.gson.JsonParseException;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import pw.dotto.netmanager.MainActivity;

/**
 * NetManager's StorageHandler class is an essential component in NetManager
 * that handles all storage related actions.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public class StorageHandler implements MethodChannel.MethodCallHandler {
    private static final int PICK_FILE_REQUEST = 1;
    private static final int PICK_DIRECTORY_REQUEST = 2;
    private static final int SAVE_FILE_REQUEST = 3;

    private static final String EXPORT_PREFERENCES = "pending_recording_exports";
    private static final Object EXPORT_LOCK = new Object();

    private final MainActivity activity;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final ExecutorService executorService = Executors.newSingleThreadExecutor();

    private MethodChannel.Result pendingResult;
    private String pendingAction;
    private List<String> pendingExtensions;
    private String pendingSourcePath;

    private static final Gson GSON = new Gson();

    private static final class PendingRecordingExport {
        String name;
        String treeUri;

        PendingRecordingExport() {
        }

        PendingRecordingExport(String name, String treeUri) {
            this.name = name;
            this.treeUri = treeUri;
        }
    }

    public StorageHandler(MainActivity activity) {
        this.activity = activity;
        executorService.execute(() -> deleteExpiredCacheFiles(activity));
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "pickFile": {
                List<String> extensions = call.argument("extensions");
                if (!initRequest(result, "pickFile"))
                    return;
                pendingExtensions = extensions;

                Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType("*/*");
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                launchPicker(intent, PICK_FILE_REQUEST);
                break;
            }
            case "pickDirectory": {
                if (!initRequest(result, "pickDirectory"))
                    return;

                Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                        | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
                launchPicker(intent, PICK_DIRECTORY_REQUEST);
                break;
            }
            case "saveFile": {
                String name = call.argument("name");
                String sourcePath = call.argument("path");
                String mimeType = call.argument("mimeType");
                if (name == null || sourcePath == null || mimeType == null) {
                    result.error("STORAGE_PARAMS", "Missing save file arguments.", null);
                    return;
                }
                if (!initRequest(result, "saveFile"))
                    return;
                pendingSourcePath = sourcePath;

                Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType(mimeType);
                intent.putExtra(Intent.EXTRA_TITLE, name);
                intent.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
                launchPicker(intent, SAVE_FILE_REQUEST);
                break;
            }
            case "deleteCachedFile": {
                String path = call.argument("path");
                try {
                    if (path == null || !deleteCachedFile(path))
                        throw new IOException("Invalid or missing temporary file.");
                    result.success(null);
                } catch (IOException e) {
                    result.error("STORAGE_CLEANUP", e.getMessage(), null);
                }
                break;
            }
            case "getPendingRecordingCount":
                executorService.execute(() -> {
                    int count = getPendingRecordingCount(activity);
                    mainHandler.post(() -> result.success(count));
                });
                break;
            case "retryPendingRecordings":
                String replacementTreeUri = call.argument("directoryUri");
                if (pw.dotto.netmanager.recording.Service.isRecordingBusy()) {
                    result.error("RECORDING_ACTIVE", "Stop the drive test before exporting recordings.", null);
                    return;
                }
                executorService.execute(() -> {
                    try {
                        int exported = retryPendingRecordings(activity, replacementTreeUri);
                        Map<String, Integer> response = new HashMap<>();
                        response.put("exported", exported);
                        response.put("pending", getPendingRecordingCount(activity));
                        mainHandler.post(() -> result.success(response));
                    } catch (Exception e) {
                        mainHandler.post(() -> result.error("STORAGE_EXPORT", e.getMessage(), null));
                    }
                });
                break;
            default:
                result.notImplemented();
                break;
        }
    }

    private boolean initRequest(MethodChannel.Result result, String action) {
        if (pendingResult != null) {
            result.error("STORAGE_BUSY", "Another document picker is already open.", null);
            return false;
        }

        pendingResult = result;
        pendingAction = action;

        return true;
    }

    private void launchPicker(Intent intent, int requestCode) {
        try {
            activity.startActivityForResult(intent, requestCode);
        } catch (RuntimeException e) {
            MethodChannel.Result result = pendingResult;

            clearRequest();
            if (result != null)
                result.error("STORAGE_PICKER", e.getMessage(), null);
        }
    }

    public boolean onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != PICK_FILE_REQUEST && requestCode != PICK_DIRECTORY_REQUEST
                && requestCode != SAVE_FILE_REQUEST)
            return false;

        MethodChannel.Result result = pendingResult;
        String action = pendingAction;
        List<String> extensions = pendingExtensions;
        String sourcePath = pendingSourcePath;
        clearRequest();

        if (result == null)
            return true;
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            result.success(null);
            return true;
        }

        Uri uri = data.getData();
        if ("pickDirectory".equals(action)) {
            try {
                int grantedFlags = data.getFlags();

                if ((grantedFlags & Intent.FLAG_GRANT_WRITE_URI_PERMISSION) == 0)
                    throw new SecurityException("The selected directory is not writable.");

                ContentResolver resolver = activity.getContentResolver();

                if ((grantedFlags & Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0) {
                    resolver.takePersistableUriPermission(uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
                } else {
                    resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
                }

                String name = DocumentsContract.getTreeDocumentId(uri);
                Map<String, String> selected = new HashMap<>();
                selected.put("uri", uri.toString());
                selected.put("name", name);
                result.success(selected);
            } catch (Exception e) {
                result.error("STORAGE_PERMISSION", e.getMessage(), null);
            }

            return true;
        }

        executorService.execute(() -> {
            try {
                if ("pickFile".equals(action)) {
                    Map<String, String> selected = copySelectedFile(activity, uri, extensions);
                    mainHandler.post(() -> result.success(selected));
                } else {
                    try {
                        copyToUri(activity, new File(sourcePath), uri);
                    } catch (IOException | RuntimeException e) {
                        try {
                            DocumentsContract.deleteDocument(activity.getContentResolver(), uri);
                        } catch (Exception ignored) {
                        }

                        throw e;
                    }

                    mainHandler.post(() -> result.success(uri.toString()));
                }
            } catch (Exception e) {
                mainHandler.post(() -> result.error("STORAGE_IO", e.getMessage(), null));
            }
        });
        return true;
    }

    private void clearRequest() {
        pendingResult = null;
        pendingAction = null;
        pendingExtensions = null;
        pendingSourcePath = null;
    }

    public void dispose() {
        if (pendingResult != null) {
            pendingResult.error("STORAGE_CLOSED", "The document picker was closed.", null);
            clearRequest();
        }

        executorService.shutdown();
    }

    private static Map<String, String> copySelectedFile(Context context, Uri uri, List<String> extensions)
            throws IOException {
        String name = getDisplayName(context, uri);

        if (extensions != null && !extensions.isEmpty()) {
            String lowercase = name.toLowerCase(Locale.ROOT);
            boolean accepted = false;

            for (String extension : extensions) {
                if (lowercase.endsWith("." + extension.toLowerCase(Locale.ROOT))) {
                    accepted = true;
                    break;
                }
            }

            if (!accepted)
                throw new IOException("Unsupported file type: " + name + ".");
        }

        File directory = new File(context.getCacheDir(), "saf-imports");
        if (!directory.exists() && !directory.mkdirs())
            throw new IOException("Could not create temporary import directory.");

        File file = new File(directory, UUID.randomUUID().toString());
        try (InputStream input = context.getContentResolver().openInputStream(uri)) {
            if (input == null)
                throw new IOException("The selected document could not be opened.");

            try (OutputStream output = new FileOutputStream(file)) {
                copy(input, output);
            }
        } catch (IOException | RuntimeException e) {
            file.delete();
            throw e;
        }

        Map<String, String> selected = new HashMap<>();
        selected.put("name", name);
        selected.put("path", file.getAbsolutePath());
        return selected;
    }

    private static void deleteExpiredCacheFiles(Context context) {
        File directory = new File(context.getCacheDir(), "saf-imports");
        File[] files = directory.listFiles();
        if (files == null)
            return;

        long cutoff = System.currentTimeMillis() - TimeUnit.DAYS.toMillis(2);
        for (File file : files) {
            if (file.isFile() && file.lastModified() < cutoff)
                file.delete();
        }
    }

    private static String getDisplayName(Context context, Uri uri) throws IOException {
        try (Cursor cursor = context.getContentResolver().query(uri, new String[] { OpenableColumns.DISPLAY_NAME },
                null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                String name = cursor.getString(0);
                if (name != null && !name.isEmpty())
                    return name;
            }
        }

        throw new IOException("The selected document has no name.");
    }

    private boolean deleteCachedFile(String path) throws IOException {
        File directory = new File(activity.getCacheDir(), "saf-imports").getCanonicalFile();
        File file = new File(path).getCanonicalFile();
        return directory.equals(file.getParentFile()) && (!file.exists() || file.delete());
    }

    private static void copy(InputStream input, OutputStream output) throws IOException {
        byte[] buffer = new byte[65536];
        int count;

        while ((count = input.read(buffer)) != -1) {
            output.write(buffer, 0, count);
        }
    }

    private static void copyToUri(Context context, File source, Uri uri) throws IOException {
        if (!source.isFile())
            throw new IOException("Missing file: " + source.getName() + ".");

        try (InputStream input = new FileInputStream(source);
                OutputStream output = context.getContentResolver().openOutputStream(uri, "wt")) {
            if (output == null)
                throw new IOException("Cannot write to selected document.");
            copy(input, output);
            output.flush();
        }
    }

    public static boolean hasWritePermission(Context context, String treeUri) {
        if (treeUri == null || treeUri.isEmpty())
            return false;

        for (UriPermission permission : context.getContentResolver().getPersistedUriPermissions()) {
            if (permission.isWritePermission() && permission.getUri().toString().equals(treeUri))
                return true;
        }

        return false;
    }

    public static void registerRecording(Context context, File file, String name,
            String treeUri) throws IOException {
        synchronized (EXPORT_LOCK) {
            if (name == null || name.isEmpty() || treeUri == null || treeUri.isEmpty())
                throw new IOException("Missing recording export metadata.");

            PendingRecordingExport entry = new PendingRecordingExport(name, treeUri);

            boolean saved = context.getSharedPreferences(EXPORT_PREFERENCES, Context.MODE_PRIVATE)
                    .edit()
                    .putString(file.getName(), GSON.toJson(entry))
                    .commit();

            if (!saved)
                throw new IOException("Cannot save pending recording export.");
        }
    }

    public static int getPendingRecordingCount(Context context) {
        synchronized (EXPORT_LOCK) {
            int count = 0;
            File directory = new File(context.getFilesDir(), "recordings");
            SharedPreferences preferences = context.getSharedPreferences(EXPORT_PREFERENCES, Context.MODE_PRIVATE);
            for (String name : preferences.getAll().keySet()) {
                if (new File(directory, name).isFile())
                    count++;
            }

            return count;
        }
    }

    public static int retryPendingRecordings(Context context,
            String replacementTreeUri) throws IOException {
        synchronized (EXPORT_LOCK) {
            if (replacementTreeUri != null
                    && !hasWritePermission(context, replacementTreeUri)) {
                throw new IOException("The selected recording directory is no longer writable.");
            }

            int exported = 0;
            List<String> errors = new ArrayList<>();
            File directory = new File(context.getFilesDir(), "recordings");
            SharedPreferences preferences = context.getSharedPreferences(
                    EXPORT_PREFERENCES, Context.MODE_PRIVATE);

            for (String name : preferences.getAll().keySet()) {
                File localFile = new File(directory, name);

                if (!localFile.isFile())
                    continue;

                try {
                    if (replacementTreeUri != null) {
                        PendingRecordingExport entry = parsePendingExport(preferences.getString(name, null));

                        entry.treeUri = replacementTreeUri;

                        if (!preferences.edit()
                                .putString(name, GSON.toJson(entry))
                                .commit()) {
                            throw new IOException("Could not update recording destination.");
                        }
                    }

                    exportPendingRecording(context, localFile);
                    exported++;
                } catch (IOException | SecurityException e) {
                    errors.add(localFile.getName() + ": " + e.getMessage());
                }
            }

            if (!errors.isEmpty())
                throw new IOException("Some recordings could not be exported: "
                        + errors + ".");

            return exported;
        }
    }

    public static void exportPendingRecording(Context context, File file)
            throws IOException {
        synchronized (EXPORT_LOCK) {
            SharedPreferences preferences = context.getSharedPreferences(
                    EXPORT_PREFERENCES, Context.MODE_PRIVATE);

            String stored = preferences.getString(file.getName(), null);

            if (stored == null || !file.isFile())
                throw new IOException("Recording export is not available.");

            try {
                PendingRecordingExport entry = parsePendingExport(stored);
                String treeUri = entry.treeUri;

                if (!hasWritePermission(context, treeUri))
                    throw new IOException("Permission to the recording directory was lost.");

                Uri tree = Uri.parse(treeUri);
                ContentResolver resolver = context.getContentResolver();

                Uri parent = DocumentsContract.buildDocumentUriUsingTree(
                        tree, DocumentsContract.getTreeDocumentId(tree));

                Uri document = DocumentsContract.createDocument(
                        resolver,
                        parent,
                        "application/octet-stream",
                        entry.name);

                if (document == null)
                    throw new IOException("Cannot create the recording document.");

                try {
                    copyToUri(context, file, document);
                } catch (IOException | RuntimeException e) {
                    try {
                        DocumentsContract.deleteDocument(resolver, document);
                    } catch (Exception ignored) {
                    }

                    throw e;
                }

                if (!preferences.edit().remove(file.getName()).commit())
                    throw new IOException("Cannot update pending recording exports.");

                file.delete();
            } catch (SecurityException e) {
                throw new IOException("Cannot export recording: "
                        + e.getMessage() + ".", e);
            }
        }
    }

    private static PendingRecordingExport parsePendingExport(String json) throws IOException {
        try {
            PendingRecordingExport entry = GSON.fromJson(json, PendingRecordingExport.class);

            if (entry == null || entry.name == null || entry.name.isEmpty() || entry.treeUri == null
                    || entry.treeUri.isEmpty()) {
                throw new IOException("Invalid pending recording export metadata.");
            }

            return entry;
        } catch (JsonParseException e) {
            throw new IOException("Invalid pending recording export metadata.", e);
        }
    }
}
