package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.math.BigDecimal;
import java.time.LocalDateTime;

@Data
@TableName("hx_vocab")
public class Vocab {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long wordId;
    private String clientUuid;
    private String learnStatus;
    private BigDecimal easeFactor;
    private Integer intervalDays;
    private LocalDateTime dueAt;
    private Integer reviewCount;
    private Integer lapseCount;
    private LocalDateTime masteredAt;
    private LocalDateTime addedAt;
    private String sourceChannel;
    private String contextSentence;
    private Long sceneId;
    private String note;
    private Long rev;
    private LocalDateTime deletedAt;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
