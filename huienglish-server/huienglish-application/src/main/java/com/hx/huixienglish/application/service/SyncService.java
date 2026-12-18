package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.hx.huixienglish.application.dto.SyncDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.DailyStat;
import com.hx.huixienglish.domain.entity.ReadingProgress;
import com.hx.huixienglish.domain.entity.ReviewLog;
import com.hx.huixienglish.domain.entity.Vocab;
import com.hx.huixienglish.domain.mapper.DailyStatMapper;
import com.hx.huixienglish.domain.mapper.ReadingProgressMapper;
import com.hx.huixienglish.domain.mapper.ReviewLogMapper;
import com.hx.huixienglish.domain.mapper.VocabMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

@Slf4j
@Service
@RequiredArgsConstructor
public class SyncService {

    public static final String T_VOCAB = "hx_vocab";
    public static final String T_REVIEW = "hx_review_log";
    public static final String T_READING = "hx_reading_progress";
    public static final String T_DAILY = "hx_daily_stat";

    private static final int MAX_PUSH_BATCH = 200;
    private static final int DEFAULT_PULL_LIMIT = 200;
    private static final int MAX_PULL_LIMIT = 500;

    private final VocabMapper vocabMapper;
    private final ReviewLogMapper reviewLogMapper;
    private final ReadingProgressMapper readingProgressMapper;
    private final DailyStatMapper dailyStatMapper;

    // ------------------------------------------------------------------ pull

    public SyncDtos.PullResponse pull(Long userId, String cursor, Integer limitParam) {
        int limit = limitParam == null ? DEFAULT_PULL_LIMIT : Math.max(1, Math.min(limitParam, MAX_PULL_LIMIT));
        Cursor c = decodeCursor(cursor);
        int fetch = limit + 1;

        List<Node> nodes = new ArrayList<>();
        appendVocab(nodes, userId, c, fetch);
        appendReview(nodes, userId, c, fetch);
        appendReading(nodes, userId, c, fetch);
        appendDaily(nodes, userId, c, fetch);

        nodes.sort(Comparator.comparingLong(Node::timeMs).thenComparingLong(Node::id).thenComparing(Node::table));
        boolean hasMore = nodes.size() > limit;
        List<Node> page = hasMore ? nodes.subList(0, limit) : nodes;
        List<SyncDtos.ChangeItem> changes = new ArrayList<>(page.size());
        for (Node node : page) {
            changes.add(node.item());
        }
        String nextCursor;
        if (page.isEmpty()) {
            nextCursor = encodeCursor(c);
        } else {
            Node last = page.get(page.size() - 1);
            nextCursor = encodeCursor(new Cursor(last.timeMs(), last.id()));
        }
        return new SyncDtos.PullResponse(nextCursor, hasMore, changes);
    }

    private void appendVocab(List<Node> nodes, Long userId, Cursor c, int fetch) {
        List<Vocab> rows = vocabMapper.selectList(new LambdaQueryWrapper<Vocab>()
                .eq(Vocab::getUserId, userId)
                .ge(Vocab::getUpdatedAt, c.time())
                .orderByAsc(Vocab::getUpdatedAt, Vocab::getId)
                .last("LIMIT " + fetch));
        for (Vocab v : rows) {
            if (after(v.getUpdatedAt(), v.getId(), c)) {
                nodes.add(new Node(T_VOCAB, millis(v.getUpdatedAt()), v.getId(), new SyncDtos.ChangeItem(T_VOCAB, vocabMap(v))));
            }
        }
    }

    private void appendReview(List<Node> nodes, Long userId, Cursor c, int fetch) {
        List<ReviewLog> rows = reviewLogMapper.selectList(new LambdaQueryWrapper<ReviewLog>()
                .eq(ReviewLog::getUserId, userId)
                .ge(ReviewLog::getCreatedAt, c.time())
                .orderByAsc(ReviewLog::getCreatedAt, ReviewLog::getId)
                .last("LIMIT " + fetch));
        for (ReviewLog r : rows) {
            if (after(r.getCreatedAt(), r.getId(), c)) {
                nodes.add(new Node(T_REVIEW, millis(r.getCreatedAt()), r.getId(), new SyncDtos.ChangeItem(T_REVIEW, reviewMap(r))));
            }
        }
    }

