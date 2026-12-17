package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_scene_words")
public class SceneWords {
    @TableId(type = IdType.INPUT)
    private String sceneKey;
    /** 分组词汇 JSON：{"groups":[{"title","hint","words":[{"word","gloss","example","exampleZh"}]}]} */
    private String payloadJson;
    private Long providerId;
    private String modelName;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
