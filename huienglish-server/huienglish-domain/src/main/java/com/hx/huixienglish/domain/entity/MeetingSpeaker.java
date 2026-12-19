package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_meeting_speaker")
public class MeetingSpeaker {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long meetingId;
    private Long userId;
    private String diarizedKey;
    private String autoLabel;
    private String displayLabel;
    private Long personId;
    private String recognitionStatus;
    private Integer confidenceBp;
    private Long candidatePersonId;
    private String candidateLabel;
    private Integer candidateScoreBp;
    private String candidatesJson;
    private String featureJson;
    private String featureStatus;
    private String featureReason;
    private Long featureDurationMs;
    private Integer segmentCount;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