    private void appendReading(List<Node> nodes, Long userId, Cursor c, int fetch) {
        List<ReadingProgress> rows = readingProgressMapper.selectList(new LambdaQueryWrapper<ReadingProgress>()
                .eq(ReadingProgress::getUserId, userId)
                .ge(ReadingProgress::getUpdatedAt, c.time())
                .orderByAsc(ReadingProgress::getUpdatedAt, ReadingProgress::getId)
                .last("LIMIT " + fetch));
        for (ReadingProgress p : rows) {
            if (after(p.getUpdatedAt(), p.getId(), c)) {
                nodes.add(new Node(T_READING, millis(p.getUpdatedAt()), p.getId(), new SyncDtos.ChangeItem(T_READING, readingMap(p))));
            }
        }
    }

    private void appendDaily(List<Node> nodes, Long userId, Cursor c, int fetch) {
        List<DailyStat> rows = dailyStatMapper.selectList(new LambdaQueryWrapper<DailyStat>()
                .eq(DailyStat::getUserId, userId)
                .ge(DailyStat::getUpdatedAt, c.time())
                .orderByAsc(DailyStat::getUpdatedAt, DailyStat::getId)
                .last("LIMIT " + fetch));
        for (DailyStat s : rows) {
            if (after(s.getUpdatedAt(), s.getId(), c)) {
                nodes.add(new Node(T_DAILY, millis(s.getUpdatedAt()), s.getId(), new SyncDtos.ChangeItem(T_DAILY, dailyMap(s))));
            }
        }
    }

    private static boolean after(LocalDateTime time, Long id, Cursor c) {
        if (time == null) {
            return false;
        }
        long ms = millis(time);
        return ms > c.millis() || (ms == c.millis() && id != null && id > c.id());
    }

    // ------------------------------------------------------------------ push

    public SyncDtos.PushResponse push(Long userId, SyncDtos.PushRequest req) {
        if (req == null || req.changes() == null) {
            return new SyncDtos.PushResponse(List.of());
        }
        if (req.changes().size() > MAX_PUSH_BATCH) {
            throw new BusinessException(ErrorCode.SYNC_BATCH_TOO_LARGE);
        }
        List<SyncDtos.PushResult> results = new ArrayList<>();
        int index = 0;
        for (SyncDtos.PushItem item : req.changes()) {
            results.add(applyOne(userId, index++, item));
        }
        return new SyncDtos.PushResponse(results);
    }

    private SyncDtos.PushResult applyOne(Long userId, int index, SyncDtos.PushItem item) {
        if (item == null || item.table() == null || item.data() == null) {
            return new SyncDtos.PushResult(index, item == null ? "" : String.valueOf(item.table()), "ignored", null, "invalid_payload");
        }
        try {
            return switch (item.table()) {
                case T_VOCAB -> applyVocab(userId, index, item.data());
                case T_REVIEW -> applyReview(userId, index, item.data());
                case T_READING -> applyReading(userId, index, item.data());
                case T_DAILY -> applyDaily(userId, index, item.data());
                default -> new SyncDtos.PushResult(index, item.table(), "ignored", null, "unsupported_table");
            };
        } catch (BusinessException e) {
            return new SyncDtos.PushResult(index, item.table(), "invalid", null, e.getMessage());
        } catch (Exception e) {
            log.warn("sync push item failed table={} index={}", item.table(), index, e);
            return new SyncDtos.PushResult(index, item.table(), "invalid", null, "invalid_payload");
        }
    }

