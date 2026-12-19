package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.MeetingDtos;
import com.hx.huixienglish.application.service.meeting.MeetingExportService;
import com.hx.huixienglish.application.service.meeting.MeetingService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.List;

/**
 * 会议录音与转写总结：录制/上传会议音频（存阿里云 OSS）、带时间戳与说话人分离的转写、
 * 人员库（姓名/别名/备注/声纹特征）、说话人确认与校正、片段校正、总结与导出。
 * 全部接口需登录，数据按当前用户隔离。
 */
@RestController
@RequestMapping("/api/v1")
@RequiredArgsConstructor
public class MeetingController {

    private final MeetingService meetingService;
    private final MeetingExportService meetingExportService;

    // ------------------------------------------------------------ 会议与音频

    /**
     * 上传会议音频（原始二进制体，非 multipart）。音频文件保存到阿里云 OSS 后立即异步转写。
     * 支持 wav / mp3 / m4a / aac / flac / ogg 等格式，大小上限由 app.meeting.max-audio-bytes 控制（默认 200MB）。
     */
    @PostMapping(value = "/meetings", consumes = MediaType.ALL_VALUE)
    public ApiResponse<MeetingDtos.MeetingDetail> uploadMeeting(
            @RequestParam(required = false) String title,
            @RequestParam String fileName,
            @RequestParam(defaultValue = "upload") String source,
            @RequestParam(required = false) Integer expectedSpeakers,
            @RequestHeader(value = HttpHeaders.CONTENT_TYPE, required = false) String contentType,
            @RequestBody byte[] audio) {
        return ApiResponse.ok(meetingService.createMeeting(CurrentUser.userId(), title, fileName, source,
                expectedSpeakers, contentType, audio));
    }

    @GetMapping("/meetings")
    public ApiResponse<List<MeetingDtos.MeetingListItem>> listMeetings() {
        return ApiResponse.ok(meetingService.listMeetings(CurrentUser.userId()));
    }

    @GetMapping("/meetings/{id}")
    public ApiResponse<MeetingDtos.MeetingDetail> getMeeting(@PathVariable Long id) {
        return ApiResponse.ok(meetingService.getMeeting(CurrentUser.userId(), id));
    }

    @PatchMapping("/meetings/{id}")
    public ApiResponse<MeetingDtos.MeetingDetail> renameMeeting(@PathVariable Long id,
            @Valid @RequestBody MeetingDtos.MeetingTitleRequest req) {
        return ApiResponse.ok(meetingService.renameMeeting(CurrentUser.userId(), id, req.title()));
    }

    @DeleteMapping("/meetings/{id}")
    public ApiResponse<Void> deleteMeeting(@PathVariable Long id) {
        meetingService.deleteMeeting(CurrentUser.userId(), id);
        return ApiResponse.ok();
    }

    @PostMapping("/meetings/{id}/retry")
    public ApiResponse<MeetingDtos.MeetingDetail> retryMeeting(@PathVariable Long id) {
        return ApiResponse.ok(meetingService.retryMeeting(CurrentUser.userId(), id));
    }

    @PostMapping("/meetings/{id}/summarize")
    public ApiResponse<MeetingDtos.MeetingDetail> summarizeMeeting(@PathVariable Long id) {
        return ApiResponse.ok(meetingService.summarizeMeeting(CurrentUser.userId(), id));
    }

    @GetMapping("/meetings/{id}/audio-url")
    public ApiResponse<MeetingDtos.MeetingAudioUrl> audioUrl(@PathVariable Long id) {
        return ApiResponse.ok(meetingService.getAudioUrl(CurrentUser.userId(), id));
    }

    // ------------------------------------------------------------ 人工标注：说话人与片段

    /** 为会议内某个说话人指定人员姓名（已有人员或新建），保存别名/备注并写入声纹特征样本 */
    @PatchMapping("/meetings/{meetingId}/speakers/{speakerId}")
    public ApiResponse<MeetingDtos.MeetingDetail> assignSpeaker(@PathVariable Long meetingId,
            @PathVariable Long speakerId, @Valid @RequestBody MeetingDtos.SpeakerAssignRequest req) {
        return ApiResponse.ok(meetingService.assignSpeaker(CurrentUser.userId(), meetingId, speakerId, req));
    }

    /** 合并同一会议内被错误拆分的两个说话人（片段全部迁移到目标说话人） */
    @PostMapping("/meetings/{meetingId}/speakers/merge")
    public ApiResponse<MeetingDtos.MeetingDetail> mergeSpeakers(@PathVariable Long meetingId,
            @Valid @RequestBody MeetingDtos.SpeakerMergeRequest req) {
        return ApiResponse.ok(meetingService.mergeSpeakers(CurrentUser.userId(), meetingId,
                req.fromSpeakerId(), req.toSpeakerId()));
    }

    /** 校正单条发言：修改原文、添加人工备注、移动到其他说话人 */
    @PatchMapping("/meetings/{meetingId}/segments/{segmentId}")
    public ApiResponse<MeetingDtos.MeetingDetail> updateSegment(@PathVariable Long meetingId,
            @PathVariable Long segmentId, @Valid @RequestBody MeetingDtos.SegmentUpdateRequest req) {
        return ApiResponse.ok(meetingService.updateSegment(CurrentUser.userId(), meetingId, segmentId, req));
    }

    // ------------------------------------------------------------ 导出

    @GetMapping("/meetings/{id}/export")
    public ResponseEntity<byte[]> exportMeeting(@PathVariable Long id,
                                                @RequestParam(defaultValue = "md") String format) {
        MeetingExportService.ExportFile file = meetingService.exportMeeting(CurrentUser.userId(), id, format);
        HttpHeaders headers = new HttpHeaders();
        headers.setContentType(MediaType.parseMediaType(file.contentType()));
        headers.setContentLength(file.data().length);
        String asciiName = "meeting-" + id + "." + file.format();
        String encoded = URLEncoder.encode(file.fileName(), StandardCharsets.UTF_8).replace("+", "%20");
        headers.set(HttpHeaders.CONTENT_DISPOSITION,
                "attachment; filename=\"" + asciiName + "\"; filename*=UTF-8''" + encoded);
        headers.set("X-Export-Filename", encoded);
        return new ResponseEntity<>(file.data(), headers, HttpStatus.OK);
    }

    // ------------------------------------------------------------ 人员库

    @GetMapping("/meeting-persons")
    public ApiResponse<List<MeetingDtos.PersonView>> listPersons() {
        return ApiResponse.ok(meetingService.listPersons(CurrentUser.userId()));
    }

    @PostMapping("/meeting-persons")
    public ApiResponse<MeetingDtos.PersonView> createPerson(@Valid @RequestBody MeetingDtos.PersonRequest req) {
        return ApiResponse.ok(meetingService.createPerson(CurrentUser.userId(), req));
    }

    @PatchMapping("/meeting-persons/{id}")
    public ApiResponse<MeetingDtos.PersonView> updatePerson(@PathVariable Long id,
            @Valid @RequestBody MeetingDtos.PersonUpdateRequest req) {
        return ApiResponse.ok(meetingService.updatePerson(CurrentUser.userId(), id, req));
    }

    @DeleteMapping("/meeting-persons/{id}")
    public ApiResponse<Void> deletePerson(@PathVariable Long id) {
        meetingService.deletePerson(CurrentUser.userId(), id);
        return ApiResponse.ok();
    }
}
