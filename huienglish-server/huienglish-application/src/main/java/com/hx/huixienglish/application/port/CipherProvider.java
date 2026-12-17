package com.hx.huixienglish.application.port;

public interface CipherProvider {

    String encrypt(String plainText);

    String decrypt(String cipherText);
}