    private SyncDtos.PushResult applyVocab(Long userId, int index, Map<String, Object> d) {
        Long wordId = toLong(d.get("wordId"));
        if (wordId == null) {
            return new SyncDtos.PushResult(index, T_VOCAB, "invalid", null, "wordId_required");
        }
        LocalDateTime incomingUpdated = toDateTime(d.get("updatedAt"), LocalDateTime.now());
        Vocab existing = vocabMapper.selectOne(new LambdaQueryWrapper<Vocab>()
                .eq(Vocab::getUserId, userId).eq(Vocab::getWordId, wordId));
        LocalDateTime incomingAdded = toDateTime(d.get("addedAt"), incomingUpdated);
        if (existing == null) {
            Vocab v = new Vocab();
            v.setUserId(userId);
            v.setWordId(wordId);
            v.setClientUuid(str(d.get("clientUuid"), ""));
            v.setLearnStatus(defaultLearnStatus(str(d.get("learnStatus"), "learning"), d.containsKey("deletedAt")));
            v.setEaseFactor(decimal(d.get("easeFactor"), "2.50"));
            v.setIntervalDays(intVal(d.get("intervalDays"), 0));
            v.setDueAt(toDateTime(d.get("dueAt"), incomingAdded));
            v.setReviewCount(intVal(d.get("reviewCount"), 0));
            v.setLapseCount(intVal(d.get("lapseCount"), 0));
            v.setMasteredAt(toDateTime(d.get("masteredAt"), null));
            v.setAddedAt(incomingAdded);
            v.setSourceChannel(str(d.get("sourceChannel"), "manual"));
            v.setContextSentence(strOrNull(d.get("contextSentence")));
            v.setSceneId(toLong(d.get("sceneId")));
            v.setNote(str(d.get("note"), ""));
            v.setRev(toLongOr(d.get("rev"), 1L));
            v.setDeletedAt(toDateTime(d.get("deletedAt"), null));
            v.setCreatedAt(incomingAdded);
            v.setUpdatedAt(incomingUpdated);
            vocabMapper.insert(v);
            return new SyncDtos.PushResult(index, T_VOCAB, "applied", millis(incomingUpdated), null);
        }
        if (incomingUpdated.isBefore(existing.getUpdatedAt())) {
            return new SyncDtos.PushResult(index, T_VOCAB, "conflict", millis(existing.getUpdatedAt()), "server_newer");
        }
        existing.setClientUuid(str(d.get("clientUuid"), existing.getClientUuid()));
        existing.setLearnStatus(defaultLearnStatus(str(d.get("learnStatus"), existing.getLearnStatus()), d.containsKey("deletedAt")));
        existing.setEaseFactor(decimal(d.get("easeFactor"), existing.getEaseFactor().toPlainString()));
        existing.setIntervalDays(intVal(d.get("intervalDays"), existing.getIntervalDays()));
        existing.setDueAt(toDateTime(d.get("dueAt"), existing.getDueAt()));
        existing.setReviewCount(intVal(d.get("reviewCount"), existing.getReviewCount()));
        existing.setLapseCount(intVal(d.get("lapseCount"), existing.getLapseCount()));
        existing.setMasteredAt(toDateTime(d.get("masteredAt"), existing.getMasteredAt()));
        existing.setAddedAt(incomingAdded.isBefore(existing.getAddedAt()) ? incomingAdded : existing.getAddedAt());
        existing.setSourceChannel(str(d.get("sourceChannel"), existing.getSourceChannel()));
        existing.setContextSentence(d.containsKey("contextSentence") ? strOrNull(d.get("contextSentence")) : existing.getContextSentence());
        existing.setSceneId(d.containsKey("sceneId") ? toLong(d.get("sceneId")) : existing.getSceneId());
        existing.setNote(str(d.get("note"), existing.getNote()));
        existing.setRev(Math.max(existing.getRev() == null ? 0 : existing.getRev(), toLongOr(d.get("rev"), 0L)) + 1);
        existing.setDeletedAt(toDateTime(d.get("deletedAt"), null));
        existing.setUpdatedAt(incomingUpdated);
        vocabMapper.updateById(existing);
        return new SyncDtos.PushResult(index, T_VOCAB, "applied", millis(incomingUpdated), null);
    }

