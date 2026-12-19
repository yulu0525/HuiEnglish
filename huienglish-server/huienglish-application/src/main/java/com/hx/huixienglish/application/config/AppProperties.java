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
    private Oss oss = new Oss();
    private Meeting meeting = new Meeting();

    @Data
    public static class Jwt {
        private String privateKeyPath = "";
        private String publicKeyPath = "";
        private int accessTokenMinutes = 30;
        /** 刷新令牌有效期（天）：默认 10 年，每次刷新自动滑动续期，实现长期/永久登录 */
        private int refreshTokenDays = 3650;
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

    /** 阿里云 OSS：会议音频上传（默认内网 Endpoint，仅同地域 ECS 可访问） */
    @Data
    public static class Oss {
        private String endpoint = "oss-cn-zhangjiakou-internal.aliyuncs.com";
        private String publicEndpoint = "oss-cn-zhangjiakou.aliyuncs.com";
        private String bucket = "huixi-app";
        private String accessKeyId = "";
        private String accessKeySecret = "";
        private String securityToken = "";
        private String keyPrefix = "huienglish/meetings";
        private int presignMinutes = 60;
        private int connectionTimeoutMs = 10000;
        private int socketTimeoutMs = 60000;
    }

    /** 会议录音转写：存储方式、ASR 提供方、声学特征匹配阈值 */
    @Data
    public static class Meeting {
        /** oss（默认，阿里云 OSS）| local（仅本地/测试使用） */
        private String storageProvider = "oss";
        private String localDir = "./data/meetings";
        /** dashscope（默认，百炼 Paraformer 录音文件识别）| none */
        private String asrProvider = "dashscope";
        private long maxAudioBytes = 200L * 1024 * 1024;
        private int workerCoreSize = 2;
        private int workerMaxSize = 4;
        private int workerQueueCapacity = 30;
        private DashScope dashscope = new DashScope();
        private SpeakerMatch speakerMatch = new SpeakerMatch();

        @Data
        public static class DashScope {
            private String apiKey = "";
            private String baseUrl = "https://dashscope.aliyuncs.com/api/v1";
            private String model = "paraformer-v2";
            private long pollIntervalMs = 2000;
            private int timeoutSeconds = 1800;
            private int connectTimeoutSeconds = 10;
            private int requestTimeoutSeconds = 60;
        }

        @Data
        public static class SpeakerMatch {
            /** 自动确认阈值（余弦相似度），达到且领先第二名 margin 时才自动关联姓名 */
            private double autoThreshold = 0.93;
            /** 进入待确认候选的阈值 */
            private double pendingThreshold = 0.88;
            /** 自动确认时相对第二候选的最小领先优势 */
            private double margin = 0.035;
            /** 单个说话人至少需要的有效语音时长（毫秒） */
            private int minSpeechMs = 900;
            /** 匹配时最多使用的每人特征样本数（取最新） */
            private int maxSamplesPerPerson = 12;
        }
    }
}
