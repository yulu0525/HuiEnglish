package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDate;
import java.time.LocalDateTime;

@Data
@TableName("hx_daily_stat")
public class DailyStat {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private LocalDate statDate;
    private Integer newWordCount;
    private Integer reviewWordCount;
    private Integer correctWordCount;
    private Integer durationSeconds;
    private Integer wordClickCount;
    private Integer aiExampleCount;
    private Integer aiArticleCount;
    private Integer translateCount;
    private Integer tipReadCount;
    private Integer practiceCount;
    private Integer practiceCorrectCount;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
