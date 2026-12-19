package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_quiz_item")
public class QuizItem {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Long sessionId;
    private String sessionUuid;
    private Integer seq;
    private Long wordId;
    /** en_to_zh 看英文选中文 / zh_to_en 看中文选英文 */
    private String mode;
    private String stem;
    private String selectedLabel;
    /** 1 答对 0 答错 */
    private Integer correct;
    /** mastered / fuzzy / forgot */
    private String mark;
    /** 1 本次新加入生词本 */
    private Integer addedNew;
    /** 1 答错/忘记但原本已在生词本 */
    private Integer existedInVocab;
    /** 1 加入生词本失败 */
    private Integer addFailed;
    private LocalDateTime answeredAt;
    private LocalDateTime createdAt;
}
