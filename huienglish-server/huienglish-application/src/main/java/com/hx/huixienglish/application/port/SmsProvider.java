package com.hx.huixienglish.application.port;

import com.hx.huixienglish.application.support.ErrorCode;

public interface SmsProvider {

    /** 返回本次发送所用的通道标识 */
    String channel();

    /**
     * 发送验证码短信，失败抛 BusinessException(SMS_SEND_FAILED)
     */
    void sendCode(String phone, String scene, String code, ErrorCode errorOnFail);
}
