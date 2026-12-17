package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_scene_catalog")
public class SceneCatalog {
    @TableId(type = IdType.INPUT)
    private String catalogKey;
    /** 场景清单 JSON：{"scenes":[{"key","nameEn","nameZh","icon","desc"}]} */
    private String payloadJson;
    private Long providerId;
    private String modelName;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
