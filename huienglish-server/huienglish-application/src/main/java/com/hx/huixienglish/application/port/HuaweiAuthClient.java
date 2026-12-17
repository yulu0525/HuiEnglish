package com.hx.huixienglish.application.port;

public interface HuaweiAuthClient {

    HuaweiAccount exchangeCode(String authorizationCode);

    record HuaweiAccount(String openid, String unionid, String phone) {
    }
}
