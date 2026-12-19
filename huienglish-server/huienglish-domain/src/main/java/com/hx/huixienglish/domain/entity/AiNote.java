package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_ai_note")
public class AiNote {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long projectId;
    private Long topicId;
    /** daily_task / project_idea / item / file */
    private String noteType;
    private String title;
    private String content;
    /** voice / text / file / system */
    private String source;
    private String fileName;
    /** 记录级 AI 结构化分析 JSON */
    private String analysisJson;
    private LocalDateTime analyzedAt;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
