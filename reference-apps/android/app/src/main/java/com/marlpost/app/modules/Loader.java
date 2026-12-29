package com.marlpost.app.modules;

import android.content.Context;
import dalvik.system.DexClassLoader;
import java.io.File;
import java.io.FileOutputStream;
import java.security.MessageDigest;

final class Loader {
    private Loader() { }
    static String sha256(byte[] b) throws Exception {
        StringBuilder s = new StringBuilder();
        for (byte x : MessageDigest.getInstance("SHA-256").digest(b)) s.append(String.format("%02x", x));
        return s.toString();
    }
    static File save(Context c, String name, byte[] b) throws Exception {
        File dir = new File(c.getFilesDir(), "m");
        dir.mkdirs();
        File part = new File(dir, name + ".part"), f = new File(dir, name);
        part.delete();
        try (FileOutputStream o = new FileOutputStream(part)) { o.write(b); }
        part.setReadOnly();
        if (!part.renameTo(f)) throw new IllegalStateException();
        return f;
    }
    static Object run(Context c, File f, String cls, String method) throws Exception {
        Class<?> k = new DexClassLoader(f.getPath(), null, null, c.getClassLoader()).loadClass(cls);
        return k.getMethod(method).invoke(k.getDeclaredConstructor().newInstance());
    }
}
