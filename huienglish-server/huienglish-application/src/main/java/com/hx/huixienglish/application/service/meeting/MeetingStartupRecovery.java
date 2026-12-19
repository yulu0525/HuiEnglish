package com.hx.huixienglish.application.service.meeting;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.hx.huixienglish.domain.entity.Meeting;
import com.hx.huixienglish.domain.mapper.MeetingMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import org.springframework.stereotype.Component;

import java.time.LocalDateTime;
import java.util.List;

/**
 * 服务重启恢复：单实例内存线程池中的转写/总结任务在进程退出后会丢失，
 * 启动时把仍处于 transcribing / summarizing 的会议标记为失败并提示重试，避免页面永久转圈。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class MeetingStartupRecovery {

    private final MeetingMapper meetingMapper;

    @EventListener(ApplicationReadyEvent.class)
    public void recoverInterruptedMeetings() {
        try {
            List<Meeting> stuck = meetingMapper.selectList(new LambdaQueryWrapper<Meeting>()
                    .in(Meeting::getStatus, List.of("transcribing", "summarizing")).last("LIMIT 200"));
            if (stuck.isEmpty()) {
                return;
            }
            LocalDateTime now = LocalDateTime.now();
            for (Meeting meeting : stuck) {
                boolean transcribing = "transcribing".equals(meeting.getStatus());
                meeting.setStatus(transcribing ? "failed" : "transcribed");
                if (transcribing) {
                    meeting.setErrorMessage("服务重启导致转写中断，音频已保存在对象存储，请点击重试");
                }
                meeting.setSummaryStatus("failed");
                meeting.setSummaryError("服务重启导致总结中断，请点击重新生成总结");
                meeting.setUpdatedAt(now);
                meetingMapper.updateById(meeting);
            }
            log.warn("recovered {} interrupted meeting task(s) after restart", stuck.size());
        } catch (Exception e) {
            log.warn("recover interrupted meetings failed: {}", e.getMessage());
        }
    }
}
