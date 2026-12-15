package pw.dotto.netmanager.updates;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class ReleaseVersion {
    private static final Pattern STABLE = Pattern.compile(
            "^v?([0-9]{1,9})[.]([0-9]{1,9})[.]([0-9]{1,9})(?:-es[.]([0-9]{1,9}))?(?:-foss)?$");

    private ReleaseVersion() {}

    public static boolean newer(String candidate, String installed) {
        Matcher a = STABLE.matcher(candidate);
        Matcher b = STABLE.matcher(installed);
        if (!a.matches() || !b.matches()) return false;
        if ((a.group(4) == null) != (b.group(4) == null)) return false;
        for (int i = 1; i <= 4 && a.group(i) != null; i++) {
            int diff = Integer.parseInt(a.group(i)) - Integer.parseInt(b.group(i));
            if (diff != 0) return diff > 0;
        }
        return false;
    }
}
