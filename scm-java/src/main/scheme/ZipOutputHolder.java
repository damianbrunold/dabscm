package scheme;

import java.io.ByteArrayOutputStream;
import java.io.FilterOutputStream;
import java.io.Flushable;
import java.io.IOException;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.util.HashMap;
import java.util.Map;
import java.util.zip.ZipOutputStream;

public class ZipOutputHolder {
    public ZipOutputStream zip;
    public ByteArrayOutputStream mem; // null for file-based zips
    public String path; // the archive's file, null for bytevector zips
    // the Unix modes of entries (zip-add-file-entry's mode), set on close
    private final Map<String, Integer> modes = new HashMap<>();
    // the port of the entry being written (zip-add-text-entry,
    // zip-add-binary-entry): what it buffers goes into its entry
    private Flushable current;

    public ZipOutputHolder(ZipOutputStream zip, ByteArrayOutputStream mem) {
        this.zip = zip;
        this.mem = mem;
    }

    public ZipOutputHolder(ZipOutputStream zip, String path) {
        this.zip = zip;
        this.path = path;
    }

    public void setMode(String entryName, int mode) {
        modes.put(entryName, mode);
    }

    // Finish the archive, then give the entries their Unix modes
    public void close() throws IOException {
        finishEntry();
        zip.close();
        if (modes.isEmpty()) return;
        if (mem != null) {
            byte[] bytes = mem.toByteArray();
            ZipUnixModes.apply(bytes, modes);
            mem.reset();
            mem.write(bytes);
        } else if (path != null) {
            try (RandomAccessFile f = new RandomAccessFile(SchemePaths.file(path), "rw")) {
                ZipUnixModes.apply(f, modes);
            }
        }
        modes.clear();
    }

    // Before the next entry or the end of the zip: the entry port's
    // buffered output goes into its entry (it was lost unless flushed)
    public void finishEntry() {
        if (current == null) return;
        try {
            current.flush();
        } catch (IOException e) {
            // the port is closed: closing flushed it
        }
        current = null;
    }

    public void setCurrent(Flushable port) {
        current = port;
    }

    // The stream an entry port writes to: closing the port only flushes,
    // it does not close the zip (later entries were lost)
    public OutputStream entryStream() {
        return new FilterOutputStream(zip) {
            @Override
            public void write(byte[] b, int off, int len) throws IOException {
                out.write(b, off, len);
            }

            @Override
            public void close() throws IOException {
                flush();
            }
        };
    }
}
