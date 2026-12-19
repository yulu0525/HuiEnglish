package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_meeting_segment")
public class MeetingSegment {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long meetingId;
    private Long userId;
    private Long speakerId;
    private Integer segmentSeq;
    private Integer beginMs;
    private Integer endMs;
    private String segmentText;
    private String manualNote;
    private Boolean textEdited;
    private String asrSpeakerKey;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
