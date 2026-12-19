package com.hx.huixienglish.application.service.meeting;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.dto.MeetingDtos;
import com.hx.huixienglish.application.port.MeetingAudioTranscriber;
import com.hx.huixienglish.application.port.MeetingObjectStorage;
import com.hx.huixienglish.application.service.QuotaService;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.Meeting;
import com.hx.huixienglish.domain.entity.MeetingFeature;
import com.hx.huixienglish.domain.entity.MeetingPerson;
import com.hx.huixienglish.domain.entity.MeetingSegment;
import com.hx.huixienglish.domain.entity.MeetingSpeaker;
import com.hx.huixienglish.domain.mapper.MeetingFeatureMapper;
import com.hx.huixienglish.domain.mapper.MeetingMapper;
import com.hx.huixienglish.domain.mapper.MeetingPersonMapper;
import com.hx.huixienglish.domain.mapper.MeetingSegmentMapper;
import com.hx.huixienglish.domain.mapper.MeetingSpeakerMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.RejectedExecutionException;

/**
 * 会议录音与转写核心业务：
 * 1) 上传/录制音频 → 保存到阿里云 OSS → 异步提交带说话人分离与时间戳的录音文件转写；
 * 2) 转写完成后提取每个说话人的声学特征，与人员库匹配并区分「自动确认 / 待确认 / 未识别」，全部允许人工校正；
 * 3) 人员库管理（姓名、别名、备注、声纹特征样本），人工指定姓名/备注/移动片段后保存对应说话人特征；
 * 4) 基于按说话人整理的原文生成会议总结（AI，失败时本地规则降级），并支持 Markdown / Word / Excel 导出。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MeetingService {

    private static final int MAX_SEGMENT_TEXT = 4000;
    private static final int MAX_NOTE_TEXT = 1000;
    private static final int AUTO_PERSON_COLOR_COUNT = 8;
    private static final String[] PERSON_COLORS = {
            "#1F6F5C", "#B9722A", "#3F6FA8", "#8A5A9E", "#A84A4A", "#4C7A3F", "#8C6D31", "#2F7C86"
    };
    private static final DateTimeFormatter DAY_FMT = DateTimeFormatter.ofPattern("yyyyMMdd");
    private static final DateTimeFormatter TITLE_FMT = DateTimeFormatter.ofPattern("MM-dd HH:mm");
    private static final DateTimeFormatter META_FMT = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm");

    private final AppProperties properties;
    private final MeetingMapper meetingMapper;
    private final MeetingSpeakerMapper speakerMapper;
    private final MeetingSegmentMapper segmentMapper;
    private final MeetingPersonMapper personMapper;
    private final MeetingFeatureMapper featureMapper;
    private final MeetingObjectStorage objectStorage;
    private final MeetingAudioTranscriber transcriber;
    private final PcmAudioDecoder audioDecoder;
    private final SpeakerFeatureExtractor featureExtractor;
    private final SpeakerFeatureMatcher featureMatcher;
    private final MeetingSummaryService summaryService;
    private final MeetingExportService exportService;
    private final QuotaService quotaService;
    private final ObjectMapper objectMapper;

    @Autowired
    @Qualifier("meetingExecutor")
    private ThreadPoolTaskExecutor meetingExecutor;

    private final Set<Long> processingIds = ConcurrentHashMap.newKeySet();

    // ============================================================ 上传与任务

    public MeetingDtos.MeetingDetail createMeeting(Long userId, String rawTitle, String rawFileName,
                                                   String rawSource, Integer expectedSpeakers,
                                                   String contentType, byte[] audio) {
        long maxBytes = properties.getMeeting().getMaxAudioBytes();
        if (audio == null || audio.length == 0) {
            throw new BusinessException(ErrorCode.MEETING_AUDIO_INVALID, "会议音频为空，请重新录制或选择文件");
        }
        if (audio.length > maxBytes) {
            throw new BusinessException(ErrorCode.MEETING_AUDIO_INVALID,
                    "会议音频不能超过 " + (maxBytes / 1024 / 1024) + "MB，当前 " + (audio.length / 1024 / 1024) + "MB");
        }
        if (!objectStorage.isConfigured()) {
            throw new BusinessException(ErrorCode.MEETING_STORAGE_NOT_CONFIGURED, objectStorage.configurationHint());
        }
        if (!transcriber.isConfigured()) {
            throw new BusinessException(ErrorCode.MEETING_ASR_NOT_CONFIGURED, transcriber.configurationHint());
        }
        String fileName = sanitizeFileName(rawFileName, contentType);
        String title = normalizeTitle(rawTitle, fileName);
        String source = "record".equalsIgnoreCase(safeTrim(rawSource)) ? "record" : "upload";
        int expected = normalizeExpectedSpeakers(expectedSpeakers);
        String mime = normalizeContentType(contentType, fileName);
        String key = buildObjectKey(userId, fileName, mime);

        MeetingObjectStorage.StoredObject stored;
        try {
            stored = objectStorage.store(key, fileName, mime, audio);
        } catch (Exception e) {
            log.warn("meeting audio store failed userId={} key={} error={}", userId, key, e.getMessage());
            throw new BusinessException(ErrorCode.MEETING_STORAGE_FAILED, "会议音频保存失败：" + friendly(e));
        }

        LocalDateTime now = LocalDateTime.now();
        Meeting meeting = new Meeting();
        meeting.setUserId(userId);
        meeting.setTitle(title);
        meeting.setSourceType(source);
        meeting.setStatus("transcribing");
        meeting.setFileName(fileName);
        meeting.setFileSize((long) audio.length);
        meeting.setContentType(mime);
        meeting.setDurationMs(0L);
        meeting.setStorageProvider(stored.provider());
        meeting.setOssBucket(stored.bucket());
        meeting.setOssEndpoint(stored.endpoint());
        meeting.setOssKey(stored.key());
        meeting.setAsrProvider(transcriber.provider());
        meeting.setAsrTaskId("");
        meeting.setExpectedSpeakers(expected);
        meeting.setSpeakerCount(0);
        meeting.setSegmentCount(0);
        meeting.setTranscriptVersion(1);
        meeting.setErrorMessage("");
        meeting.setSummaryStatus("none");
        meeting.setSummaryError("");
        meeting.setCreatedAt(now);
        meeting.setUpdatedAt(now);
        try {
            meetingMapper.insert(meeting);
        } catch (Exception e) {
            objectStorage.deleteQuietly(stored.bucket(), stored.endpoint(), stored.key());
            throw e;
        }
        log.info("meeting created id={} userId={} source={} bytes={} storage={} key={}",
                meeting.getId(), userId, source, audio.length, stored.provider(), stored.key());
        enqueue(meeting.getId());
        return buildMeetingDetail(meeting, true);
    }

    private void enqueue(Long meetingId) {
        try {
            meetingExecutor.execute(() -> processMeeting(meetingId));
        } catch (RejectedExecutionException e) {
            log.warn("meeting executor queue full, mark meeting failed id={}", meetingId);
            markFailed(meetingId, "当前转写任务较多，请稍后在会议详情中点击重试", "none");
        }
    }

    /** 异步处理入口：提交转写 → 保存说话人与片段 → 提取特征并匹配 → 生成总结 */
    private void processMeeting(Long meetingId) {
        if (!processingIds.add(meetingId)) {
            return;
        }
        try {
            Meeting meeting = meetingMapper.selectById(meetingId);
            if (meeting == null || !"transcribing".equals(meeting.getStatus())) {
                return;
            }
            int expires = Math.max(300, properties.getMeeting().getDashscope().getTimeoutSeconds());
            String audioUrl = objectStorage.presignedUrl(meeting.getOssBucket(), meeting.getOssEndpoint(),
                    meeting.getOssKey(), Math.min(expires + 300, 6 * 3600));
            if (audioUrl.isEmpty()) {
                markFailed(meetingId, "无法生成可被转写服务访问的音频地址：请确认 OSS 已正确配置（本地存储仅用于调试，不支持云端转写）", "none");
                return;
            }
            MeetingAudioTranscriber.AsrResult result;
            try {
                result = transcriber.transcribe(new MeetingAudioTranscriber.AsrRequest(audioUrl,
                        meeting.getFileName(), meeting.getExpectedSpeakers() == null ? 0 : meeting.getExpectedSpeakers(), true));
            } catch (Exception e) {
                log.warn("meeting asr failed id={} error={}", meetingId, e.getMessage());
                markFailed(meetingId, clip("转写失败：" + friendly(e), 560), "none");
                return;
            }
            // 转写成功后整体替换旧结果，避免重试留下重复片段
            Meeting current = meetingMapper.selectById(meetingId);
            if (current == null) {
                deleteQuietlyByMeetingId(meetingId);
                return;
            }
            List<MeetingSpeaker> speakers = persistTranscript(current, result);
            current = meetingMapper.selectById(meetingId);
            if (current == null) {
                return;
            }
            applySpeakerFeatures(current, speakers);
            current = meetingMapper.selectById(meetingId);
            if (current == null) {
                return;
            }
            current.setStatus("summarizing");
            current.setUpdatedAt(LocalDateTime.now());
            meetingMapper.updateById(current);

            // 生成会议总结：失败不影响已完成的转写结果
            try {
                MeetingDtos.MeetingDetail detail = buildMeetingDetail(current, false);
                MeetingSummaryService.SummaryOutcome outcome = summaryService.generate(current.getUserId(),
                        current.getTitle(), current.getDurationMs(), detail.speakerGroups(), detail.speakers());
                persistSummary(current, outcome.summary(), "completed", "");
                log.info("meeting processed id={} speakers={} segments={} summaryAi={}",
                        meetingId, detail.speakers().size(), detail.segments().size(), outcome.aiGenerated());
            } catch (Exception e) {
                log.warn("meeting summary failed id={} error={}", meetingId, e.getMessage());
                Meeting latest = meetingMapper.selectById(meetingId);
                if (latest != null) {
                    latest.setStatus("transcribed");
                    latest.setSummaryStatus("failed");
                    latest.setSummaryError(clip(friendly(e), 480));
                    latest.setUpdatedAt(LocalDateTime.now());
                    meetingMapper.updateById(latest);
                }
            }
        } catch (Exception e) {
            log.error("meeting processing unexpected error id={}", meetingId, e);
            markFailed(meetingId, "处理会议时发生异常，请点击重试", "none");
        } finally {
            processingIds.remove(meetingId);
        }
    }

    /** 保存转写出的说话人（尚未做声纹匹配）与发言片段 */
    private List<MeetingSpeaker> persistTranscript(Meeting meeting, MeetingAudioTranscriber.AsrResult result) {
        Long meetingId = meeting.getId();
        Long userId = meeting.getUserId();
        // 清理旧转写、旧说话人及旧特征样本（重试时 transcriptVersion 已递增）
        featureMatcher.removeSamplesByMeeting(meetingId);
        segmentMapper.delete(new LambdaQueryWrapper<MeetingSegment>().eq(MeetingSegment::getMeetingId, meetingId));
        speakerMapper.delete(new LambdaQueryWrapper<MeetingSpeaker>().eq(MeetingSpeaker::getMeetingId, meetingId));

        LocalDateTime now = LocalDateTime.now();
        Map<String, MeetingSpeaker> speakerByKey = new LinkedHashMap<>();
        List<MeetingAudioTranscriber.Utterance> utterances = result.utterances() == null ? List.of() : result.utterances();
        int speakerSeq = 0;
        for (MeetingAudioTranscriber.Utterance item : utterances) {
            String key = item.speakerKey() == null || item.speakerKey().isBlank() ? "S0" : item.speakerKey();
            if (!speakerByKey.containsKey(key)) {
                speakerSeq++;
                MeetingSpeaker speaker = new MeetingSpeaker();
                speaker.setMeetingId(meetingId);
                speaker.setUserId(userId);
                speaker.setDiarizedKey(key);
                speaker.setAutoLabel("说话人 " + speakerSeq);
                speaker.setDisplayLabel("说话人 " + speakerSeq);
                speaker.setRecognitionStatus("unassigned");
                speaker.setConfidenceBp(0);
                speaker.setCandidateLabel("");
                speaker.setCandidateScoreBp(0);
                speaker.setFeatureStatus("none");
                speaker.setFeatureReason("");
                speaker.setFeatureDurationMs(0L);
                speaker.setSegmentCount(0);
                speaker.setCreatedAt(now);
                speaker.setUpdatedAt(now);
                speakerMapper.insert(speaker);
                speakerByKey.put(key, speaker);
            }
        }
        int seq = 0;
        for (MeetingAudioTranscriber.Utterance item : utterances) {
            String key = item.speakerKey() == null || item.speakerKey().isBlank() ? "S0" : item.speakerKey();
            MeetingSpeaker speaker = speakerByKey.get(key);
            String text = clip(cleanText(item.text()), MAX_SEGMENT_TEXT);
            if (text.isEmpty()) {
                continue;
            }
            int begin = Math.max(0, item.beginMs());
            int end = Math.max(begin, item.endMs());
            MeetingSegment segment = new MeetingSegment();
            segment.setMeetingId(meetingId);
            segment.setUserId(userId);
            segment.setSpeakerId(speaker.getId());
            segment.setSegmentSeq(++seq);
            segment.setBeginMs(begin);
            segment.setEndMs(end);
            segment.setSegmentText(text);
            segment.setManualNote("");
            segment.setTextEdited(false);
            segment.setAsrSpeakerKey(key);
            segment.setCreatedAt(now);
            segment.setUpdatedAt(now);
            segmentMapper.insert(segment);
            speaker.setSegmentCount(speaker.getSegmentCount() + 1);
        }
        List<MeetingSpeaker> speakers = new ArrayList<>();
        for (MeetingSpeaker speaker : speakerByKey.values()) {
            speaker.setUpdatedAt(now);
            speakerMapper.updateById(speaker);
            speakers.add(speaker);
        }
        long duration = result.durationMs() > 0 ? result.durationMs() : 0L;
        meeting.setDurationMs(duration);
        meeting.setAsrProvider(result.provider() == null ? transcriber.provider() : result.provider());
        meeting.setAsrTaskId(result.taskId() == null ? "" : clip(result.taskId(), 120));
        meeting.setSpeakerCount(speakers.size());
        meeting.setSegmentCount(seq);
        meeting.setTranscribedAt(now);
        meeting.setErrorMessage("");
        meeting.setSummaryStatus("none");
        meeting.setSummaryError("");
        meeting.setUpdatedAt(now);
        meetingMapper.updateById(meeting);
        return speakers;
    }

    /** 解码音频，提取每个说话人的声学特征，并与人员库匹配（自动 / 待确认 / 未识别） */
    private void applySpeakerFeatures(Meeting meeting, List<MeetingSpeaker> speakers) {
        Long meetingId = meeting.getId();
        Long userId = meeting.getUserId();
        AppProperties.Meeting.SpeakerMatch matchCfg = properties.getMeeting().getSpeakerMatch();

        PcmAudioDecoder.DecodedAudio decoded = null;
        String decodeError = "";
        try {
            byte[] audio = objectStorage.load(meeting.getOssBucket(), meeting.getOssEndpoint(), meeting.getOssKey());
            decoded = audioDecoder.decode(meeting.getFileName(), meeting.getContentType(), audio);
        } catch (Exception e) {
            decodeError = "音频解码失败：" + friendly(e);
            log.warn("meeting audio decode for speaker feature failed id={} error={}", meetingId, e.getMessage());
        }
        if (decoded != null && (meeting.getDurationMs() == null || meeting.getDurationMs() <= 0)) {
            meeting.setDurationMs(decoded.durationMs());
            meetingMapper.update(null, new LambdaUpdateWrapper<Meeting>()
                    .eq(Meeting::getId, meetingId).set(Meeting::getDurationMs, decoded.durationMs()));
        }
        LocalDateTime now = LocalDateTime.now();
        for (MeetingSpeaker speaker : speakers) {
            if (speaker.getSegmentCount() == null || speaker.getSegmentCount() == 0) {
                continue;
            }
            if (decoded == null) {
                speaker.setFeatureStatus("none");
                speaker.setFeatureReason(clip(decodeError, 180));
                speaker.setRecognitionStatus("unassigned");
                speaker.setUpdatedAt(now);
                speakerMapper.updateById(speaker);
                continue;
            }
            List<MeetingSegment> segments = segmentMapper.selectList(new LambdaQueryWrapper<MeetingSegment>()
                    .eq(MeetingSegment::getMeetingId, meetingId).eq(MeetingSegment::getSpeakerId, speaker.getId()));
            List<SpeakerFeatureExtractor.TimeRange> ranges = new ArrayList<>();
            for (MeetingSegment segment : segments) {
                ranges.add(new SpeakerFeatureExtractor.TimeRange(segment.getBeginMs(), segment.getEndMs()));
            }
            SpeakerFeatureExtractor.FeatureResult feature = featureExtractor.extract(decoded, ranges,
                    matchCfg.getMinSpeechMs());
            if (!feature.ok() || feature.vector() == null) {
                speaker.setFeatureStatus("low".equals(feature.quality()) ? "low" : "none");
                speaker.setFeatureReason(clip(feature.reason(), 180));
                speaker.setFeatureDurationMs(feature.speechDurationMs());
                speaker.setRecognitionStatus("unassigned");
                speaker.setUpdatedAt(now);
                speakerMapper.updateById(speaker);
                continue;
            }
            double[] vector = feature.vector();
            speaker.setFeatureJson(featureMatcher.encodeVector(vector));
            speaker.setFeatureStatus("ok");
            speaker.setFeatureReason("");
            speaker.setFeatureDurationMs(feature.speechDurationMs());
            List<SpeakerFeatureMatcher.MatchCandidate> candidates = featureMatcher.match(userId, vector);
            List<MeetingDtos.SpeakerCandidate> candidateViews = new ArrayList<>();
            for (SpeakerFeatureMatcher.MatchCandidate candidate : candidates) {
                candidateViews.add(new MeetingDtos.SpeakerCandidate(candidate.personId(), candidate.name(),
                        candidate.alias(), round4(candidate.score())));
            }
            speaker.setCandidatesJson(toJson(candidateViews));
            if (candidateViews.isEmpty()) {
                speaker.setRecognitionStatus("unassigned");
                speaker.setUpdatedAt(now);
                speakerMapper.updateById(speaker);
                continue;
            }
            MeetingDtos.SpeakerCandidate top = candidateViews.get(0);
            double second = candidateViews.size() > 1 ? candidateViews.get(1).score() : 0.0;
            boolean confident = top.score() >= matchCfg.getAutoThreshold()
                    && (top.score() - second) >= matchCfg.getMargin();
            if (confident) {
                speaker.setPersonId(top.personId());
                speaker.setDisplayLabel(top.name());
                speaker.setRecognitionStatus("auto");
                speaker.setConfidenceBp(toBp(top.score()));
                speaker.setCandidatePersonId(null);
                speaker.setCandidateLabel("");
                speaker.setCandidateScoreBp(0);
                speaker.setUpdatedAt(now);
                speakerMapper.updateById(speaker);
                // 自动确认即建立特征样本，便于后续会议持续复用；人工校正时样本会随之迁移
                featureMatcher.saveSample(userId, top.personId(), meetingId, speaker.getId(), vector,
                        feature.speechDurationMs(), "ok");
            } else if (top.score() >= matchCfg.getPendingThreshold()) {
                speaker.setPersonId(null);
                speaker.setDisplayLabel(speaker.getAutoLabel());
                speaker.setRecognitionStatus("pending");
                speaker.setConfidenceBp(toBp(top.score()));
                speaker.setCandidatePersonId(top.personId());
                speaker.setCandidateLabel(top.name());
                speaker.setCandidateScoreBp(toBp(top.score()));
                speaker.setUpdatedAt(now);
                speakerMapper.updateById(speaker);
            } else {
                speaker.setRecognitionStatus("unassigned");
                speaker.setConfidenceBp(toBp(top.score()));
                speaker.setUpdatedAt(now);
                speakerMapper.updateById(speaker);
            }
        }
    }

    private void persistSummary(Meeting meeting, MeetingDtos.MeetingSummaryView summary, String summaryStatus,
                                String summaryError) {
        LocalDateTime now = LocalDateTime.now();
        meeting.setStatus("completed");
        meeting.setSummaryStatus(summaryStatus);
        meeting.setSummaryError(clip(summaryError == null ? "" : summaryError, 480));
        meeting.setSummaryJson(summary == null ? null : toJson(summary));
        meeting.setSummarizedAt(now);
        meeting.setUpdatedAt(now);
        meetingMapper.updateById(meeting);
    }

    private void markFailed(Long meetingId, String message, String summaryStatus) {
        Meeting latest = meetingMapper.selectById(meetingId);
        if (latest == null) {
            return;
        }
        latest.setStatus("failed");
        latest.setErrorMessage(clip(message, 580));
        latest.setSummaryStatus(summaryStatus);
        latest.setUpdatedAt(LocalDateTime.now());
        meetingMapper.updateById(latest);
    }

    private void deleteQuietlyByMeetingId(Long meetingId) {
        featureMatcher.removeSamplesByMeeting(meetingId);
        segmentMapper.delete(new LambdaQueryWrapper<MeetingSegment>().eq(MeetingSegment::getMeetingId, meetingId));
        speakerMapper.delete(new LambdaQueryWrapper<MeetingSpeaker>().eq(MeetingSpeaker::getMeetingId, meetingId));
    }

    // ============================================================ 查询

    public List<MeetingDtos.MeetingListItem> listMeetings(Long userId) {
        List<Meeting> meetings = meetingMapper.selectList(new LambdaQueryWrapper<Meeting>()
                .eq(Meeting::getUserId, userId).orderByDesc(Meeting::getCreatedAt).last("LIMIT 60"));
        List<MeetingDtos.MeetingListItem> list = new ArrayList<>();
        for (Meeting m : meetings) {
            int pending = countPendingSpeakers(m.getId());
            list.add(new MeetingDtos.MeetingListItem(m.getId(), m.getTitle(), m.getSourceType(), m.getStatus(),
                    m.getFileName(), m.getFileSize() == null ? 0L : m.getFileSize(),
                    m.getDurationMs() == null ? 0L : m.getDurationMs(),
                    m.getSpeakerCount() == null ? 0 : m.getSpeakerCount(),
                    m.getSegmentCount() == null ? 0 : m.getSegmentCount(), pending,
                    m.getSummaryStatus(), m.getErrorMessage(), m.getCreatedAt(), m.getTranscribedAt(), m.getUpdatedAt()));
        }
        return list;
    }

    private int countPendingSpeakers(Long meetingId) {
        Long count = speakerMapper.selectCount(new LambdaQueryWrapper<MeetingSpeaker>()
                .eq(MeetingSpeaker::getMeetingId, meetingId).eq(MeetingSpeaker::getRecognitionStatus, "pending"));
        return count == null ? 0 : count.intValue();
    }

    public MeetingDtos.MeetingDetail getMeeting(Long userId, Long meetingId) {
        Meeting meeting = requireMeeting(userId, meetingId);
        return buildMeetingDetail(meeting, true);
    }

    /** @param withAudioUrl 导出等场景无需每次都生成预签名播放地址 */
    private MeetingDtos.MeetingDetail buildMeetingDetail(Meeting meeting, boolean withAudioUrl) {
        Long userId = meeting.getUserId();
        List<MeetingPerson> persons = personMapper.selectList(new LambdaQueryWrapper<MeetingPerson>()
                .eq(MeetingPerson::getUserId, userId).orderByDesc(MeetingPerson::getUpdatedAt));
        Map<Long, MeetingDtos.PersonView> personViews = new LinkedHashMap<>();
        Map<Long, MeetingPerson> personMap = new HashMap<>();
        for (MeetingDtos.PersonView pv : toPersonViews(userId, persons)) {
            personViews.put(pv.id(), pv);
            MeetingPerson person = persons.stream().filter(p -> p.getId().equals(pv.id())).findFirst().orElse(null);
            if (person != null) {
                personMap.put(person.getId(), person);
            }
        }
        List<MeetingSpeaker> speakers = speakerMapper.selectList(new LambdaQueryWrapper<MeetingSpeaker>()
                .eq(MeetingSpeaker::getMeetingId, meeting.getId()).orderByAsc(MeetingSpeaker::getId));
        List<MeetingSegment> segments = segmentMapper.selectList(new LambdaQueryWrapper<MeetingSegment>()
                .eq(MeetingSegment::getMeetingId, meeting.getId())
                .orderByAsc(MeetingSegment::getBeginMs).orderByAsc(MeetingSegment::getSegmentSeq)
                .orderByAsc(MeetingSegment::getId));
        Map<Long, Integer> segCount = new HashMap<>();
        for (MeetingSegment segment : segments) {
            segCount.merge(segment.getSpeakerId(), 1, Integer::sum);
        }
        List<MeetingDtos.SpeakerView> speakerViews = new ArrayList<>();
        Map<Long, MeetingDtos.SpeakerView> speakerViewById = new LinkedHashMap<>();
        for (MeetingSpeaker s : speakers) {
            MeetingDtos.SpeakerView view = toSpeakerView(s, personMap, segCount.getOrDefault(s.getId(), 0));
            speakerViews.add(view);
            speakerViewById.put(view.id(), view);
        }
        List<MeetingDtos.SegmentView> segmentViews = new ArrayList<>();
        Map<Long, List<MeetingDtos.SegmentView>> grouped = new LinkedHashMap<>();
        for (MeetingDtos.SpeakerView sv : speakerViews) {
            grouped.put(sv.id(), new ArrayList<>());
        }
        for (MeetingSegment segment : segments) {
            MeetingDtos.SpeakerView speaker = speakerViewById.get(segment.getSpeakerId());
            String name = speaker == null ? "未知说话人" : speaker.displayName();
            String alias = speaker == null ? "" : nullToEmpty(speaker.personAlias());
            String color = speaker == null ? "#6B7A74" : nullToEmpty(speaker.personColor());
            String status = speaker == null ? "unassigned" : speaker.recognitionStatus();
            MeetingDtos.SegmentView view = new MeetingDtos.SegmentView(segment.getId(), segment.getSpeakerId(),
                    name, alias, color, status, segment.getSegmentSeq() == null ? 0 : segment.getSegmentSeq(),
                    segment.getBeginMs() == null ? 0 : segment.getBeginMs(),
                    segment.getEndMs() == null ? 0 : segment.getEndMs(),
                    formatTimestamp(segment.getBeginMs()), formatTimestamp(segment.getEndMs()),
                    nullToEmpty(segment.getSegmentText()), nullToEmpty(segment.getManualNote()),
                    Boolean.TRUE.equals(segment.getTextEdited()));
            segmentViews.add(view);
            List<MeetingDtos.SegmentView> list = grouped.get(segment.getSpeakerId());
            if (list != null) {
                list.add(view);
            }
        }
        List<MeetingDtos.SpeakerGroupView> groups = new ArrayList<>();
        for (MeetingDtos.SpeakerView sv : speakerViews) {
            List<MeetingDtos.SegmentView> list = grouped.getOrDefault(sv.id(), List.of());
            if (list.isEmpty()) {
                continue;
            }
            long totalMs = 0;
            for (MeetingDtos.SegmentView seg : list) {
                totalMs += Math.max(0, seg.endMs() - seg.beginMs());
            }
            groups.add(new MeetingDtos.SpeakerGroupView(sv.id(), sv.displayName(), sv.personAlias(),
                    sv.personColor(), sv.recognitionStatus(), "pending".equals(sv.recognitionStatus()),
                    list.size(), totalMs, list));
        }
        int pending = 0;
        for (MeetingDtos.SpeakerView sv : speakerViews) {
            if ("pending".equals(sv.recognitionStatus())) {
                pending++;
            }
        }
        MeetingDtos.MeetingSummaryView summary = parseSummary(meeting.getSummaryJson());
        String audioUrl = "";
        int audioExpires = 0;
        if (withAudioUrl && objectStorage.isConfigured()) {
            audioExpires = Math.max(60, properties.getOss().getPresignMinutes() * 60);
            audioUrl = objectStorage.presignedUrl(meeting.getOssBucket(), meeting.getOssEndpoint(), meeting.getOssKey(), audioExpires);
            if (audioUrl.isEmpty()) {
                audioExpires = 0;
            }
        }
        return new MeetingDtos.MeetingDetail(toMeetingView(meeting), speakerViews, segmentViews, groups, summary,
                pending, new ArrayList<>(personViews.values()), audioUrl, audioExpires);
    }

    private MeetingDtos.SpeakerView toSpeakerView(MeetingSpeaker s, Map<Long, MeetingPerson> personMap, int segCount) {
        MeetingPerson person = s.getPersonId() == null ? null : personMap.get(s.getPersonId());
        List<MeetingDtos.SpeakerCandidate> candidates = parseCandidates(s.getCandidatesJson());
        String status = s.getRecognitionStatus() == null ? "unassigned" : s.getRecognitionStatus();
        if (person == null && ("auto".equals(status) || "manual".equals(status))) {
            // 关联人员已被删除或数据不一致时退回未识别
            status = "unassigned";
        }
        String displayName = s.getDisplayLabel();
        if (displayName == null || displayName.isBlank()) {
            displayName = person != null ? person.getPersonName() : s.getAutoLabel();
        }
        String candidateAlias = "";
        for (MeetingDtos.SpeakerCandidate candidate : candidates) {
            if (candidate.personId() != null && candidate.personId().equals(s.getCandidatePersonId())) {
                candidateAlias = nullToEmpty(candidate.alias());
                break;
            }
        }
        return new MeetingDtos.SpeakerView(s.getId(), s.getDiarizedKey(), s.getAutoLabel(), displayName,
                s.getPersonId(), person == null ? "" : nullToEmpty(person.getAliasName()),
                person == null ? "" : nullToEmpty(person.getNotes()),
                person == null ? "#6B7A74" : nullToEmpty(person.getColor()),
                status, bpToDouble(s.getConfidenceBp()), s.getCandidatePersonId(), nullToEmpty(s.getCandidateLabel()),
                candidateAlias,
                bpToDouble(s.getCandidateScoreBp()), candidates,
                s.getFeatureStatus() == null ? "none" : s.getFeatureStatus(),
                nullToEmpty(s.getFeatureReason()),
                s.getFeatureDurationMs() == null ? 0L : s.getFeatureDurationMs(), segCount);
    }

    public MeetingDtos.MeetingAudioUrl getAudioUrl(Long userId, Long meetingId) {
        Meeting meeting = requireMeeting(userId, meetingId);
        if (!objectStorage.isConfigured()) {
            throw new BusinessException(ErrorCode.MEETING_STORAGE_NOT_CONFIGURED, objectStorage.configurationHint());
        }
        int expires = Math.max(60, properties.getOss().getPresignMinutes() * 60);
        String url = objectStorage.presignedUrl(meeting.getOssBucket(), meeting.getOssEndpoint(), meeting.getOssKey(), expires);
        if (url.isEmpty()) {
            throw new BusinessException(ErrorCode.MEETING_STORAGE_FAILED, "无法生成音频播放地址，请检查 OSS 配置");
        }
        return new MeetingDtos.MeetingAudioUrl(url, expires, meeting.getFileName());
    }

    public MeetingDtos.MeetingDetail renameMeeting(Long userId, Long meetingId, String rawTitle) {
        Meeting meeting = requireMeeting(userId, meetingId);
        String title = cleanText(rawTitle);
        if (title.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "标题不能为空");
        }
        meeting.setTitle(clip(title, 160));
        meeting.setUpdatedAt(LocalDateTime.now());
        meetingMapper.updateById(meeting);
        return buildMeetingDetail(meeting, true);
    }

    public void deleteMeeting(Long userId, Long meetingId) {
        Meeting meeting = requireMeeting(userId, meetingId);
        if (processingIds.contains(meetingId)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "会议正在转写或生成总结，请稍后再删除");
        }
        featureMatcher.removeSamplesByMeeting(meetingId);
        segmentMapper.delete(new LambdaQueryWrapper<MeetingSegment>().eq(MeetingSegment::getMeetingId, meetingId));
        speakerMapper.delete(new LambdaQueryWrapper<MeetingSpeaker>().eq(MeetingSpeaker::getMeetingId, meetingId));
        meetingMapper.deleteById(meetingId);
        objectStorage.deleteQuietly(meeting.getOssBucket(), meeting.getOssEndpoint(), meeting.getOssKey());
    }

    public MeetingDtos.MeetingDetail retryMeeting(Long userId, Long meetingId) {
        Meeting meeting = requireMeeting(userId, meetingId);
        if (processingIds.contains(meetingId)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "会议正在处理中，请稍候");
        }
        if (!objectStorage.isConfigured()) {
            throw new BusinessException(ErrorCode.MEETING_STORAGE_NOT_CONFIGURED, objectStorage.configurationHint());
        }
        if (!transcriber.isConfigured()) {
            throw new BusinessException(ErrorCode.MEETING_ASR_NOT_CONFIGURED, transcriber.configurationHint());
        }
        if (meeting.getOssKey() == null || meeting.getOssKey().isBlank()) {
            throw new BusinessException(ErrorCode.MEETING_STORAGE_FAILED, "会议音频尚未保存，无法重试");
        }
        featureMatcher.removeSamplesByMeeting(meetingId);
        segmentMapper.delete(new LambdaQueryWrapper<MeetingSegment>().eq(MeetingSegment::getMeetingId, meetingId));
        speakerMapper.delete(new LambdaQueryWrapper<MeetingSpeaker>().eq(MeetingSpeaker::getMeetingId, meetingId));
        LocalDateTime now = LocalDateTime.now();
        meeting.setStatus("transcribing");
        meeting.setErrorMessage("");
        meeting.setAsrTaskId("");
        meeting.setSpeakerCount(0);
        meeting.setSegmentCount(0);
        meeting.setTranscriptVersion((meeting.getTranscriptVersion() == null ? 1 : meeting.getTranscriptVersion()) + 1);
        meeting.setTranscribedAt(null);
        meeting.setSummaryStatus("none");
        meeting.setSummaryError("");
        meeting.setSummaryJson(null);
        meeting.setSummarizedAt(null);
        meeting.setUpdatedAt(now);
        meetingMapper.updateById(meeting);
        enqueue(meetingId);
        return buildMeetingDetail(meeting, true);
    }

    public MeetingDtos.MeetingDetail summarizeMeeting(Long userId, Long meetingId) {
        Meeting meeting = requireMeeting(userId, meetingId);
        if ("transcribing".equals(meeting.getStatus()) || processingIds.contains(meetingId)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "会议正在转写或总结中，请稍候");
        }
        if (meeting.getSegmentCount() == null || meeting.getSegmentCount() == 0) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "会议还没有转写内容，无法生成总结");
        }
        meeting.setSummaryStatus("generating");
        meeting.setSummaryError("");
        meeting.setUpdatedAt(LocalDateTime.now());
        meetingMapper.updateById(meeting);
        MeetingDtos.MeetingDetail detail = buildMeetingDetail(meeting, false);
        try {
            MeetingSummaryService.SummaryOutcome outcome = summaryService.generate(userId, meeting.getTitle(),
                    meeting.getDurationMs() == null ? 0L : meeting.getDurationMs(), detail.speakerGroups(), detail.speakers());
            persistSummary(meeting, outcome.summary(), "completed", "");
        } catch (Exception e) {
            log.warn("regenerate meeting summary failed id={} error={}", meetingId, e.getMessage());
            Meeting latest = meetingMapper.selectById(meetingId);
            if (latest != null) {
                latest.setSummaryStatus("failed");
                latest.setSummaryError(clip(friendly(e), 480));
                latest.setStatus("transcribed");
                latest.setUpdatedAt(LocalDateTime.now());
                meetingMapper.updateById(latest);
            }
        }
        return buildMeetingDetail(requireMeeting(userId, meetingId), true);
    }

    // ============================================================ 人工标注：说话人 / 片段

    public MeetingDtos.MeetingDetail assignSpeaker(Long userId, Long meetingId, Long speakerId,
                                                   MeetingDtos.SpeakerAssignRequest req) {
        Meeting meeting = requireMeeting(userId, meetingId);
        MeetingSpeaker speaker = requireSpeaker(meetingId, speakerId);
        LocalDateTime now = LocalDateTime.now();

        // 1) 拒绝候选 / 取消关联
        if (Boolean.TRUE.equals(req.rejectCandidate()) && req.personId() == null && isBlank(req.newPersonName())) {
            speaker.setPersonId(null);
            speaker.setDisplayLabel(speaker.getAutoLabel());
            speaker.setRecognitionStatus("unassigned");
            speaker.setConfidenceBp(0);
            speaker.setCandidatePersonId(null);
            speaker.setCandidateLabel("");
            speaker.setCandidateScoreBp(0);
            speaker.setCandidatesJson(null);
            speaker.setUpdatedAt(now);
            speakerMapper.updateById(speaker);
            featureMatcher.removeSampleBySpeaker(speakerId);
            return buildMeetingDetail(requireMeeting(userId, meetingId), true);
        }

        MeetingPerson person;
        if (req.personId() != null) {
            person = personMapper.selectOne(new LambdaQueryWrapper<MeetingPerson>()
                    .eq(MeetingPerson::getId, req.personId()).eq(MeetingPerson::getUserId, userId));
            if (person == null) {
                throw new BusinessException(ErrorCode.NOT_FOUND, "人员不存在");
            }
            boolean changed = false;
            if (req.alias() != null) {
                person.setAliasName(clip(cleanText(req.alias()), 120));
                changed = true;
            }
            if (req.notes() != null) {
                person.setNotes(clip(cleanText(req.notes()), 500));
                changed = true;
            }
            if (changed) {
                person.setUpdatedAt(now);
                personMapper.updateById(person);
            }
        } else {
            String newName = cleanText(req.newPersonName());
            if (newName.isEmpty()) {
                newName = cleanText(req.displayName());
            }
            if (newName.isEmpty()) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "请选择已有人员，或填写新人员姓名");
            }
            person = createPersonInternal(userId, newName, req.alias(), req.notes(), null);
        }
        speaker.setPersonId(person.getId());
        speaker.setDisplayLabel(person.getPersonName());
        speaker.setRecognitionStatus("manual");
        speaker.setConfidenceBp(10000);
        speaker.setCandidatePersonId(null);
        speaker.setCandidateLabel("");
        speaker.setCandidateScoreBp(0);
        speaker.setCandidatesJson(null);
        speaker.setUpdatedAt(now);
        speakerMapper.updateById(speaker);

        double[] vector = featureMatcher.decodeVector(speaker.getFeatureJson());
        if (vector != null && "ok".equals(speaker.getFeatureStatus())) {
            featureMatcher.saveSample(userId, person.getId(), meetingId, speakerId, vector,
                    speaker.getFeatureDurationMs() == null ? 0L : speaker.getFeatureDurationMs(), "ok");
        } else {
            featureMatcher.removeSampleBySpeaker(speakerId);
        }
        return buildMeetingDetail(requireMeeting(userId, meetingId), true);
    }

    public MeetingDtos.MeetingDetail mergeSpeakers(Long userId, Long meetingId, Long fromSpeakerId, Long toSpeakerId) {
        if (fromSpeakerId == null || toSpeakerId == null || fromSpeakerId.equals(toSpeakerId)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "请选择两个不同的说话人进行合并");
        }
        requireMeeting(userId, meetingId);
        MeetingSpeaker from = requireSpeaker(meetingId, fromSpeakerId);
        MeetingSpeaker to = requireSpeaker(meetingId, toSpeakerId);
        LocalDateTime now = LocalDateTime.now();
        segmentMapper.update(null, new LambdaUpdateWrapper<MeetingSegment>()
                .eq(MeetingSegment::getMeetingId, meetingId).eq(MeetingSegment::getSpeakerId, fromSpeakerId)
                .set(MeetingSegment::getSpeakerId, toSpeakerId).set(MeetingSegment::getUpdatedAt, now));
        featureMatcher.removeSampleBySpeaker(fromSpeakerId);
        speakerMapper.deleteById(fromSpeakerId);
        refreshSegmentCounts(meetingId, toSpeakerId);
        return buildMeetingDetail(requireMeeting(userId, meetingId), true);
    }

    public MeetingDtos.MeetingDetail updateSegment(Long userId, Long meetingId, Long segmentId,
                                                   MeetingDtos.SegmentUpdateRequest req) {
        requireMeeting(userId, meetingId);
        MeetingSegment segment = segmentMapper.selectOne(new LambdaQueryWrapper<MeetingSegment>()
                .eq(MeetingSegment::getId, segmentId).eq(MeetingSegment::getMeetingId, meetingId)
                .eq(MeetingSegment::getUserId, userId));
        if (segment == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "发言片段不存在");
        }
        LocalDateTime now = LocalDateTime.now();
        if (req.text() != null) {
            String text = clip(cleanText(req.text()), MAX_SEGMENT_TEXT);
            if (text.isEmpty()) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "发言原文不能为空");
            }
            if (!text.equals(segment.getSegmentText())) {
                segment.setSegmentText(text);
                segment.setTextEdited(true);
            }
        }
        if (req.note() != null) {
            segment.setManualNote(clip(cleanTextMultiline(req.note()), MAX_NOTE_TEXT));
        }
        Long previousSpeakerId = segment.getSpeakerId();
        if (req.speakerId() != null && !req.speakerId().equals(previousSpeakerId)) {
            requireSpeaker(meetingId, req.speakerId());
            segment.setSpeakerId(req.speakerId());
        }
        segment.setUpdatedAt(now);
        segmentMapper.updateById(segment);
        if (!segment.getSpeakerId().equals(previousSpeakerId)) {
            refreshSegmentCounts(meetingId, previousSpeakerId);
            refreshSegmentCounts(meetingId, segment.getSpeakerId());
        }
        return buildMeetingDetail(requireMeeting(userId, meetingId), true);
    }

    private void refreshSegmentCounts(Long meetingId, Long speakerId) {
        Long count = segmentMapper.selectCount(new LambdaQueryWrapper<MeetingSegment>()
                .eq(MeetingSegment::getMeetingId, meetingId).eq(MeetingSegment::getSpeakerId, speakerId));
        int value = count == null ? 0 : count.intValue();
        speakerMapper.update(null, new LambdaUpdateWrapper<MeetingSpeaker>()
                .eq(MeetingSpeaker::getId, speakerId).set(MeetingSpeaker::getSegmentCount, value)
                .set(MeetingSpeaker::getUpdatedAt, LocalDateTime.now()));
        if (value == 0) {
            // 没有发言的说话人不再保留特征样本
            featureMatcher.removeSampleBySpeaker(speakerId);
        }
    }

    // ============================================================ 人员库

    public List<MeetingDtos.PersonView> listPersons(Long userId) {
        List<MeetingPerson> persons = personMapper.selectList(new LambdaQueryWrapper<MeetingPerson>()
                .eq(MeetingPerson::getUserId, userId).orderByDesc(MeetingPerson::getUpdatedAt));
        return toPersonViews(userId, persons);
    }

    public MeetingDtos.PersonView createPerson(Long userId, MeetingDtos.PersonRequest req) {
        MeetingPerson person = createPersonInternal(userId, req.name(), req.alias(), req.notes(), req.color());
        return toPersonView(person, 0);
    }

    private MeetingPerson createPersonInternal(Long userId, String rawName, String alias, String notes, String color) {
        String name = cleanText(rawName);
        if (name.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "姓名不能为空");
        }
        name = clip(name, 80);
        Long duplicate = personMapper.selectCount(new LambdaQueryWrapper<MeetingPerson>()
                .eq(MeetingPerson::getUserId, userId).eq(MeetingPerson::getPersonName, name));
        if (duplicate != null && duplicate > 0) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "人员库中已存在同名人员「" + name + "」，可直接选择或修改别名");
        }
        LocalDateTime now = LocalDateTime.now();
        MeetingPerson person = new MeetingPerson();
        person.setUserId(userId);
        person.setPersonName(name);
        person.setAliasName(clip(cleanText(alias), 120));
        person.setNotes(clip(cleanText(notes), 500));
        person.setColor(normalizeColor(color, userId));
        person.setSampleCount(0);
        person.setCreatedAt(now);
        person.setUpdatedAt(now);
        personMapper.insert(person);
        return person;
    }

    public MeetingDtos.PersonView updatePerson(Long userId, Long personId, MeetingDtos.PersonUpdateRequest req) {
        MeetingPerson person = requirePerson(userId, personId);
        LocalDateTime now = LocalDateTime.now();
        boolean nameChanged = false;
        if (req.name() != null) {
            String name = clip(cleanText(req.name()), 80);
            if (name.isEmpty()) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "姓名不能为空");
            }
            if (!name.equals(person.getPersonName())) {
                Long duplicate = personMapper.selectCount(new LambdaQueryWrapper<MeetingPerson>()
                        .eq(MeetingPerson::getUserId, userId).eq(MeetingPerson::getPersonName, name)
                        .ne(MeetingPerson::getId, personId));
                if (duplicate != null && duplicate > 0) {
                    throw new BusinessException(ErrorCode.PARAM_INVALID, "人员库中已存在同名人员「" + name + "」");
                }
                person.setPersonName(name);
                nameChanged = true;
            }
        }
        if (req.alias() != null) {
            person.setAliasName(clip(cleanText(req.alias()), 120));
        }
        if (req.notes() != null) {
            person.setNotes(clip(cleanText(req.notes()), 500));
        }
        if (req.color() != null && !cleanText(req.color()).isEmpty()) {
            person.setColor(normalizeColor(req.color(), userId));
        }
        person.setUpdatedAt(now);
        personMapper.updateById(person);
        if (nameChanged) {
            speakerMapper.update(null, new LambdaUpdateWrapper<MeetingSpeaker>()
                    .eq(MeetingSpeaker::getUserId, userId).eq(MeetingSpeaker::getPersonId, personId)
                    .set(MeetingSpeaker::getDisplayLabel, person.getPersonName())
                    .set(MeetingSpeaker::getUpdatedAt, now));
        }
        return toPersonView(person, countMeetingForPerson(userId, personId));
    }

    public void deletePerson(Long userId, Long personId) {
        MeetingPerson person = requirePerson(userId, personId);
        LocalDateTime now = LocalDateTime.now();
        List<MeetingSpeaker> linked = speakerMapper.selectList(new LambdaQueryWrapper<MeetingSpeaker>()
                .eq(MeetingSpeaker::getUserId, userId).eq(MeetingSpeaker::getPersonId, personId));
        for (MeetingSpeaker speaker : linked) {
            speakerMapper.update(null, new LambdaUpdateWrapper<MeetingSpeaker>()
                    .eq(MeetingSpeaker::getId, speaker.getId())
                    .set(MeetingSpeaker::getPersonId, null)
                    .set(MeetingSpeaker::getDisplayLabel, speaker.getAutoLabel())
                    .set(MeetingSpeaker::getRecognitionStatus, "unassigned")
                    .set(MeetingSpeaker::getConfidenceBp, 0)
                    .set(MeetingSpeaker::getCandidatePersonId, null)
                    .set(MeetingSpeaker::getCandidateLabel, "")
                    .set(MeetingSpeaker::getCandidateScoreBp, 0)
                    .set(MeetingSpeaker::getCandidatesJson, null)
                    .set(MeetingSpeaker::getUpdatedAt, now));
        }
        featureMatcher.removeSamplesByPerson(userId, personId);
        personMapper.deleteById(person.getId());
    }

    private MeetingDtos.PersonView toPersonView(MeetingPerson p, int meetingCount) {
        return new MeetingDtos.PersonView(p.getId(), p.getPersonName(), nullToEmpty(p.getAliasName()),
                nullToEmpty(p.getNotes()), nullToEmpty(p.getColor()),
                p.getSampleCount() == null ? 0 : p.getSampleCount(), meetingCount,
                p.getCreatedAt(), p.getUpdatedAt());
    }

    private List<MeetingDtos.PersonView> toPersonViews(Long userId, List<MeetingPerson> persons) {
        List<MeetingDtos.PersonView> list = new ArrayList<>();
        if (persons.isEmpty()) {
            return list;
        }
        Map<Long, Set<Long>> meetingSets = new HashMap<>();
        List<MeetingFeature> features = featureMapper.selectList(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getUserId, userId).select(MeetingFeature::getPersonId, MeetingFeature::getMeetingId));
        for (MeetingFeature f : features) {
            if (f.getPersonId() != null && f.getMeetingId() != null) {
                meetingSets.computeIfAbsent(f.getPersonId(), k -> new HashSet<>()).add(f.getMeetingId());
            }
        }
        for (MeetingPerson p : persons) {
            list.add(toPersonView(p, meetingSets.getOrDefault(p.getId(), Set.of()).size()));
        }
        return list;
    }

    private int countMeetingForPerson(Long userId, Long personId) {
        List<MeetingFeature> features = featureMapper.selectList(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getUserId, userId).eq(MeetingFeature::getPersonId, personId)
                .select(MeetingFeature::getMeetingId));
        Set<Long> set = new HashSet<>();
        for (MeetingFeature f : features) {
            if (f.getMeetingId() != null) {
                set.add(f.getMeetingId());
            }
        }
        return set.size();
    }

    // ============================================================ 导出

    public MeetingExportService.ExportFile exportMeeting(Long userId, Long meetingId, String format) {
        Meeting meeting = requireMeeting(userId, meetingId);
        MeetingDtos.MeetingDetail detail = buildMeetingDetail(meeting, false);
        return exportService.export(detail, format);
    }

    // ============================================================ 转换与工具

    private MeetingDtos.MeetingView toMeetingView(Meeting m) {
        return new MeetingDtos.MeetingView(m.getId(), m.getTitle(), m.getSourceType(), m.getStatus(),
                nullToEmpty(m.getFileName()), m.getFileSize() == null ? 0L : m.getFileSize(),
                nullToEmpty(m.getContentType()), m.getDurationMs() == null ? 0L : m.getDurationMs(),
                nullToEmpty(m.getStorageProvider()), nullToEmpty(m.getOssBucket()), nullToEmpty(m.getOssKey()),
                nullToEmpty(m.getAsrProvider()), m.getExpectedSpeakers() == null ? 0 : m.getExpectedSpeakers(),
                m.getSpeakerCount() == null ? 0 : m.getSpeakerCount(),
                m.getSegmentCount() == null ? 0 : m.getSegmentCount(),
                m.getTranscriptVersion() == null ? 1 : m.getTranscriptVersion(),
                nullToEmpty(m.getErrorMessage()), nullToEmpty(m.getSummaryStatus()),
                nullToEmpty(m.getSummaryError()), m.getSummarizedAt(), m.getTranscribedAt(),
                m.getCreatedAt(), m.getUpdatedAt());
    }

    private MeetingDtos.MeetingSummaryView parseSummary(String json) {
        if (json == null || json.isBlank()) {
            return null;
        }
        try {
            return objectMapper.readValue(json, MeetingDtos.MeetingSummaryView.class);
        } catch (Exception e) {
            log.warn("parse meeting summary failed: {}", e.getMessage());
            return null;
        }
    }

    private List<MeetingDtos.SpeakerCandidate> parseCandidates(String json) {
        if (json == null || json.isBlank()) {
            return List.of();
        }
        try {
            List<MeetingDtos.SpeakerCandidate> list = objectMapper.readValue(json, new TypeReference<List<MeetingDtos.SpeakerCandidate>>() {
            });
            return list == null ? List.of() : list;
        } catch (Exception e) {
            return List.of();
        }
    }

    private String toJson(Object value) {
        try {
            return objectMapper.writeValueAsString(value);
        } catch (Exception e) {
            log.warn("serialize meeting json failed: {}", e.getMessage());
            return null;
        }
    }

    private Meeting requireMeeting(Long userId, Long meetingId) {
        Meeting meeting = meetingMapper.selectOne(new LambdaQueryWrapper<Meeting>()
                .eq(Meeting::getId, meetingId).eq(Meeting::getUserId, userId));
        if (meeting == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "会议不存在或无权访问");
        }
        return meeting;
    }

    private MeetingSpeaker requireSpeaker(Long meetingId, Long speakerId) {
        MeetingSpeaker speaker = speakerMapper.selectOne(new LambdaQueryWrapper<MeetingSpeaker>()
                .eq(MeetingSpeaker::getId, speakerId).eq(MeetingSpeaker::getMeetingId, meetingId));
        if (speaker == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "会议说话人不存在");
        }
        return speaker;
    }

    private MeetingPerson requirePerson(Long userId, Long personId) {
        MeetingPerson person = personMapper.selectOne(new LambdaQueryWrapper<MeetingPerson>()
                .eq(MeetingPerson::getId, personId).eq(MeetingPerson::getUserId, userId));
        if (person == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "人员不存在");
        }
        return person;
    }

    private int normalizeExpectedSpeakers(Integer value) {
        if (value == null || value < 2) {
            return 0;
        }
        if (value > 20) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "预计说话人数最多填写 20 人");
        }
        return value;
    }

    private String buildObjectKey(Long userId, String fileName, String mime) {
        String prefix = safeTrim(properties.getOss().getKeyPrefix());
        if (prefix.isEmpty()) {
            prefix = "huienglish/meetings";
        }
        prefix = prefix.replaceAll("^/+|/+$", "");
        String ext = extensionOf(fileName, mime);
        return prefix + "/" + userId + "/" + DAY_FMT.format(LocalDateTime.now()) + "/" + UUID.randomUUID().toString().replace("-", "") + ext;
    }

    private static String extensionOf(String fileName, String mime) {
        String lower = fileName.toLowerCase(Locale.ROOT);
        int dot = lower.lastIndexOf('.');
        if (dot >= 0 && dot < lower.length() - 1) {
            String ext = lower.substring(dot);
            if (ext.matches("\\.[a-z0-9]{1,8}")) {
                return ext;
            }
        }
        if (mime.contains("wav")) {
            return ".wav";
        }
        if (mime.contains("mpeg") || mime.contains("mp3")) {
            return ".mp3";
        }
        if (mime.contains("mp4") || mime.contains("m4a")) {
            return ".m4a";
        }
        return ".audio";
    }

    private static String sanitizeFileName(String raw, String contentType) {
        String name = raw == null ? "" : raw.trim();
        name = name.replaceAll("[\\\\/:*?\"<>|\\r\\n]", "_");
        int slash = Math.max(name.lastIndexOf('/'), name.lastIndexOf('\\'));
        if (slash >= 0) {
            name = name.substring(slash + 1);
        }
        if (name.isEmpty() || name.equals(".") || name.equals("..")) {
            name = "meeting-audio" + extensionOf("", contentType == null ? "" : contentType);
        }
        return clip(name, 180);
    }

    private static String normalizeTitle(String rawTitle, String fileName) {
        String title = cleanText(rawTitle);
        if (title.isEmpty()) {
            String base = fileName;
            int dot = base.lastIndexOf('.');
            if (dot > 0) {
                base = base.substring(0, dot);
            }
            title = cleanText(base);
            if (title.isEmpty() || title.equalsIgnoreCase("meeting-audio")) {
                title = "会议 " + TITLE_FMT.format(LocalDateTime.now());
            }
        }
        return clip(title, 160);
    }

    private static String normalizeContentType(String contentType, String fileName) {
        String type = safeTrim(contentType);
        int semicolon = type.indexOf(';');
        if (semicolon >= 0) {
            type = type.substring(0, semicolon).trim();
        }
        if (type.isEmpty() || "application/octet-stream".equalsIgnoreCase(type)) {
            String lower = fileName.toLowerCase(Locale.ROOT);
            if (lower.endsWith(".wav")) {
                return "audio/wav";
            }
            if (lower.endsWith(".mp3")) {
                return "audio/mpeg";
            }
            if (lower.endsWith(".m4a")) {
                return "audio/mp4";
            }
            if (lower.endsWith(".aac")) {
                return "audio/aac";
            }
            if (lower.endsWith(".flac")) {
                return "audio/flac";
            }
            if (lower.endsWith(".ogg")) {
                return "audio/ogg";
            }
            return "application/octet-stream";
        }
        return clip(type, 90);
    }

    private String normalizeColor(String raw, Long userId) {
        String color = safeTrim(raw);
        if (color.matches("#[0-9a-fA-F]{6}")) {
            return color.toUpperCase(Locale.ROOT);
        }
        Long count = personMapper.selectCount(new LambdaQueryWrapper<MeetingPerson>().eq(MeetingPerson::getUserId, userId));
        int index = (int) ((count == null ? 0 : count) % AUTO_PERSON_COLOR_COUNT);
        return PERSON_COLORS[index];
    }

    public static String formatTimestamp(Integer ms) {
        long totalSeconds = Math.max(0L, (ms == null ? 0L : ms) / 1000L);
        long h = totalSeconds / 3600;
        long m = (totalSeconds % 3600) / 60;
        long s = totalSeconds % 60;
        if (h > 0) {
            return String.format("%d:%02d:%02d", h, m, s);
        }
        return String.format("%02d:%02d", m, s);
    }

    private static double round4(double value) {
        return Math.round(value * 10000d) / 10000d;
    }

    private static int toBp(double score) {
        return (int) Math.round(Math.max(0, Math.min(1, score)) * 10000d);
    }

    private static double bpToDouble(Integer bp) {
        return round4((bp == null ? 0 : bp) / 10000d);
    }

    private static String cleanText(String raw) {
        if (raw == null) {
            return "";
        }
        return raw.replace('\u0000', ' ').replaceAll("\\s+", " ").trim();
    }

    private static String cleanTextMultiline(String raw) {
        if (raw == null) {
            return "";
        }
        return raw.replace('\u0000', ' ').replaceAll("[\\t\\x0B\\f\\r]+", " ")
                .replaceAll("\\n{3,}", "\n\n").trim();
    }

    private static String safeTrim(String value) {
        return value == null ? "" : value.trim();
    }

    private static boolean isBlank(String value) {
        return value == null || value.trim().isEmpty();
    }

    private static String nullToEmpty(String value) {
        return value == null ? "" : value;
    }

    private static String clip(String value, int maxLen) {
        if (value == null) {
            return "";
        }
        String v = value.trim();
        return v.length() <= maxLen ? v : v.substring(0, maxLen);
    }

    private static String friendly(Throwable e) {
        return friendly(e == null ? null : e.getMessage());
    }

    private static String friendly(String message) {
        if (message == null || message.isBlank()) {
            return "未知错误";
        }
        String flat = message.replaceAll("\\s+", " ").trim();
        return flat.length() > 240 ? flat.substring(0, 240) : flat;
    }
}
