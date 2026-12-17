package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.math.BigDecimal;
import java.time.LocalDateTime;

@Data
@TableName("hx_speech_score")
public class SpeechScore {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long wordId;
    private BigDecimal accuracyScore;
    private BigDecimal fluencyScore;
    private BigDecimal completenessScore;
    private BigDecimal overallScore;
    private String audioUrl;
    private LocalDateTime createdAt;
}
