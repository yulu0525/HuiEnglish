package com.hx.huixienglish.infra.sms;

import com.hx.huixienglish.application.port.SmsProvider;
import com.hx.huixienglish.application.support.ErrorCode;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * 本地 / CI 使用的模拟短信通道：验证码只打日志，不真正发送。
 */
@Slf4j
@Component
@ConditionalOnProperty(name = "app.sms.provider", havingValue = "mock", matchIfMissing = true)
public class MockSmsProvider implements SmsProvider {

    @Override
    public String channel() {
        return "mock";
    }

    @Override
    public void sendCode(String phone, String scene, String code, ErrorCode errorOnFail) {
        log.info("[MockSMS] phone={} scene={} code={}（mock 通道，未真实发送）", phone, scene, code);
    }
}
