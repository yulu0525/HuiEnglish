package com.hx.huixienglish.infra.storage;

import com.aliyun.oss.ClientBuilderConfiguration;
import com.aliyun.oss.OSS;
import com.aliyun.oss.OSSClientBuilder;
import com.aliyun.oss.model.GeneratePresignedUrlRequest;
import com.aliyun.oss.model.ObjectMetadata;
import com.aliyun.oss.model.PutObjectRequest;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.MeetingObjectStorage;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import java.io.ByteArrayInputStream;
import java.io.InputStream;
import java.net.URL;
import java.util.Date;

/**
 * 阿里云 OSS 存储实现（默认）：通过内网 Endpoint 上传会议音频，通过公网 Endpoint 生成预签名 URL。
 * 对象保持私有读，不暴露公共读权限；临时访问一律使用带有效期的签名地址。
 */
@Slf4j
@Component
@RequiredArgsConstructor
@ConditionalOnProperty(prefix = "app.meeting", name = "storage-provider", havingValue = "oss", matchIfMissing = true)
public class AliyunOssMeetingObjectStorage implements MeetingObjectStorage {

    private final AppProperties properties;

    private volatile OSS uploadClient;
    private volatile OSS presignClient;

    @Override
    public String provider() {
        return "oss";
    }

    @Override
    public boolean isConfigured() {
        AppProperties.Oss oss = properties.getOss();
        return notBlank(oss.getAccessKeyId()) && notBlank(oss.getAccessKeySecret())
                && notBlank(oss.getBucket()) && notBlank(oss.getEndpoint());
    }

    @Override
    public String configurationHint() {
        if (!notBlank(properties.getOss().getAccessKeyId()) || !notBlank(properties.getOss().getAccessKeySecret())) {
            return "尚未配置阿里云 OSS 凭据：请在服务端设置 ALIYUN_OSS_ACCESS_KEY_ID 与 ALIYUN_OSS_ACCESS_KEY_SECRET";
        }
        return "阿里云 OSS 配置不完整：请检查 ALIYUN_OSS_BUCKET / ALIYUN_OSS_ENDPOINT";
    }

    @Override
    public StoredObject store(String objectKey, String originalFileName, String contentType, byte[] data) {
        ensureConfigured();
        AppProperties.Oss oss = properties.getOss();
        String bucket = oss.getBucket();
        OSS client = uploadClient();
        try {
            ObjectMetadata metadata = new ObjectMetadata();
            metadata.setContentLength(data.length);
            metadata.setContentType(notBlank(contentType) ? contentType : "application/octet-stream");
            metadata.setContentDisposition("attachment");
            metadata.addUserMetadata("original-filename", safeHeaderValue(originalFileName));
            PutObjectRequest request = new PutObjectRequest(bucket, objectKey, new ByteArrayInputStream(data), metadata);
            client.putObject(request);
            log.info("meeting audio uploaded to oss bucket={} key={} size={}", bucket, objectKey, data.length);
            return new StoredObject(provider(), bucket, normalizeEndpoint(oss.getEndpoint(), bucket), objectKey);
        } catch (Exception e) {
            throw new IllegalStateException("上传会议音频到 OSS 失败：" + friendlyMessage(e), e);
        }
    }

    @Override
    public byte[] load(String bucket, String endpoint, String objectKey) {
        ensureConfigured();
        String targetBucket = notBlank(bucket) ? bucket : properties.getOss().getBucket();
        try (InputStream in = uploadClient().getObject(targetBucket, objectKey).getObjectContent()) {
            return in.readAllBytes();
        } catch (Exception e) {
            throw new IllegalStateException("从 OSS 读取会议音频失败：" + friendlyMessage(e), e);
        }
    }

    @Override
    public String presignedUrl(String bucket, String endpoint, String objectKey, int expiresSeconds) {
        if (!isConfigured() || !notBlank(objectKey)) {
            return "";
        }
        String targetBucket = notBlank(bucket) ? bucket : properties.getOss().getBucket();
        int ttl = expiresSeconds > 0 ? expiresSeconds : Math.max(60, properties.getOss().getPresignMinutes() * 60);
        try {
            Date expiration = new Date(System.currentTimeMillis() + ttl * 1000L);
            GeneratePresignedUrlRequest request = new GeneratePresignedUrlRequest(targetBucket, objectKey);
            request.setMethod(com.aliyun.oss.HttpMethod.GET);
            request.setExpiration(expiration);
            URL url = presignClient().generatePresignedUrl(request);
            return url == null ? "" : url.toString();
        } catch (Exception e) {
            log.warn("generate oss presigned url failed key={} error={}", objectKey, e.getMessage());
            return "";
        }
    }

