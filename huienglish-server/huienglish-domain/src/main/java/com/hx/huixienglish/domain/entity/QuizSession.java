package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.math.BigDecimal;
import java.time.LocalDateTime;

@Data
@TableName("hx_quiz_session")
public class QuizSession {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private String clientUuid;
    private Integer batchSize;
    private Integer questionCount;
    private Integer correctCount;
    private BigDecimal correctRate;
    private Integer masteredCount;
    private Integer fuzzyCount;
    private Integer forgotCount;
    private Integer addedNewCount;
    private Integer existedCount;
    private Integer addFailedCount;
    private LocalDateTime startedAt;
    private LocalDateTime finishedAt;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
