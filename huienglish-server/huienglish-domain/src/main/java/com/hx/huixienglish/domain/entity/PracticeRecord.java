package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_practice_record")
public class PracticeRecord {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    /** 练习类型：一期仅 sentence_make（用词造句） */
    private String practiceType;
    private Long wordId;
    private String word;
    private String sceneKey;
    private String promptText;
    private String userAnswer;
    /** AI 结构化批改结果 JSON */
    private String feedbackJson;
    private Integer score;
    /** 是否达意：1 是 0 否 */
    private Integer intentOk;
    /** 是否达标（score >= 3）：1 是 0 否 */
    private Integer passed;
    private Long providerId;
    private String modelName;
    private Integer durationMs;
    private LocalDateTime createdAt;
}
