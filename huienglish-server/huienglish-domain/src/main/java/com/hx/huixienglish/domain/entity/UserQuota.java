package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDate;
import java.time.LocalDateTime;

@Data
@TableName("hx_user_quota")
public class UserQuota {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private String planCode;
    private Long monthlyTokenQuota;
    private Long monthlyTokenUsed;
    private String quotaMonth;
    private Integer dailyArticleQuota;
    private Integer dailyArticleUsed;
    private Integer dailySpeechQuota;
    private Integer dailySpeechUsed;
    private LocalDate quotaDate;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