    private SyncDtos.PushResult applyReview(Long userId, int index, Map<String, Object> d) {
        String clientUuid = str(d.get("clientUuid"), "");
        Long wordId = toLong(d.get("wordId"));
        if (clientUuid.isBlank() || wordId == null) {
            return new SyncDtos.PushResult(index, T_REVIEW, "invalid", null, "clientUuid_and_wordId_required");
        }
        ReviewLog existing = reviewLogMapper.selectOne(new LambdaQueryWrapper<ReviewLog>()
                .eq(ReviewLog::getUserId, userId).eq(ReviewLog::getClientUuid, clientUuid));
        if (existing != null) {
            return new SyncDtos.PushResult(index, T_REVIEW, "duplicate", millis(existing.getCreatedAt()), null);
        }
        LocalDateTime reviewedAt = toDateTime(d.get("reviewedAt"), LocalDateTime.now());
        ReviewLog r = new ReviewLog();
        r.setUserId(userId);
        r.setWordId(wordId);
        r.setClientUuid(clientUuid);
        r.setReviewGrade(Math.max(0, Math.min(5, intVal(d.get("reviewGrade"), 0))));
        r.setReviewMode(str(d.get("reviewMode"), "flashcard"));
        r.setDurationMs(Math.max(0, intVal(d.get("durationMs"), 0)));
        r.setReviewedAt(reviewedAt);
        r.setCreatedAt(LocalDateTime.now());
        reviewLogMapper.insert(r);
        return new SyncDtos.PushResult(index, T_REVIEW, "applied", millis(r.getCreatedAt()), null);
    }

    private SyncDtos.PushResult applyReading(Long userId, int index, Map<String, Object> d) {
        Long articleId = toLong(d.get("articleId"));
        if (articleId == null) {
            return new SyncDtos.PushResult(index, T_READING, "invalid", null, "articleId_required");
        }
        LocalDateTime incomingUpdated = toDateTime(d.get("updatedAt"), LocalDateTime.now());
        ReadingProgress existing = readingProgressMapper.selectOne(new LambdaQueryWrapper<ReadingProgress>()
                .eq(ReadingProgress::getUserId, userId).eq(ReadingProgress::getArticleId, articleId));
        BigDecimal incomingPercent = clampPercent(decimal(d.get("percent"), "0"));
        Integer incomingParagraph = intVal(d.get("paragraphIndex"), 0);
        LocalDateTime incomingFinished = toDateTime(d.get("finishedAt"), null);
        if (existing == null) {
            ReadingProgress p = new ReadingProgress();
            p.setUserId(userId);
            p.setArticleId(articleId);
            p.setParagraphIndex(incomingParagraph);
            p.setPercent(incomingPercent);
            p.setFinishedAt(incomingFinished);
            p.setRev(toLongOr(d.get("rev"), 1L));
            p.setCreatedAt(incomingUpdated);
            p.setUpdatedAt(incomingUpdated);
            readingProgressMapper.insert(p);
            return new SyncDtos.PushResult(index, T_READING, "applied", millis(incomingUpdated), null);
        }
        if (incomingUpdated.isBefore(existing.getUpdatedAt())) {
            if (incomingPercent.compareTo(existing.getPercent()) > 0) {
                existing.setPercent(incomingPercent);
                existing.setUpdatedAt(incomingUpdated);
                existing.setRev((existing.getRev() == null ? 0 : existing.getRev()) + 1);
                readingProgressMapper.updateById(existing);
            }
            return new SyncDtos.PushResult(index, T_READING, "conflict", millis(existing.getUpdatedAt()), "server_newer");
        }
        if (incomingPercent.compareTo(existing.getPercent()) > 0) {
            existing.setPercent(incomingPercent);
        }
        existing.setParagraphIndex(incomingParagraph);
        if (incomingFinished != null) {
            existing.setFinishedAt(incomingFinished);
        }
        existing.setRev((existing.getRev() == null ? 0 : existing.getRev()) + 1);
        existing.setUpdatedAt(incomingUpdated);
        readingProgressMapper.updateById(existing);
        return new SyncDtos.PushResult(index, T_READING, "applied", millis(incomingUpdated), null);
    }

