package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.hx.huixienglish.application.dto.QuizDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.QuizItem;
import com.hx.huixienglish.domain.entity.QuizSession;
import com.hx.huixienglish.domain.mapper.QuizItemMapper;
import com.hx.huixienglish.domain.mapper.QuizSessionMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * 单词测评云端记录：客户端按批上传测评汇总与逐词明细（clientUuid 幂等），
 * 并查询当前用户的历史测评清单。统计口径由服务端根据明细重算，避免客户端伪造汇总。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class QuizService {

    private static final Set<String> MARKS = Set.of("mastered", "fuzzy", "forgot");
    private static final int MAX_ITEMS = 200;
    private static final int MAX_LIST_LIMIT = 50;
    private static final int DEFAULT_LIST_LIMIT = 20;

    private final QuizSessionMapper quizSessionMapper;
    private final QuizItemMapper quizItemMapper;

    @Transactional
    public QuizDtos.QuizSessionView saveSession(Long userId, QuizDtos.SaveSessionRequest req) {
        if (req == null) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "请求不能为空");
        }
        String clientUuid = req.clientUuid() == null ? "" : req.clientUuid().trim();
        if (clientUuid.isEmpty() || clientUuid.length() > 64) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "clientUuid 不合法");
        }
        QuizSession existing = quizSessionMapper.selectOne(new LambdaQueryWrapper<QuizSession>()
                .eq(QuizSession::getUserId, userId).eq(QuizSession::getClientUuid, clientUuid));
        if (existing != null) {
            // 幂等：同一批次重复上传直接返回已保存记录
            return toView(existing, loadItems(existing));
        }

        List<QuizDtos.QuizItemRequest> reqItems = req.items();
        if (reqItems == null || reqItems.isEmpty() || reqItems.size() > MAX_ITEMS) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "测评明细数量不合法");
        }

        int correctCount = 0;
        int masteredCount = 0;
        int fuzzyCount = 0;
        int forgotCount = 0;
        int addedNewCount = 0;
        int existedCount = 0;
        int addFailedCount = 0;

        List<QuizItem> items = new ArrayList<>(reqItems.size());
        LocalDateTime finishedFallback = LocalDateTime.now();
        LocalDateTime finishedAt = toDateTime(req.finishedAt(), finishedFallback);
        LocalDateTime startedAt = toDateTime(req.startedAt(), finishedAt);

        for (int i = 0; i < reqItems.size(); i++) {
            QuizDtos.QuizItemRequest ri = reqItems.get(i);
            if (ri == null || ri.wordId() == null || ri.wordId() <= 0) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "第 " + (i + 1) + " 题缺少合法的 wordId");
            }
            boolean correct = Boolean.TRUE.equals(ri.correct());
            String mode = "zh_to_en".equals(ri.mode()) ? "zh_to_en" : "en_to_zh";
            String mark = ri.mark() == null ? "" : ri.mark().trim();
            if (!MARKS.contains(mark)) {
                mark = correct ? "mastered" : "forgot";
            }
            boolean addedNew = Boolean.TRUE.equals(ri.addedNew());
            boolean existed = Boolean.TRUE.equals(ri.existedInVocab());
            boolean addFailed = Boolean.TRUE.equals(ri.addFailed());
            if (correct) {
                correctCount++;
            }
            if ("mastered".equals(mark)) {
                masteredCount++;
            } else if ("fuzzy".equals(mark)) {
                fuzzyCount++;
            } else {
                forgotCount++;
            }
            if (addedNew) {
                addedNewCount++;
            }
            if (existed) {
                existedCount++;
            }
            if (addFailed) {
                addFailedCount++;
            }

            QuizItem item = new QuizItem();
            item.setUserId(userId);
            item.setSessionUuid(clientUuid);
            item.setSeq(i);
            item.setWordId(ri.wordId());
            item.setMode(mode);
            item.setStem(clip(ri.stem(), 300));
            item.setSelectedLabel(clip(ri.selectedLabel(), 500));
            item.setCorrect(correct ? 1 : 0);
            item.setMark(mark);
            item.setAddedNew(addedNew ? 1 : 0);
            item.setExistedInVocab(existed ? 1 : 0);
            item.setAddFailed(addFailed ? 1 : 0);
            item.setAnsweredAt(toDateTime(ri.answeredAt(), finishedAt));
            items.add(item);
        }

        int questionCount = reqItems.size();
        BigDecimal correctRate = BigDecimal.valueOf(correctCount * 100.0 / questionCount)
                .setScale(2, RoundingMode.HALF_UP);

        QuizSession session = new QuizSession();
        session.setUserId(userId);
        session.setClientUuid(clientUuid);
        session.setBatchSize(req.batchSize() != null && req.batchSize() > 0 ? req.batchSize() : questionCount);
        session.setQuestionCount(questionCount);
        session.setCorrectCount(correctCount);
        session.setCorrectRate(correctRate);
        session.setMasteredCount(masteredCount);
        session.setFuzzyCount(fuzzyCount);
        session.setForgotCount(forgotCount);
        session.setAddedNewCount(addedNewCount);
        session.setExistedCount(existedCount);
        session.setAddFailedCount(addFailedCount);
        session.setStartedAt(startedAt);
        session.setFinishedAt(finishedAt);
        session.setCreatedAt(LocalDateTime.now());
        session.setUpdatedAt(LocalDateTime.now());
        quizSessionMapper.insert(session);

        for (QuizItem item : items) {
            item.setSessionId(session.getId());
            item.setCreatedAt(LocalDateTime.now());
            quizItemMapper.insert(item);
        }
        return toView(session, items);
    }

    public List<QuizDtos.QuizSessionView> listSessions(Long userId, Integer limitParam) {
        int limit = limitParam == null ? DEFAULT_LIST_LIMIT : Math.max(1, Math.min(limitParam, MAX_LIST_LIMIT));
        List<QuizSession> sessions = quizSessionMapper.selectList(new LambdaQueryWrapper<QuizSession>()
                .eq(QuizSession::getUserId, userId)
                .orderByDesc(QuizSession::getFinishedAt)
                .orderByDesc(QuizSession::getId)
                .last("LIMIT " + limit));
        if (sessions.isEmpty()) {
            return List.of();
        }
        Map<String, List<QuizItem>> itemMap = new LinkedHashMap<>();
        List<String> uuids = new ArrayList<>();
        for (QuizSession s : sessions) {
            uuids.add(s.getClientUuid());
            itemMap.put(s.getClientUuid(), new ArrayList<>());
        }
        List<QuizItem> allItems = quizItemMapper.selectList(new LambdaQueryWrapper<QuizItem>()
                .eq(QuizItem::getUserId, userId)
                .in(QuizItem::getSessionUuid, uuids)
                .orderByAsc(QuizItem::getSessionUuid)
                .orderByAsc(QuizItem::getSeq));
        for (QuizItem it : allItems) {
            List<QuizItem> bucket = itemMap.get(it.getSessionUuid());
            if (bucket != null) {
                bucket.add(it);
            }
        }
        List<QuizDtos.QuizSessionView> out = new ArrayList<>(sessions.size());
        for (QuizSession s : sessions) {
            List<QuizItem> its = itemMap.get(s.getClientUuid());
            out.add(toView(s, its == null ? List.of() : its));
        }
        return out;
    }

    public QuizDtos.QuizSessionView getSession(Long userId, String clientUuid) {
        String uuid = clientUuid == null ? "" : clientUuid.trim();
        if (uuid.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "clientUuid 不能为空");
        }
        QuizSession session = quizSessionMapper.selectOne(new LambdaQueryWrapper<QuizSession>()
                .eq(QuizSession::getUserId, userId).eq(QuizSession::getClientUuid, uuid));
        if (session == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "测评记录不存在");
        }
        return toView(session, loadItems(session));
    }

    private List<QuizItem> loadItems(QuizSession session) {
        return quizItemMapper.selectList(new LambdaQueryWrapper<QuizItem>()
                .eq(QuizItem::getUserId, session.getUserId())
                .eq(QuizItem::getSessionId, session.getId())
                .orderByAsc(QuizItem::getSeq));
    }

    private QuizDtos.QuizSessionView toView(QuizSession s, List<QuizItem> items) {
        List<QuizDtos.QuizItemView> views = new ArrayList<>(items.size());
        for (QuizItem it : items) {
            views.add(new QuizDtos.QuizItemView(
                    nvl(it.getSeq()),
                    it.getWordId(),
                    it.getMode(),
                    it.getStem() == null ? "" : it.getStem(),
                    it.getSelectedLabel() == null ? "" : it.getSelectedLabel(),
                    nvl(it.getCorrect()) == 1,
                    it.getMark() == null ? "mastered" : it.getMark(),
                    nvl(it.getAddedNew()) == 1,
                    nvl(it.getExistedInVocab()) == 1,
                    nvl(it.getAddFailed()) == 1,
                    toMillis(it.getAnsweredAt())));
        }
        return new QuizDtos.QuizSessionView(
                s.getId(),
                s.getClientUuid(),
                nvl(s.getBatchSize()),
                nvl(s.getQuestionCount()),
                nvl(s.getCorrectCount()),
                s.getCorrectRate() == null ? 0.0 : s.getCorrectRate().doubleValue(),
                nvl(s.getMasteredCount()),
                nvl(s.getFuzzyCount()),
                nvl(s.getForgotCount()),
                nvl(s.getAddedNewCount()),
                nvl(s.getExistedCount()),
                nvl(s.getAddFailedCount()),
                toMillis(s.getStartedAt()),
                toMillis(s.getFinishedAt()),
                toMillis(s.getCreatedAt()) == null ? System.currentTimeMillis() : toMillis(s.getCreatedAt()),
                views);
    }

    private static LocalDateTime toDateTime(Long millis, LocalDateTime fallback) {
        if (millis == null || millis <= 0) {
            return fallback;
        }
        return LocalDateTime.ofInstant(Instant.ofEpochMilli(millis), ZoneId.systemDefault());
    }

    private static Long toMillis(LocalDateTime time) {
        return time == null ? null : time.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli();
    }

    private static int nvl(Integer v) {
        return v == null ? 0 : v;
    }

    private static String clip(String v, int max) {
        if (v == null) {
            return "";
        }
        String s = v.trim();
        return s.length() <= max ? s : s.substring(0, max);
    }
}
