package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.math.BigDecimal;
import java.time.LocalDateTime;

@Data
@TableName("hx_quota_plan")
public class QuotaPlan {
    @TableId(type = IdType.AUTO)
    private Long id;
    private String planCode;
    private String planName;
    private Integer dailyArticleQuota;
    private Long monthlyTokenQuota;
    private Integer dailySpeechQuota;
    private Integer maxTokensPerRequest;
    private Boolean isEnabled;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