    private SyncDtos.PushResult applyDaily(Long userId, int index, Map<String, Object> d) {
        LocalDate statDate;
        try {
            statDate = LocalDate.parse(str(d.get("statDate"), ""));
        } catch (Exception e) {
            return new SyncDtos.PushResult(index, T_DAILY, "invalid", null, "statDate_invalid");
        }
        LocalDateTime incomingUpdated = toDateTime(d.get("updatedAt"), LocalDateTime.now());
        DailyStat existing = dailyStatMapper.selectOne(new LambdaQueryWrapper<DailyStat>()
                .eq(DailyStat::getUserId, userId).eq(DailyStat::getStatDate, statDate));
        if (existing == null) {
            DailyStat s = new DailyStat();
            s.setUserId(userId);
            s.setStatDate(statDate);
            s.setNewWordCount(Math.max(0, intVal(d.get("newWordCount"), 0)));
            s.setReviewWordCount(Math.max(0, intVal(d.get("reviewWordCount"), 0)));
            s.setCorrectWordCount(Math.max(0, intVal(d.get("correctWordCount"), 0)));
            s.setDurationSeconds(Math.max(0, intVal(d.get("durationSeconds"), 0)));
            s.setWordClickCount(Math.max(0, intVal(d.get("wordClickCount"), 0)));
            s.setAiExampleCount(Math.max(0, intVal(d.get("aiExampleCount"), 0)));
            s.setAiArticleCount(Math.max(0, intVal(d.get("aiArticleCount"), 0)));
            s.setTranslateCount(Math.max(0, intVal(d.get("translateCount"), 0)));
            s.setTipReadCount(Math.max(0, intVal(d.get("tipReadCount"), 0)));
            s.setPracticeCount(Math.max(0, intVal(d.get("practiceCount"), 0)));
            s.setPracticeCorrectCount(Math.max(0, intVal(d.get("practiceCorrectCount"), 0)));
            s.setCreatedAt(incomingUpdated);
            s.setUpdatedAt(incomingUpdated);
            dailyStatMapper.insert(s);
            return new SyncDtos.PushResult(index, T_DAILY, "applied", millis(incomingUpdated), null);
        }
        if (incomingUpdated.isBefore(existing.getUpdatedAt())) {
            return new SyncDtos.PushResult(index, T_DAILY, "conflict", millis(existing.getUpdatedAt()), "server_newer");
        }
        // 多设备取较大值，避免覆盖另一端的进度
        existing.setNewWordCount(Math.max(existing.getNewWordCount(), Math.max(0, intVal(d.get("newWordCount"), 0))));
        existing.setReviewWordCount(Math.max(existing.getReviewWordCount(), Math.max(0, intVal(d.get("reviewWordCount"), 0))));
        existing.setCorrectWordCount(Math.max(existing.getCorrectWordCount(), Math.max(0, intVal(d.get("correctWordCount"), 0))));
        existing.setDurationSeconds(Math.max(existing.getDurationSeconds(), Math.max(0, intVal(d.get("durationSeconds"), 0))));
        existing.setWordClickCount(Math.max(nvl(existing.getWordClickCount()), Math.max(0, intVal(d.get("wordClickCount"), 0))));
        existing.setAiExampleCount(Math.max(nvl(existing.getAiExampleCount()), Math.max(0, intVal(d.get("aiExampleCount"), 0))));
        existing.setAiArticleCount(Math.max(nvl(existing.getAiArticleCount()), Math.max(0, intVal(d.get("aiArticleCount"), 0))));
        existing.setTranslateCount(Math.max(nvl(existing.getTranslateCount()), Math.max(0, intVal(d.get("translateCount"), 0))));
        existing.setTipReadCount(Math.max(nvl(existing.getTipReadCount()), Math.max(0, intVal(d.get("tipReadCount"), 0))));
        existing.setPracticeCount(Math.max(nvl(existing.getPracticeCount()), Math.max(0, intVal(d.get("practiceCount"), 0))));
        existing.setPracticeCorrectCount(Math.max(nvl(existing.getPracticeCorrectCount()), Math.max(0, intVal(d.get("practiceCorrectCount"), 0))));
        existing.setUpdatedAt(incomingUpdated);
        dailyStatMapper.updateById(existing);
        return new SyncDtos.PushResult(index, T_DAILY, "applied", millis(incomingUpdated), null);
    }

