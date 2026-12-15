import pw.dotto.netmanager.updates.ReleaseVersion;

// Run with javac -d out android/app/src/main/java/pw/dotto/netmanager/updates/ReleaseVersion.java test/ReleaseVersionTest.java
// and java -cp out ReleaseVersionTest
public class ReleaseVersionTest {
    static void check(boolean expected, String tag, String installed) {
        if (ReleaseVersion.newer(tag, installed) != expected) throw new AssertionError(tag);
    }
    public static void main(String[] args) {
        check(true, "v0.2.10", "0.2.9-foss");
        check(false, "0.2.4", "0.2.4-foss");
        check(false, "0.2.3", "0.2.4-foss");
        check(false, "0.3.0-rc.1", "0.2.4-foss");
        check(false, "bad", "0.2.4-foss");
        check(false, "0.2.5", "0.2.4-es.4-foss");
        check(true, "0.2.4-es.10", "0.2.4-es.4-foss");
        check(false, "0.2.4-es.4", "0.2.4-es.4-foss");
        System.out.println("8 version comparisons passed");
    }
}
