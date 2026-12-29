package com.marlpost.app.data;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

/** Receipts, for expense apps. */
public class ReceiptProvider extends ContentProvider {
    @Override public boolean onCreate() { return true; }
    private File dir() { return new File(getContext().getFilesDir(), "receipts"); }

    @Override public Cursor query(Uri u, String[] columns, String where, String[] args, String order) {
        MatrixCursor m = new MatrixCursor(new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE});
        File[] all = dir().listFiles();
        if (all != null) for (File f : all) m.addRow(new Object[] {f.getName(), f.length()});
        return m;
    }
    @Override public ParcelFileDescriptor openFile(Uri u, String mode) throws FileNotFoundException {
        String name = u.getLastPathSegment();
        if (name == null) throw new FileNotFoundException();
        return ParcelFileDescriptor.open(new File(dir(), name), ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public String getType(Uri u) { return "text/plain"; }
    @Override public Uri insert(Uri u, ContentValues v) { return null; }
    @Override public int delete(Uri u, String w, String[] a) { return 0; }
    @Override public int update(Uri u, ContentValues v, String w, String[] a) { return 0; }
}
