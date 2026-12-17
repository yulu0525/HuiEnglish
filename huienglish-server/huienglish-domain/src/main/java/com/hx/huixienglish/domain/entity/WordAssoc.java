package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_word_assoc")
public class WordAssoc {
    @TableId(type = IdType.INPUT)
    private String word;
    /** 四层联想词 JSON：similar / related / category / scene */
    private String payloadJson;
    private Long providerId;
    private String modelName;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
