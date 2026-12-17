package pw.dotto.netmanager.utils;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;

import androidx.core.content.FileProvider;

import java.io.File;

/**
 * NetManager's FileManager class is a utility component which allows the user
 * to share debug logs, data images and more.
 *
 * @author DottoXD
 * @version 0.2.5
 */
public class FileManager {
        public static boolean shareFile(Activity activity, String path, String mimeType, String chooserTitle) {
                File file = new File(path);

                if (!file.isFile()) {
                        throw new IllegalArgumentException("The file does not exist: " + path + ".");
                }

                Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".fileprovider", file);

                Intent intent = new Intent(Intent.ACTION_SEND)
                                .setType(mimeType)
                                .putExtra(Intent.EXTRA_STREAM, uri)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);

                Intent chooser = Intent.createChooser(intent, chooserTitle);

                try {
                        activity.startActivity(chooser);
                        return true;
                } catch (ActivityNotFoundException e) {
                        return false;
                }
        }
}
