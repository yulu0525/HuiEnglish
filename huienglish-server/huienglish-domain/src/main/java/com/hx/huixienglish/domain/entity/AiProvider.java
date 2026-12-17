package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.math.BigDecimal;
import java.time.LocalDateTime;

@Data
@TableName("hx_ai_provider")
public class AiProvider {
    @TableId(type = IdType.AUTO)
    private Long id;
    private String providerName;
    private String providerType;
    private String baseUrl;
    private String modelName;
    private String keyCipher;
    private BigDecimal temperature;
    private Integer maxTokens;
    private Boolean isStream;
    private Boolean isEnabled;
    private Boolean isDefault;
    private LocalDateTime lastTestAt;
    private Boolean isLastTestPassed;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
