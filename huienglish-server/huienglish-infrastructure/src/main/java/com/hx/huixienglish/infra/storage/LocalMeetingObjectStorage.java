package com.hx.huixienglish.infra.storage;

import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.MeetingObjectStorage;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;

/**
 * 本地文件存储：仅在 MEETING_STORAGE_PROVIDER=local 时启用，用于无 OSS 凭据的本地联调。
 * 生产默认走阿里云 OSS（AliyunOssMeetingObjectStorage）。
 */
@Slf4j
@Component
@RequiredArgsConstructor
@ConditionalOnProperty(prefix = "app.meeting", name = "storage-provider", havingValue = "local")
public class LocalMeetingObjectStorage implements MeetingObjectStorage {

    private final AppProperties properties;

    @Override
    public String provider() {
        return "local";
    }

    @Override
    public boolean isConfigured() {
        return true;
    }

    @Override
    public String configurationHint() {
        return "";
    }

    @Override
    public StoredObject store(String objectKey, String originalFileName, String contentType, byte[] data) {
        try {
            Path target = resolve(objectKey);
            Files.createDirectories(target.getParent());
            Files.write(target, data);
            log.info("[local-storage] meeting audio saved path={} size={}", target, data.length);
            return new StoredObject(provider(), "local", "local", objectKey);
        } catch (Exception e) {
            throw new IllegalStateException("保存会议音频到本地失败：" + e.getMessage(), e);
        }
    }

    @Override
    public byte[] load(String bucket, String endpoint, String objectKey) {
        try {
            return Files.readAllBytes(resolve(objectKey));
        } catch (Exception e) {
            throw new IllegalStateException("读取本地会议音频失败：" + e.getMessage(), e);
        }
    }

    @Override
    public String presignedUrl(String bucket, String endpoint, String objectKey, int expiresSeconds) {
        // 本地联调仅返回本机 file:// 路径：模拟转写服务可用，真实云端 ASR 无法拉取
        try {
            return resolve(objectKey).toUri().toString();
        } catch (Exception e) {
            return "";
        }
    }

    @Override
    public void deleteQuietly(String bucket, String endpoint, String objectKey) {
        try {
            Files.deleteIfExists(resolve(objectKey));
        } catch (Exception e) {
            log.warn("[local-storage] delete failed key={} error={}", objectKey, e.getMessage());
        }
    }

    private Path resolve(String objectKey) {
        Path root = Paths.get(properties.getMeeting().getLocalDir()).toAbsolutePath().normalize();
        Path target = root.resolve(objectKey).normalize();
        if (!target.startsWith(root)) {
            throw new IllegalArgumentException("非法的对象 Key");
        }
        return target;
    }
}
