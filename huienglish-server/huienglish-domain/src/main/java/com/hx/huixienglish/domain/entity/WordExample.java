package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_word_examples")
public class WordExample {
    @TableId(type = IdType.INPUT)
    private String word;
    /** 例句 JSON：{"examples":[{"en":"...","zh":"...","scene":"..."}]} */
    private String payloadJson;
    private Long providerId;
    private String modelName;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
