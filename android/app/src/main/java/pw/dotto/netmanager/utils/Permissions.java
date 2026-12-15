package pw.dotto.netmanager.utils;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;

import androidx.core.app.ActivityCompat;

import java.util.ArrayList;

import rikka.shizuku.Shizuku;

/**
 * NetManager's Permissions class is a component used to check and request
 * permissions.
 *
 * @author DottoXD
 * @version 0.2.0
 */
public class Permissions {
        private static final int REQ_FOREGROUND = 1;
        private static final int REQ_BACKGROUND = 2;

        public static final int READ_PHONE_STATE = 1 << 0;
        public static final int ACCESS_FINE_LOCATION = 1 << 1;
        public static final int ACCESS_BACKGROUND_LOCATION = 1 << 2;
        public static final int POST_NOTIFICATIONS = 1 << 3;

        /**
         * Checks if the default permissions (READ_PHONE_STATE, ACCESS_FINE_LOCATION &
         * ACCESS_BACKGROUND_LOCATION) are granted or not.
         *
         * @param context A valid Context object.
         * @return Whether the permissions are granted.
         */
        public static boolean check(Context context) {
                return check(context, READ_PHONE_STATE | ACCESS_FINE_LOCATION
                                | (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ? ACCESS_BACKGROUND_LOCATION : 0));
        }

        public static boolean check(Context context, int req) {
                if ((req & READ_PHONE_STATE) != 0 && ActivityCompat.checkSelfPermission(
                                context,
                                Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) {
                        return false;
                }

                if ((req & ACCESS_FINE_LOCATION) != 0 && ActivityCompat.checkSelfPermission(
                                context,
                                Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
                        return false;
                }

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && (req & ACCESS_BACKGROUND_LOCATION) != 0
                                && ActivityCompat.checkSelfPermission(
                                                context,
                                                Manifest.permission.ACCESS_BACKGROUND_LOCATION) != PackageManager.PERMISSION_GRANTED) {
                        return false;
                }

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && (req & POST_NOTIFICATIONS) != 0
                                && ActivityCompat.checkSelfPermission(
                                                context,
                                                Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        return false;
                }

                return true;
        }

        /**
         * Requests the default permissions (READ_PHONE_STATE, ACCESS_FINE_LOCATION &
         * ACCESS_BACKGROUND_LOCATION).
         *
         * @param activity A valid & active Activity object.
         */
        public static void request(Activity activity) {
                request(activity, READ_PHONE_STATE | ACCESS_FINE_LOCATION
                                | (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ? ACCESS_BACKGROUND_LOCATION : 0));
        }

        /**
         * Requests the required permissions.
         *
         * @param activity A valid & active Activity object.
         * @param req      The BitField value representing the requested permissions.
         */
        public static void request(Activity activity, int req) {
                ArrayList<String> permissions = new ArrayList<>();

                if ((req & ACCESS_FINE_LOCATION) != 0 && !check(activity, ACCESS_FINE_LOCATION)) {
                        permissions.add(Manifest.permission.ACCESS_COARSE_LOCATION);
                        permissions.add(Manifest.permission.ACCESS_FINE_LOCATION);
                }
                if ((req & READ_PHONE_STATE) != 0 && !check(activity, READ_PHONE_STATE))
                        permissions.add(Manifest.permission.READ_PHONE_STATE);
                if ((req & POST_NOTIFICATIONS) != 0 && !check(activity, POST_NOTIFICATIONS))
                        permissions.add(Manifest.permission.POST_NOTIFICATIONS);

                if (!permissions.isEmpty()) {
                        ActivityCompat.requestPermissions(activity, permissions.toArray(new String[0]), REQ_FOREGROUND);
                        return;
                }
                if ((req & ACCESS_BACKGROUND_LOCATION) != 0 && check(activity, ACCESS_FINE_LOCATION)
                                && !check(activity, ACCESS_BACKGROUND_LOCATION)) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                openAppSettings(activity);
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                ActivityCompat.requestPermissions(activity,
                                                new String[] { Manifest.permission.ACCESS_BACKGROUND_LOCATION },
                                                REQ_BACKGROUND);
                        }
                }
        }

        public static boolean openAppSettings(Activity activity) {
                activity.startActivity(new android.content.Intent(
                                android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.fromParts("package", activity.getPackageName(), null)));
                return true;
        }

        public static boolean checkShizuku() {
                return Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED;
        }

        public static void requestShizuku(int requestCode) {
                if (Shizuku.pingBinder() && Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) {
                        Shizuku.requestPermission(requestCode);
                }
        }
}
