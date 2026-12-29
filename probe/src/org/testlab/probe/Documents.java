package org.testlab.probe;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.OutputStream;

/** Serves one test document, only while it's being tried, and only to the app it was handed to. */
public class Documents extends ContentProvider {
    static final String AUTHORITY = "org.testlab.probe.documents";
    static volatile byte[] data;
    static volatile String name, mime;
    static volatile int opened;

    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri u) { return mime; }
    @Override public Cursor query(Uri u, String[] columns, String s, String[] a, String o) {
        String[] want = columns != null ? columns : new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        MatrixCursor c = new MatrixCursor(want);
        byte[] b = data;
        if (b == null) return c;
        Object[] row = new Object[want.length];
        for (int i = 0; i < want.length; i++) row[i] = OpenableColumns.DISPLAY_NAME.equals(want[i]) ? name : OpenableColumns.SIZE.equals(want[i]) ? (Object) b.length : null;
        c.addRow(row);
        return c;
    }
    @Override public ParcelFileDescriptor openFile(Uri u, String mode) throws FileNotFoundException {
        final byte[] b = data;
        if (b == null || !"r".equals(mode)) throw new FileNotFoundException("nothing to open");
        opened++;
        return openPipeHelper(u, mime, null, b, new PipeDataWriter<byte[]>() {
            @Override public void writeDataToPipe(ParcelFileDescriptor out, Uri u, String m, android.os.Bundle o, byte[] x) {
                try (OutputStream s = new ParcelFileDescriptor.AutoCloseOutputStream(out)) { s.write(x); } catch (IOException ignored) { }   // the reader may stop early
            }
        });
    }
    @Override public Uri insert(Uri u, ContentValues v) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri u, String s, String[] a) { throw new UnsupportedOperationException(); }
}
