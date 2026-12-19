package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.ReportDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.DailyStat;
import com.hx.huixienglish.domain.entity.ReviewLog;
import com.hx.huixienglish.domain.entity.Vocab;
import com.hx.huixienglish.domain.mapper.DailyStatMapper;
import com.hx.huixienglish.domain.mapper.ReviewLogMapper;
import com.hx.huixienglish.domain.mapper.VocabMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.YearMonth;
import java.time.temporal.IsoFields;
import java.time.temporal.TemporalAdjusters;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

@Slf4j
@Service
@RequiredArgsConstructor
public class ReportService {

    private static final Set<String> PERIODS = Set.of("day", "week", "month", "year");

    private final DailyStatMapper dailyStatMapper;
    private final VocabMapper vocabMapper;
    private final ReviewLogMapper reviewLogMapper;
    private final JdbcTemplate jdbcTemplate;
    private final ObjectMapper objectMapper;

    public ReportDtos.ReportResponse summary(Long userId, String period, String dateStr) {
        String p = period == null ? "" : period.toLowerCase();
        if (!PERIODS.contains(p)) {
            throw new BusinessException(ErrorCode.REPORT_PERIOD_INVALID);
        }
        LocalDate baseDate = parseDate(dateStr);
        Range range = resolveRange(p, baseDate);
        Map<String, Object> cached = readSnapshot(p, userId, range.periodKey());
        if (cached != null && isCurrentPayload(cached)) {
            return new ReportDtos.ReportResponse(p, range.periodKey(), range.start(), range.end(),
                    LocalDateTime.now(), cached);
        }
        ReportDtos.ReportResponse computed = compute(userId, p, range);
        saveSnapshot(p, userId, range.periodKey(), computed.payload());
        return computed;
    }

    /** 供 Quartz 定时任务预生成：所有启用用户 */
    public int generateForAllUsers(String period, LocalDate baseDate) {
        String p = period == null ? "" : period.toLowerCase();
        if (!PERIODS.contains(p)) {
            throw new BusinessException(ErrorCode.REPORT_PERIOD_INVALID);
        }
        Range range = resolveRange(p, baseDate == null ? LocalDate.now() : baseDate);
        List<Long> userIds = jdbcTemplate.queryForList(
                "SELECT id FROM hx_user WHERE is_active = 1 AND deleted_at IS NULL", Long.class);
        int ok = 0;
        for (Long userId : userIds) {
            try {
                ReportDtos.ReportResponse report = compute(userId, p, range);
                saveSnapshot(p, userId, range.periodKey(), report.payload());
                ok++;
            } catch (Exception e) {
                log.warn("generate report failed userId={} period={} key={}", userId, p, range.periodKey(), e);
            }
        }
        return ok;
    }

    // ------------------------------------------------------------------ 计算