    @Override
    public void deleteQuietly(String bucket, String endpoint, String objectKey) {
        if (!isConfigured() || !notBlank(objectKey)) {
            return;
        }
        String targetBucket = notBlank(bucket) ? bucket : properties.getOss().getBucket();
        try {
            uploadClient().deleteObject(targetBucket, objectKey);
            log.info("meeting audio removed from oss bucket={} key={}", targetBucket, objectKey);
        } catch (Exception e) {
            log.warn("delete oss object failed key={} error={}", objectKey, e.getMessage());
        }
    }

    private void ensureConfigured() {
        if (!isConfigured()) {
            throw new IllegalStateException(configurationHint());
        }
    }

    private OSS uploadClient() {
        OSS local = uploadClient;
        if (local == null) {
            synchronized (this) {
                local = uploadClient;
                if (local == null) {
                    AppProperties.Oss oss = properties.getOss();
                    String bucket = oss.getBucket();
                    String endpoint = normalizeEndpoint(oss.getEndpoint(), bucket);
                    local = buildClient(endpoint);
                    uploadClient = local;
                    log.info("oss upload client ready endpoint={} bucket={}", endpoint, bucket);
                }
            }
        }
        return local;
    }

    private OSS presignClient() {
        OSS local = presignClient;
        if (local == null) {
            synchronized (this) {
                local = presignClient;
                if (local == null) {
                    AppProperties.Oss oss = properties.getOss();
                    String bucket = oss.getBucket();
                    String publicEndpoint = notBlank(oss.getPublicEndpoint())
                            ? normalizeEndpoint(oss.getPublicEndpoint(), bucket)
                            : normalizeEndpoint(oss.getEndpoint(), bucket).replace("-internal.", ".");
                    local = buildClient(publicEndpoint);
                    presignClient = local;
                }
            }
        }
        return local;
    }

    private OSS buildClient(String endpoint) {
        AppProperties.Oss oss = properties.getOss();
        ClientBuilderConfiguration configuration = new ClientBuilderConfiguration();
        configuration.setConnectionTimeout(oss.getConnectionTimeoutMs());
        configuration.setSocketTimeout(oss.getSocketTimeoutMs());
        configuration.setMaxConnections(32);
        configuration.setMaxErrorRetry(2);
        OSS client;
        if (notBlank(oss.getSecurityToken())) {
            client = new OSSClientBuilder().build(endpoint, oss.getAccessKeyId(), oss.getAccessKeySecret(),
                    oss.getSecurityToken(), configuration);
        } else {
            client = new OSSClientBuilder().build(endpoint, oss.getAccessKeyId(), oss.getAccessKeySecret(), configuration);
        }
        return client;
    }

    /** 兼容传入 "bucket.oss-cn-xxx.aliyuncs.com" 或带 https:// 的写法，SDK 需要纯 Endpoint */
    static String normalizeEndpoint(String raw, String bucket) {
        String endpoint = raw == null ? "" : raw.trim();
        if (endpoint.startsWith("https://")) {
            endpoint = endpoint.substring("https://".length());
        } else if (endpoint.startsWith("http://")) {
            endpoint = endpoint.substring("http://".length());
        }
        while (endpoint.endsWith("/")) {
            endpoint = endpoint.substring(0, endpoint.length() - 1);
        }
        if (notBlank(bucket) && endpoint.startsWith(bucket + ".")) {
            endpoint = endpoint.substring(bucket.length() + 1);
        }
        return endpoint;
    }

    private static String safeHeaderValue(String value) {
        if (value == null) {
            return "audio";
        }
        String cleaned = value.replaceAll("[\\r\\n]", " ").trim();
        return cleaned.length() > 120 ? cleaned.substring(cleaned.length() - 120) : cleaned;
    }

    private static String friendlyMessage(Throwable e) {
        String message = e.getMessage();
        if (message == null || message.isBlank()) {
            return e.getClass().getSimpleName();
        }
        message = message.replaceAll("\\s+", " ").trim();
        return message.length() > 240 ? message.substring(0, 240) : message;
    }

    private static boolean notBlank(String value) {
        return value != null && !value.trim().isEmpty();
    }
}
