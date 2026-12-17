package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_user_setting")
public class UserSetting {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private Integer dailyWordGoal;
    private String accentType;
    private String themeCode;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
