package com.hx.huixienglish.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

@Data
@TableName("hx_meeting_person")
public class MeetingPerson {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private String personName;
    private String aliasName;
    private String notes;
    private String color;
    private Integer sampleCount;
    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;
}
