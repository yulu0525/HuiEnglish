package com.hx.huixienglish.infra.crypto;

import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.CipherProvider;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;

/**
 * AES-256-GCM 加解密，用于 hx_ai_provider.key_cipher。
 * 密文格式：Base64( 12 字节 IV || ciphertext || 16 字节 tag )
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class AesGcmCipherProvider implements CipherProvider {

    private static final int IV_LENGTH = 12;
    private static final int TAG_BITS = 128;
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String DEV_FALLBACK_SECRET = "huienglish-dev-only-secret-change-me";

    private final AppProperties properties;

    @Override
    public String encrypt(String plainText) {
        try {
            byte[] iv = new byte[IV_LENGTH];
            RANDOM.nextBytes(iv);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, key(), new GCMParameterSpec(TAG_BITS, iv));
            byte[] encrypted = cipher.doFinal(plainText.getBytes(StandardCharsets.UTF_8));
            byte[] out = new byte[iv.length + encrypted.length];
            System.arraycopy(iv, 0, out, 0, iv.length);
            System.arraycopy(encrypted, 0, out, iv.length, encrypted.length);
            return Base64.getEncoder().encodeToString(out);
        } catch (Exception e) {
            throw new IllegalStateException("encrypt failed", e);
        }
    }

    @Override
    public String decrypt(String cipherText) {
        try {
            byte[] data = Base64.getDecoder().decode(cipherText);
            byte[] iv = new byte[IV_LENGTH];
            System.arraycopy(data, 0, iv, 0, IV_LENGTH);
            byte[] encrypted = new byte[data.length - IV_LENGTH];
            System.arraycopy(data, IV_LENGTH, encrypted, 0, encrypted.length);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(TAG_BITS, iv));
            return new String(cipher.doFinal(encrypted), StandardCharsets.UTF_8);
        } catch (Exception e) {
            throw new IllegalStateException("decrypt failed", e);
        }
    }

    private SecretKeySpec key() throws Exception {
        String secret = properties.getCrypto().getSecret();
        byte[] raw;
        if (secret == null || secret.isBlank()) {
            log.warn("app.crypto.secret 未配置，使用开发默认密钥，生产环境必须通过环境变量配置 32 字节 Base64 密钥");
            raw = MessageDigest.getInstance("SHA-256").digest(DEV_FALLBACK_SECRET.getBytes(StandardCharsets.UTF_8));
        } else {
            raw = Base64.getDecoder().decode(secret);
            if (raw.length != 32) {
                throw new IllegalStateException("app.crypto.secret 必须是 32 字节的 Base64 字符串");
            }
        }
        return new SecretKeySpec(raw, "AES");
    }
}
