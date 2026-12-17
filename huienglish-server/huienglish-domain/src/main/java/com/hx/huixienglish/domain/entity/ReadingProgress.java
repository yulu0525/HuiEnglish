package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.math.BigDecimal;
import java.time.LocalDateTime;

@Data
@TableName("hx_reading_progress")
public class ReadingProgress {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long articleId;
    private Integer paragraphIndex;
    private BigDecimal percent;
    private LocalDateTime finishedAt;
    private Long rev;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