    private ReportDtos.ReportResponse compute(Long userId, String period, Range range) {
        LocalDate start = range.start();
        LocalDate end = range.end();
        LocalDateTime rangeStart = start.atStartOfDay();
        LocalDateTime rangeEndExclusive = end.plusDays(1).atStartOfDay();

        // 日聚合
        List<DailyStat> stats = dailyStatMapper.selectList(new LambdaQueryWrapper<DailyStat>()
                .eq(DailyStat::getUserId, userId)
                .ge(DailyStat::getStatDate, start)
                .le(DailyStat::getStatDate, end)
                .orderByAsc(DailyStat::getStatDate));
        Map<LocalDate, DailyStat> statByDate = new LinkedHashMap<>();
        for (DailyStat s : stats) {
            statByDate.put(s.getStatDate(), s);
        }

        // 新学单词：以 hx_vocab.added_at 为准
        Long newWordCount = vocabMapper.selectCount(new LambdaQueryWrapper<Vocab>()
                .eq(Vocab::getUserId, userId)
                .isNull(Vocab::getDeletedAt)
                .ge(Vocab::getAddedAt, rangeStart)
                .lt(Vocab::getAddedAt, rangeEndExclusive));

        // 复习：以 hx_review_log 为准
        List<ReviewLog> reviews = reviewLogMapper.selectList(new LambdaQueryWrapper<ReviewLog>()
                .eq(ReviewLog::getUserId, userId)
                .ge(ReviewLog::getReviewedAt, rangeStart)
                .lt(ReviewLog::getReviewedAt, rangeEndExclusive));
        int reviewWordCount = reviews.size();
        int correctWordCount = 0;
        for (ReviewLog r : reviews) {
            if (r.getReviewGrade() != null && r.getReviewGrade() >= 4) {
                correctWordCount++;
            }
        }
        double correctRate = reviewWordCount == 0 ? 0.0
                : Math.round((correctWordCount * 100.0 / reviewWordCount) * 100) / 100.0;

        int durationSeconds = 0;
        int wordClickCount = 0;
        int syncedAiExampleCount = 0;
        int syncedAiArticleCount = 0;
        int syncedAiTranslateCount = 0;
        int syncedTipReadCount = 0;
        int syncedPracticeCount = 0;
        int syncedPracticeCorrectCount = 0;
        List<ReportDtos.DailyPoint> dailyPoints = new ArrayList<>();
        int activeDayCount = 0;
        int checkInDayCount = 0;
        LocalDate cursor = start;
        while (!cursor.isAfter(end)) {
            DailyStat s = statByDate.get(cursor);
            int newCnt = s == null ? 0 : nvl(s.getNewWordCount());
            int reviewCnt = s == null ? 0 : nvl(s.getReviewWordCount());
            int correctCnt = s == null ? 0 : nvl(s.getCorrectWordCount());
            int duration = s == null ? 0 : nvl(s.getDurationSeconds());
            int clicks = s == null ? 0 : nvl(s.getWordClickCount());
            dailyPoints.add(new ReportDtos.DailyPoint(cursor, newCnt, reviewCnt, correctCnt, duration));
            if (newCnt > 0 || reviewCnt > 0 || duration > 0) {
                activeDayCount++;
            }
            if (isCheckIn(duration, reviewCnt)) {
                checkInDayCount++;
            }
            durationSeconds += duration;
            wordClickCount += clicks;
            if (s != null) {
                syncedAiExampleCount += nvl(s.getAiExampleCount());
                syncedAiArticleCount += nvl(s.getAiArticleCount());
                syncedAiTranslateCount += nvl(s.getTranslateCount());
                syncedTipReadCount += nvl(s.getTipReadCount());
                syncedPracticeCount += nvl(s.getPracticeCount());
                syncedPracticeCorrectCount += nvl(s.getPracticeCorrectCount());
            }
            cursor = cursor.plusDays(1);
        }

        // 连续打卡：从今天或周期结束日往回数
        LocalDate streakCursor = end.isAfter(LocalDate.now()) ? LocalDate.now() : end;
        List<DailyStat> streakStats = dailyStatMapper.selectList(new LambdaQueryWrapper<DailyStat>()
                .eq(DailyStat::getUserId, userId)
                .ge(DailyStat::getStatDate, streakCursor.minusDays(365))
                .le(DailyStat::getStatDate, streakCursor));
        Map<LocalDate, DailyStat> streakMap = new LinkedHashMap<>();
        for (DailyStat s : streakStats) {
            streakMap.put(s.getStatDate(), s);
        }
        int streakDays = 0;
        while (streakMap.containsKey(streakCursor)) {
            DailyStat s = streakMap.get(streakCursor);
            if (!isCheckIn(nvl(s.getDurationSeconds()), nvl(s.getReviewWordCount()))) {
                break;
            }
            streakDays++;
            streakCursor = streakCursor.minusDays(1);
        }

        Long totalWordCount = vocabMapper.selectCount(new LambdaQueryWrapper<Vocab>()
                .eq(Vocab::getUserId, userId).isNull(Vocab::getDeletedAt));
        Long masteredWordCount = vocabMapper.selectCount(new LambdaQueryWrapper<Vocab>()
                .eq(Vocab::getUserId, userId).isNull(Vocab::getDeletedAt)
                .eq(Vocab::getLearnStatus, "mastered"));
        Long masteredInPeriod = vocabMapper.selectCount(new LambdaQueryWrapper<Vocab>()
                .eq(Vocab::getUserId, userId).isNull(Vocab::getDeletedAt)
                .eq(Vocab::getLearnStatus, "mastered")
                .ge(Vocab::getMasteredAt, rangeStart).lt(Vocab::getMasteredAt, rangeEndExclusive));

        // AI 学习行为统计：AI 文章（落库文章表）/ AI 例句、全文翻译、联想词网（AI 用量流水）
        int aiArticleCount = queryInt(
                "SELECT COUNT(*) FROM hx_article WHERE user_id = ? AND article_source = 'ai' "
                        + "AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int aiExampleBatchCount = queryInt(
                "SELECT COUNT(*) FROM hx_ai_usage WHERE user_id = ? AND usage_scene = 'word_examples' "
                        + "AND is_ok = 1 AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int aiExampleCount = queryInt(
                "SELECT COALESCE(SUM(item_count), 0) FROM hx_ai_usage WHERE user_id = ? "
                        + "AND usage_scene = 'word_examples' AND is_ok = 1 "
                        + "AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int aiTranslateCount = queryInt(
                "SELECT COUNT(*) FROM hx_ai_usage WHERE user_id = ? AND usage_scene = 'article_translate' "
                        + "AND is_ok = 1 AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int aiAssocCount = queryInt(
                "SELECT COUNT(*) FROM hx_ai_usage WHERE user_id = ? AND usage_scene = 'word_assoc' "
                        + "AND is_ok = 1 AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int aiSceneCount = queryInt(
                "SELECT COALESCE(SUM(item_count), 0) FROM hx_ai_usage WHERE user_id = ? "
                        + "AND usage_scene = 'scene_words' AND is_ok = 1 "
                        + "AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int aiCallCount = queryInt(
                "SELECT COUNT(*) FROM hx_ai_usage WHERE user_id = ? AND is_ok = 1 "
                        + "AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        long aiTokenCount = queryLong(
                "SELECT COALESCE(SUM(prompt_tokens + completion_tokens), 0) FROM hx_ai_usage "
                        + "WHERE user_id = ? AND is_ok = 1 AND created_at >= ? AND created_at < ?",
                userId, rangeStart, rangeEndExclusive);

        // 一期学以致用：技巧阅读计入日报同步值；AI 造句批改以服务端记录为准，日报同步计数兜底
        int practiceRecordCount = queryInt(
                "SELECT COUNT(*) FROM hx_practice_record WHERE user_id = ? "
                        + "AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int practiceRecordPassedCount = queryInt(
                "SELECT COUNT(*) FROM hx_practice_record WHERE user_id = ? AND passed = 1 "
                        + "AND created_at >= ? AND created_at < ?", userId, rangeStart, rangeEndExclusive);
        int tipReadCount = syncedTipReadCount;
        int practiceCount = Math.max(practiceRecordCount, syncedPracticeCount);
        int practiceCorrectCount = Math.max(practiceRecordPassedCount, syncedPracticeCorrectCount);

        // 客户端同步的 AI 行为计数为兜底：服务端流水更全时取较大值，避免历史/离线同步数据缺失
        aiExampleCount = Math.max(aiExampleCount, syncedAiExampleCount);
        aiArticleCount = Math.max(aiArticleCount, syncedAiArticleCount);
        aiTranslateCount = Math.max(aiTranslateCount, syncedAiTranslateCount);

        List<Map<String, String>> highlights = buildHighlights(period, newWordCount == null ? 0 : newWordCount.intValue(),
                reviewWordCount, correctRate, checkInDayCount, streakDays);
        if (wordClickCount > 0) {
            highlights.add(highlight("word_click", "点词查词", "本周期点击查词 " + wordClickCount + " 次"));
        }
        if (aiCallCount > 0 || aiArticleCount > 0 || aiExampleCount > 0 || aiTranslateCount > 0 || aiSceneCount > 0) {
            highlights.add(highlight("ai", "AI 辅助学习",
                    "生成文章 " + aiArticleCount + " 篇 · 例句 " + aiExampleCount + " 条 · 翻译 "
                            + aiTranslateCount + " 次 · 联想 " + aiAssocCount + " 词 · 场景词 " + aiSceneCount + " 个"));
        }
        if (tipReadCount > 0 || practiceCount > 0) {
            highlights.add(highlight("usage_practice", "学以致用",
                    "阅读技巧 " + tipReadCount + " 条 · AI 造句批改 " + practiceCount + " 次（达标 "
                            + practiceCorrectCount + " 次）"));
        }

        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("payloadVersion", 8);
        payload.put("period", period);
        payload.put("periodKey", range.periodKey());
        payload.put("startDate", start.toString());
        payload.put("endDate", end.toString());
        payload.put("newWordCount", newWordCount == null ? 0 : newWordCount.intValue());
        payload.put("reviewWordCount", reviewWordCount);
        payload.put("correctWordCount", correctWordCount);
        payload.put("correctRate", correctRate);
        payload.put("durationSeconds", durationSeconds);
        payload.put("wordClickCount", wordClickCount);
        payload.put("activeDayCount", activeDayCount);
        payload.put("checkInDayCount", checkInDayCount);
        payload.put("streakDays", streakDays);
        payload.put("totalWordCount", totalWordCount == null ? 0 : totalWordCount.intValue());
        payload.put("masteredWordCount", masteredWordCount == null ? 0 : masteredWordCount.intValue());
        payload.put("masteredInPeriodCount", masteredInPeriod == null ? 0 : masteredInPeriod.intValue());
        payload.put("aiArticleCount", aiArticleCount);
        payload.put("aiExampleCount", aiExampleCount);
        payload.put("aiExampleBatchCount", aiExampleBatchCount);
        payload.put("aiTranslateCount", aiTranslateCount);
        payload.put("aiAssocCount", aiAssocCount);
        payload.put("aiSceneCount", aiSceneCount);
        payload.put("aiCallCount", aiCallCount);
        payload.put("aiTokenCount", aiTokenCount);
        payload.put("tipReadCount", tipReadCount);
        payload.put("practiceCount", practiceCount);
        payload.put("practiceCorrectCount", practiceCorrectCount);
        payload.put("daily", dailyPoints);
        payload.put("highlights", highlights);
        payload.put("suggestions", buildSuggestions(reviewWordCount, correctRate, newWordCount == null ? 0 : newWordCount.intValue(),
                streakDays));
        payload.put("generatedAt", LocalDateTime.now().toString());

        return new ReportDtos.ReportResponse(period, range.periodKey(), start, end, LocalDateTime.now(), payload);
    }

