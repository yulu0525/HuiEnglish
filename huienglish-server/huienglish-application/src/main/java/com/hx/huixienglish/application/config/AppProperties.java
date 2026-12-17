package com.hx.huixienglish.application.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.stereotype.Component;

@Data
@Component
@ConfigurationProperties(prefix = "app")
public class AppProperties {

    private Jwt jwt = new Jwt();
    private Crypto crypto = new Crypto();
    private Admin admin = new Admin();
    private Sms sms = new Sms();
    private Huawei huawei = new Huawei();
    private Nls nls = new Nls();
    private Ai ai = new Ai();

    @Data
    public static class Jwt {
        private String privateKeyPath = "";
        private String publicKeyPath = "";
        private int accessTokenMinutes = 30;
        private int refreshTokenDays = 30;
    }

    @Data
    public static class Crypto {
        /** Base64 编码的 32 字节密钥，用于加密模型 API Key 与设备敏感字段 */
        private String secret = "";
    }

    @Data
    public static class Admin {
        private String token = "change-me-admin-token";
    }

    @Data
    public static class Sms {
        private String provider = "mock";
        private AliyunSms aliyun = new AliyunSms();
        private Limits limits = new Limits();

        @Data
        public static class AliyunSms {
            private String accessKeyId = "";
            private String accessKeySecret = "";
            private String signName = "";
            private String templateLogin = "";
            private String templateRegister = "";
            private String templateReset = "";
            private String endpoint = "https://dysmsapi.aliyuncs.com";
        }

        @Data
        public static class Limits {
            private int perPhonePerMinute = 1;
            private int perPhonePerDay = 10;
            private int perIpPerHour = 20;
        }
    }

    @Data
    public static class Huawei {
        private String clientId = "";
        private String clientSecret = "";
        private boolean mock = true;
        private String mockOpenid = "mock-openid-001";
        private String mockPhone = "13800000000";
        private String tokenUrl = "https://oauth-login.cloud.huawei.com/oauth2/v3/token";
        private String userInfoUrl = "https://account.cloud.huawei.com/rest.php?nsp_svc=GOpen.User.getInfo";
    }

    @Data
    public static class Nls {
        private String appKey = "";
        private String accessToken = "";
        private String expireAt = "";
        private String endpoint = "https://nls-gateway-cn-shanghai.aliyuncs.com/stream/v1/asr";
    }

    @Data
    public static class Ai {
        private int timeoutSeconds = 30;
    }
}
