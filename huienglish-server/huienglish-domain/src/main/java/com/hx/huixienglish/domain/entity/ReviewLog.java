package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_review_log")
public class ReviewLog {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long wordId;
    private String clientUuid;
    private Integer reviewGrade;
    private String reviewMode;
    private Integer durationMs;
    private LocalDateTime reviewedAt;
    private LocalDateTime createdAt;
}
