package pw.dotto.netmanager.core.shizuku;

oneway interface IBearerDataListener {
    void onBearerData(String json);
    void onBearerError(String message);
}
