package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_tip_mastery")
public class TipMastery {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long tipId;
    private Integer readCount;
    private Integer drillCount;
    private Integer drillCorrectCount;
    /** 是否已掌握（微练习答对过）：1 是 0 否 */
    private Integer mastered;
    /** 最近一次微练习是否正确：1 是 0 否 */
    private Integer lastCorrect;
    private LocalDateTime lastReadAt;
    private LocalDateTime lastDrillAt;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