    private List<Map<String, String>> buildHighlights(String period, int newWords, int reviews, double correctRate,
                                                      int checkInDays, int streakDays) {
        List<Map<String, String>> list = new ArrayList<>();
        list.add(highlight("new_words", "新学词汇", periodLabel(period) + "新学 " + newWords + " 个单词"));
        list.add(highlight("review", "复习正确率", "共复习 " + reviews + " 次，正确率 " + Math.round(correctRate) + "%"));
        list.add(highlight("streak", "连续打卡", "已连续打卡 " + streakDays + " 天，本周期打卡 " + checkInDays + " 天"));
        return list;
    }

    private Map<String, String> highlight(String type, String title, String detail) {
        Map<String, String> m = new LinkedHashMap<>();
        m.put("type", type);
        m.put("title", title);
        m.put("detail", detail);
        return m;
    }

    private List<String> buildSuggestions(int reviews, double correctRate, int newWords, int streakDays) {
        List<String> list = new ArrayList<>();
        if (reviews > 0 && correctRate < 70.0) {
            list.add("正确率低于 70%，建议把每日新词量降到 10 个，先把旧词复习扎实。");
        }
        if (newWords == 0) {
            list.add("本周期还没有新学单词，去阅读一篇短文，遇到生词点一下就能收进来。");
        }
        if (streakDays >= 7) {
            list.add("连续打卡已达 " + streakDays + " 天，保持这个节奏。");
        }
        if (list.isEmpty()) {
            list.add("每天 10 分钟阅读加复习，词汇量会稳步增长。");
        }
        return list;
    }

