package com.hx.huixienglish.application.port;

/**
 * 会议音频对象存储端口：默认实现为阿里云 OSS（huixi-app，张北内网 Endpoint）；
 * 本地无凭据调试可切换为本地文件存储。
 */
public interface MeetingObjectStorage {

    /** 当前生效的存储标识：oss / local */
    String provider();

    /** 是否已具备可用配置（OSS 需要 AccessKey 与 bucket / endpoint） */
    boolean isConfigured();

    /** 未配置时给用户/运维的提示 */
    String configurationHint();

    /**
     * 上传音频对象。
     *
     * @param objectKey 预先计算好的对象 Key（如 huienglish/meetings/1/20261219/xxx.wav）
     */
    StoredObject store(String objectKey, String originalFileName, String contentType, byte[] data);

    /** 读取对象内容（用于提取说话人声学特征） */
    byte[] load(String bucket, String endpoint, String objectKey);

    /** 生成临时可访问的预签名 URL（供转写服务拉取与客户端播放） */
    String presignedUrl(String bucket, String endpoint, String objectKey, int expiresSeconds);

    /** 删除对象，失败不抛异常 */
    void deleteQuietly(String bucket, String endpoint, String objectKey);

    record StoredObject(String provider, String bucket, String endpoint, String key) {
    }
}