    // ------------------------------------------------------------------ mapping

    private Map<String, Object> vocabMap(Vocab v) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", v.getId());
        m.put("wordId", v.getWordId());
        m.put("clientUuid", v.getClientUuid());
        m.put("learnStatus", v.getLearnStatus());
        m.put("easeFactor", v.getEaseFactor() == null ? 2.5 : v.getEaseFactor().doubleValue());
        m.put("intervalDays", v.getIntervalDays());
        m.put("dueAt", timeOrNull(v.getDueAt()));
        m.put("reviewCount", v.getReviewCount());
        m.put("lapseCount", v.getLapseCount());
        m.put("masteredAt", timeOrNull(v.getMasteredAt()));
        m.put("addedAt", timeOrNull(v.getAddedAt()));
        m.put("sourceChannel", v.getSourceChannel());
        m.put("contextSentence", v.getContextSentence());
        m.put("sceneId", v.getSceneId());
        m.put("note", v.getNote());
        m.put("rev", v.getRev());
        m.put("deletedAt", timeOrNull(v.getDeletedAt()));
        m.put("createdAt", timeOrNull(v.getCreatedAt()));
        m.put("updatedAt", timeOrNull(v.getUpdatedAt()));
        return m;
    }

    private Map<String, Object> reviewMap(ReviewLog r) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", r.getId());
        m.put("wordId", r.getWordId());
        m.put("clientUuid", r.getClientUuid());
        m.put("reviewGrade", r.getReviewGrade());
        m.put("reviewMode", r.getReviewMode());
        m.put("durationMs", r.getDurationMs());
        m.put("reviewedAt", timeOrNull(r.getReviewedAt()));
        m.put("createdAt", timeOrNull(r.getCreatedAt()));
        m.put("updatedAt", timeOrNull(r.getCreatedAt()));
        return m;
    }

    private Map<String, Object> readingMap(ReadingProgress p) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", p.getId());
        m.put("articleId", p.getArticleId());
        m.put("paragraphIndex", p.getParagraphIndex());
        m.put("percent", p.getPercent() == null ? 0 : p.getPercent().doubleValue());
        m.put("finishedAt", timeOrNull(p.getFinishedAt()));
        m.put("rev", p.getRev());
        m.put("createdAt", timeOrNull(p.getCreatedAt()));
        m.put("updatedAt", timeOrNull(p.getUpdatedAt()));
        return m;
    }

    private Map<String, Object> dailyMap(DailyStat s) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", s.getId());
        m.put("statDate", s.getStatDate().toString());
        m.put("newWordCount", s.getNewWordCount());
        m.put("reviewWordCount", s.getReviewWordCount());
        m.put("correctWordCount", s.getCorrectWordCount());
        m.put("durationSeconds", s.getDurationSeconds());
        m.put("wordClickCount", nvl(s.getWordClickCount()));
        m.put("aiExampleCount", nvl(s.getAiExampleCount()));
        m.put("aiArticleCount", nvl(s.getAiArticleCount()));
        m.put("translateCount", nvl(s.getTranslateCount()));
        m.put("tipReadCount", nvl(s.getTipReadCount()));
        m.put("practiceCount", nvl(s.getPracticeCount()));
        m.put("practiceCorrectCount", nvl(s.getPracticeCorrectCount()));
        m.put("createdAt", timeOrNull(s.getCreatedAt()));
        m.put("updatedAt", timeOrNull(s.getUpdatedAt()));
        return m;
    }

    // ------------------------------------------------------------------ helpers

    private record Node(String table, long timeMs, long id, SyncDtos.ChangeItem item) {
    }

    private record Cursor(long millis, long id) {
        LocalDateTime time() {
            return LocalDateTime.ofInstant(Instant.ofEpochMilli(millis), ZoneId.systemDefault());
        }
    }

    private static Cursor decodeCursor(String cursor) {
        if (cursor == null || cursor.isBlank()) {
            return new Cursor(0L, 0L);
        }
        try {
            String raw = new String(Base64.getUrlDecoder().decode(cursor), StandardCharsets.UTF_8);
            String[] parts = raw.split(":");
            return new Cursor(Long.parseLong(parts[0]), Long.parseLong(parts[1]));
        } catch (Exception e) {
            throw new BusinessException(ErrorCode.SYNC_CURSOR_INVALID);
        }
    }

    private static String encodeCursor(Cursor c) {
        return Base64.getUrlEncoder().withoutPadding()
                .encodeToString((c.millis() + ":" + c.id()).getBytes(StandardCharsets.UTF_8));
    }

    private static long millis(LocalDateTime time) {
        return time.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli();
    }

    private static Long timeOrNull(LocalDateTime time) {
        return time == null ? null : millis(time);
    }

    private static LocalDateTime toDateTime(Object v, LocalDateTime fallback) {
        if (v == null) {
            return fallback;
        }
        if (v instanceof Number n) {
            long ms = n.longValue();
            if (ms <= 0) {
                return fallback;
            }
            return LocalDateTime.ofInstant(Instant.ofEpochMilli(ms), ZoneId.systemDefault());
        }
        String s = String.valueOf(v).trim();
        if (s.isEmpty() || "null".equalsIgnoreCase(s)) {
            return fallback;
        }
        try {
            return LocalDateTime.ofInstant(Instant.ofEpochMilli(Long.parseLong(s)), ZoneId.systemDefault());
        } catch (NumberFormatException ignored) {
            try {
                return LocalDateTime.parse(s);
            } catch (Exception e) {
                return fallback;
            }
        }
    }

    private static String str(Object v, String fallback) {
        if (v == null) {
            return fallback;
        }
        return String.valueOf(v);
    }

    private static String strOrNull(Object v) {
        if (v == null) {
            return null;
        }
        String s = String.valueOf(v);
        return s.isEmpty() ? null : s;
    }

    private static Long toLong(Object v) {
        if (v == null) {
            return null;
        }
        if (v instanceof Number n) {
            return n.longValue();
        }
        try {
            String s = String.valueOf(v).trim();
            return s.isEmpty() ? null : Long.parseLong(s);
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static long toLongOr(Object v, long fallback) {
        Long l = toLong(v);
        return l == null ? fallback : l;
    }

    private static int intVal(Object v, int fallback) {
        Long l = toLong(v);
        return l == null ? fallback : l.intValue();
    }

    private static BigDecimal decimal(Object v, String fallback) {
        try {
            BigDecimal bd = v == null ? new BigDecimal(fallback) : new BigDecimal(String.valueOf(v));
            return bd.setScale(2, RoundingMode.HALF_UP);
        } catch (Exception e) {
            return new BigDecimal(fallback).setScale(2, RoundingMode.HALF_UP);
        }
    }

    private static BigDecimal clampPercent(BigDecimal percent) {
        if (percent.compareTo(BigDecimal.ZERO) < 0) {
            return BigDecimal.ZERO.setScale(2);
        }
        BigDecimal max = new BigDecimal("100");
        return percent.compareTo(max) > 0 ? max.setScale(2) : percent;
    }

    private static int nvl(Integer v) {
        return v == null ? 0 : v;
    }

    private static String defaultLearnStatus(String status, boolean hasDeleted) {
        if (hasDeleted) {
            return status == null || status.isBlank() ? "learning" : status;
        }
        return status == null || status.isBlank() ? "learning" : status;
    }
}
