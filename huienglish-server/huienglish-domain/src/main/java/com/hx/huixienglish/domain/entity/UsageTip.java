package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_usage_tip")
public class UsageTip {
    @TableId(type = IdType.AUTO)
    private Long id;
    /** 分类：collocation / grammar / writing / speaking / reading / exam / culture */
    private String domain;
    /** 建议水平：A2 / B1 / B2 / CET4 / CET6 */
    private String level;
    private String title;
    private String principle;
    private String wrongText;
    private String rightText;
    private String explanation;
    /** 例句 JSON 数组：[{"en","zh"}] */
    private String examplesJson;
    /** 微练习 JSON：{"question","options":[],"answerIndex","explain"} */
    private String drillJson;
    private String sceneKey;
    private String source;
    private Integer status;
    private Integer sortOrder;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
