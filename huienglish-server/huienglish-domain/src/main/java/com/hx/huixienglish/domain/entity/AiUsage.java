package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_ai_usage")
public class AiUsage {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long providerId;
    private String modelName;
    private String requestId;
    private String usageScene;
    private Integer promptTokens;
    private Integer completionTokens;
    /** 生成内容数量（如 AI 例句条数），用于学习报表统计 */
    private Integer itemCount = 0;
    private Integer durationMs;
    private Boolean isOk;
    private String errorCode;
    private LocalDateTime createdAt;
}