    private static String periodLabel(String period) {
        return switch (period) {
            case "day" -> "今日";
            case "week" -> "本周";
            case "month" -> "本月";
            case "year" -> "本年";
            default -> "本周期";
        };
    }

    private static boolean isCheckIn(int durationSeconds, int reviewCount) {
        return durationSeconds >= 60 || reviewCount >= 5;
    }

    private static int nvl(Integer v) {
        return v == null ? 0 : v;
    }

    // ------------------------------------------------------------------ 快照

    private String tableOf(String period) {
        return switch (period) {
            case "day" -> "hx_report_daily";
            case "week" -> "hx_report_weekly";
            case "month" -> "hx_report_monthly";
            case "year" -> "hx_report_yearly";
            default -> throw new BusinessException(ErrorCode.REPORT_PERIOD_INVALID);
        };
    }

    /** 快照结构版本：旧版缓存（无 AI 指标 / 未回填例句条数）直接丢弃并重算 */
    private static boolean isCurrentPayload(Map<String, Object> payload) {
        Object v = payload.get("payloadVersion");
        return v instanceof Number && ((Number) v).intValue() >= 7;
    }

    private int queryInt(String sql, Object... args) {
        try {
            Integer v = jdbcTemplate.queryForObject(sql, Integer.class, args);
            return v == null ? 0 : v;
        } catch (Exception e) {
            log.warn("report queryInt failed sql={}", sql, e);
            return 0;
        }
    }

