package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_article")
public class Article {
    @TableId(type = IdType.AUTO)
    private Long id;
    /** 所属用户，NULL 表示内置/公共文章 */
    private Long userId;
    private String title;
    private String topic;
    private String cefrLevel;
    private Integer estimatedMinutes;
    private Integer wordCount;
    /** 正文段落 JSON 数组 */
    private String contentJson;
    /** 全文中文翻译段落 JSON 数组 */
    private String translationJson;
    private String tagsJson;
    private String coverUrl;
    /** preset / ai / import */
    private String articleSource;
    private Long providerId;
    private String modelName;
    private String promptHash;
    private Boolean pinned;
    private Boolean hidden;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
