package com.marlpost.app.data;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.spec.ECGenParameterSpec;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Keys that stay in this phone's own key store. */
public final class DeviceKey {
    private DeviceKey() { }
    private static final String S = "AndroidKeyStore", SIGN = "mp.sign", SEAL = "mp.seal";

    private static KeyStore store() throws Exception { KeyStore k = KeyStore.getInstance(S); k.load(null); return k; }
    public static synchronized String publicKey() throws Exception {
        if (!store().containsAlias(SIGN)) {
            KeyPairGenerator g = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, S);
            g.initialize(new KeyGenParameterSpec.Builder(SIGN, KeyProperties.PURPOSE_SIGN).setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1")).setDigests(KeyProperties.DIGEST_SHA256).build());
            g.generateKeyPair();
        }
        return Base64.encodeToString(store().getCertificate(SIGN).getPublicKey().getEncoded(), Base64.NO_WRAP);
    }
    public static String sign(byte[] b) throws Exception {
        Signature s = Signature.getInstance("SHA256withECDSA");
        s.initSign((PrivateKey) store().getKey(SIGN, null));
        s.update(b);
        return Base64.encodeToString(s.sign(), Base64.NO_WRAP);
    }
    private static synchronized SecretKey seal() throws Exception {
        if (!store().containsAlias(SEAL)) {
            KeyGenerator g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, S);
            g.init(new KeyGenParameterSpec.Builder(SEAL, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build());
            g.generateKey();
        }
        return (SecretKey) store().getKey(SEAL, null);
    }
    static String seal(String s) throws Exception {
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.ENCRYPT_MODE, seal());
        return Base64.encodeToString(c.getIV(), Base64.NO_WRAP) + "." + Base64.encodeToString(c.doFinal(s.getBytes(StandardCharsets.UTF_8)), Base64.NO_WRAP);
    }
    static String unseal(String s) {
        if (s == null) return null;
        try {
            String[] p = s.split("\\.");
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, seal(), new GCMParameterSpec(128, Base64.decode(p[0], Base64.NO_WRAP)));
            return new String(c.doFinal(Base64.decode(p[1], Base64.NO_WRAP)), StandardCharsets.UTF_8);
        } catch (Exception e) { return null; }
    }
}
