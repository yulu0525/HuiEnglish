package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_meeting")
public class Meeting {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private String title;
    private String sourceType;
    private String status;
    private String fileName;
    private Long fileSize;
    private String contentType;
    private Long durationMs;
    private String storageProvider;
    private String ossBucket;
    private String ossEndpoint;
    private String ossKey;
    private String asrProvider;
    private String asrTaskId;
    private Integer expectedSpeakers;
    private Integer speakerCount;
    private Integer segmentCount;
    private Integer transcriptVersion;
    private String errorMessage;
    private String summaryStatus;
    private String summaryError;
    private String summaryJson;
    private LocalDateTime summarizedAt;
    private LocalDateTime transcribedAt;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
