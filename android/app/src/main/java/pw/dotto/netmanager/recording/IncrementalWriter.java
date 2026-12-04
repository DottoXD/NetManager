package pw.dotto.netmanager.recording;

import com.google.gson.Gson;

import java.io.Closeable;
import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;

/**
 * NetManager's IncrementalWriter class is the recording component which
 * coordinates all file-writing related operations for the drive test service,
 * incrementally writing file contents.
 *
 * @author DottoXD
 * @version 0.2.5
 */
class IncrementalWriter implements Closeable {
    private static final byte[] END = "]}".getBytes(StandardCharsets.UTF_8);

    private final RandomAccessFile file;
    private final Gson gson;

    private boolean hasRecords;

    IncrementalWriter(
            File destination,
            RecordedData data,
            Gson gson) throws IOException {

        this.gson = gson;

        File parent = destination.getParentFile();

        if (parent != null
                && !parent.exists()
                && !parent.mkdirs()) {
            throw new IOException(
                    "Cannot create directory: " + parent + ".");
        }

        file = new RandomAccessFile(destination, "rw");

        try {
            file.setLength(0);

            String header = "{\"operator\":" + gson.toJson(data.getOperator())
                    + ",\"network\":" + gson.toJson(data.getNetwork())
                    + ",\"date\":" + gson.toJson(data.getDate())
                    + ",\"records\":[";

            file.write(header.getBytes(StandardCharsets.UTF_8));
            file.write(END);

        } catch (IOException | RuntimeException e) {
            try {
                file.close();
            } catch (IOException closeError) {
                e.addSuppressed(closeError);
            }
            throw e;
        }
    }

    void append(Record record) throws IOException {
        long oldLength = file.length();

        if (oldLength < END.length) {
            throw new IOException("Invalid recording file.");
        }

        byte[] serialized = gson.toJson(record)
                .getBytes(StandardCharsets.UTF_8);

        file.seek(oldLength - END.length);

        try {
            if (hasRecords) {
                file.write(',');
            }

            file.write(serialized);
            file.write(END);
            file.setLength(file.getFilePointer());
            file.getFD().sync();
            hasRecords = true;
        } catch (IOException e) {
            try {
                file.seek(oldLength - END.length);
                file.write(END);
                file.setLength(oldLength);
            } catch (IOException restoreError) {
                e.addSuppressed(restoreError);
            }
            throw e;
        }
    }

    @Override
    public void close() throws IOException {
        file.close();
    }
}