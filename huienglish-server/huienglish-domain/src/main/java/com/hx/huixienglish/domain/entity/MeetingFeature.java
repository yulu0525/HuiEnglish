package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_meeting_feature")
public class MeetingFeature {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long personId;
    private Long meetingId;
    private Long meetingSpeakerId;
    private Integer featureVersion;
    private Integer featureDim;
    private String vectorJson;
    private Long durationMs;
    private String quality;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