    private long queryLong(String sql, Object... args) {
        try {
            Number v = jdbcTemplate.queryForObject(sql, Number.class, args);
            return v == null ? 0L : v.longValue();
        } catch (Exception e) {
            log.warn("report queryLong failed sql={}", sql, e);
            return 0L;
        }
    }

    private Map<String, Object> readSnapshot(String period, Long userId, String periodKey) {
        String table = tableOf(period);
        List<String> rows = jdbcTemplate.query("SELECT payload_json FROM " + table + " WHERE user_id = ? AND period_key = ?",
                (rs, rowNum) -> rs.getString(1), userId, periodKey);
        if (rows.isEmpty() || rows.get(0) == null) {
            return null;
        }
        try {
            return objectMapper.readValue(rows.get(0), new TypeReference<Map<String, Object>>() {
            });
        } catch (Exception e) {
            log.warn("read report snapshot failed table={} userId={} key={}", table, userId, periodKey, e);
            return null;
        }
    }

    private void saveSnapshot(String period, Long userId, String periodKey, Map<String, Object> payload) {
        String table = tableOf(period);
        String json;
        try {
            json = objectMapper.writeValueAsString(payload);
        } catch (Exception e) {
            log.warn("serialize report failed userId={} period={}", userId, period, e);
            return;
        }
        jdbcTemplate.update("INSERT INTO " + table + " (user_id, period_key, payload_json, created_at, updated_at) " +
                        "VALUES (?, ?, ?, NOW(3), NOW(3)) " +
                        "ON DUPLICATE KEY UPDATE payload_json = VALUES(payload_json), updated_at = NOW(3)",
                userId, periodKey, json);
    }

    // ------------------------------------------------------------------ 周期与游标

    private record Range(String periodKey, LocalDate start, LocalDate end) {
    }

    private static LocalDate parseDate(String dateStr) {
        if (dateStr == null || dateStr.isBlank()) {
            return LocalDate.now();
        }
        try {
            return LocalDate.parse(dateStr);
        } catch (Exception e) {
            throw new BusinessException(ErrorCode.REPORT_DATE_INVALID);
        }
    }

    private static Range resolveRange(String period, LocalDate date) {
        return switch (period) {
            case "day" -> new Range(date.toString(), date, date);
            case "week" -> {
                LocalDate start = date.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));
                LocalDate end = start.plusDays(6);
                String key = String.format("%d-W%02d", start.get(IsoFields.WEEK_BASED_YEAR),
                        start.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR));
                yield new Range(key, start, end);
            }
            case "month" -> {
                LocalDate start = date.withDayOfMonth(1);
                LocalDate end = date.with(TemporalAdjusters.lastDayOfMonth());
                yield new Range(YearMonth.from(date).toString(), start, end);
            }
            case "year" -> new Range(String.valueOf(date.getYear()), date.withDayOfYear(1),
                    date.with(TemporalAdjusters.lastDayOfYear()));
            default -> throw new BusinessException(ErrorCode.REPORT_PERIOD_INVALID);
        };
    }

    /** 取某天/某周的起点，供任务或报表补算复用 */
    public static LocalDate startOf(String period, LocalDate date) {
        return resolveRange(period, date).start();
    }

    // 预留：时间范围查询起止
    public static LocalDateTime startOfDay(LocalDate date) {
        return LocalDateTime.of(date, LocalTime.MIN);
    }
}
