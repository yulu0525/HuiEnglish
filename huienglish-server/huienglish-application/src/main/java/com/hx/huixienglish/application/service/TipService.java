package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.TipDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.TipMastery;
import com.hx.huixienglish.domain.entity.UsageTip;
import com.hx.huixienglish.domain.mapper.TipMasteryMapper;
import com.hx.huixienglish.domain.mapper.UsageTipMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * 英语使用技巧库：人工审校的 60 条种子技巧 + 用户阅读/微练习掌握度。
 * 浏览与微练习全部走本地数据库，不消耗 AI 额度；AI 仅用于后续扩展新技巧。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class TipService {

    private static final int DEFAULT_LIMIT = 12;
    private static final int MAX_LIMIT = 30;

    private static final Map<String, String> DOMAIN_LABELS;
    private static final Set<String> LEVELS = Set.of("A2", "B1", "B2", "CET4", "CET6");

    static {
        Map<String, String> labels = new LinkedHashMap<>();
        labels.put("collocation", "词汇搭配");
        labels.put("grammar", "语法避坑");
        labels.put("writing", "写作表达");
        labels.put("speaking", "口语交际");
        labels.put("reading", "阅读技巧");
        labels.put("exam", "应试策略");
        labels.put("culture", "跨文化");
        DOMAIN_LABELS = Collections.unmodifiableMap(labels);
    }

    private final UsageTipMapper usageTipMapper;
    private final TipMasteryMapper tipMasteryMapper;
    private final ObjectMapper objectMapper;

    // ------------------------------------------------------------ 查询

    /**
     * 分页查询技巧：domain / level 可选筛选，cursor 为上一页最后一条 id（首页传空）。
     */
    public TipDtos.TipListResponse list(Long userId, String domain, String level, Long cursor, Integer limitParam) {
        String domainKey = normalizeDomain(domain);
        String levelKey = normalizeLevel(level);
        int limit = limitParam == null || limitParam <= 0 ? DEFAULT_LIMIT : Math.min(limitParam, MAX_LIMIT);

        LambdaQueryWrapper<UsageTip> wrapper = new LambdaQueryWrapper<UsageTip>()
                .eq(UsageTip::getStatus, 1)
                .orderByAsc(UsageTip::getId);
        if (!domainKey.isEmpty()) {
            wrapper.eq(UsageTip::getDomain, domainKey);
        }
        if (!levelKey.isEmpty()) {
            wrapper.eq(UsageTip::getLevel, levelKey);
        }
        if (cursor != null && cursor > 0) {
            wrapper.gt(UsageTip::getId, cursor);
        }
        wrapper.last("LIMIT " + (limit + 1));
        List<UsageTip> rows = usageTipMapper.selectList(wrapper);

        boolean hasMore = rows.size() > limit;
        List<UsageTip> page = hasMore ? new ArrayList<>(rows.subList(0, limit)) : rows;
        Map<Long, TipMastery> masteryMap = loadMastery(userId, page);
        List<TipDtos.TipItem> items = new ArrayList<>(page.size());
        for (UsageTip tip : page) {
            items.add(toItem(tip, masteryMap.get(tip.getId())));
        }
        Long nextCursor = hasMore && !page.isEmpty() ? page.get(page.size() - 1).getId() : null;
        return new TipDtos.TipListResponse(items, nextCursor, hasMore);
    }

    /**
     * 每日技巧：全站按日期轮换，同一天所有用户看到同一条，便于分享与讨论。
     */
    public TipDtos.TipDailyResponse daily(Long userId) {
        LocalDate today = LocalDate.now();
        Long count = usageTipMapper.selectCount(new LambdaQueryWrapper<UsageTip>()
                .eq(UsageTip::getStatus, 1));
        if (count == null || count <= 0) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "技巧库暂未初始化，请稍后再试");
        }
        int offset = (int) Math.floorMod(today.toEpochDay(), count);
        List<UsageTip> rows = usageTipMapper.selectList(new LambdaQueryWrapper<UsageTip>()
                .eq(UsageTip::getStatus, 1)
                .orderByAsc(UsageTip::getId)
                .last("LIMIT 1 OFFSET " + offset));
        if (rows.isEmpty()) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "技巧库暂未初始化，请稍后再试");
        }
        UsageTip tip = rows.get(0);
        TipMastery mastery = findMastery(userId, tip.getId());
        return new TipDtos.TipDailyResponse(today.toString(), toItem(tip, mastery));
    }

    // ------------------------------------------------------------ 阅读与微练习

    /**
     * 标记已读：累计阅读次数；firstRead 仅在首次阅读时为 true，客户端据此累加日报 tip_read_count。
     */
    public TipDtos.TipReadResponse markRead(Long userId, Long tipId) {
        UsageTip tip = requireTip(tipId);
        LocalDateTime now = LocalDateTime.now();
        TipMastery mastery = findMastery(userId, tip.getId());
        boolean firstRead;
        if (mastery == null) {
            firstRead = true;
            mastery = new TipMastery();
            mastery.setUserId(userId);
            mastery.setTipId(tip.getId());
            mastery.setReadCount(1);
            mastery.setDrillCount(0);
            mastery.setDrillCorrectCount(0);
            mastery.setMastered(0);
            mastery.setLastCorrect(0);
            mastery.setLastReadAt(now);
            mastery.setCreatedAt(now);
            mastery.setUpdatedAt(now);
            tipMasteryMapper.insert(mastery);
        } else {
            int before = nvl(mastery.getReadCount());
            firstRead = before == 0;
            mastery.setReadCount(before + 1);
            mastery.setLastReadAt(now);
            mastery.setUpdatedAt(now);
            tipMasteryMapper.updateById(mastery);
        }
        return new TipDtos.TipReadResponse(tip.getId(), firstRead, nvl(mastery.getReadCount()),
                nvl(mastery.getMastered()) == 1);
    }

    /**
     * 提交 30 秒微练习答案：答对即记为已掌握；返回正确答案与解析。
     */
    public TipDtos.TipDrillResponse drill(Long userId, Long tipId, TipDtos.TipDrillRequest req) {
        UsageTip tip = requireTip(tipId);
        TipDtos.TipDrill drill = readDrill(tip.getDrillJson());
        if (drill == null) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "该技巧暂无微练习");
        }
        Integer selected = req == null ? null : req.selectedIndex();
        if (selected == null || selected < 0 || selected >= drill.options().size()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "请选择一个有效答案");
        }
        boolean correct = selected == drill.answerIndex();
        LocalDateTime now = LocalDateTime.now();
        TipMastery mastery = findMastery(userId, tip.getId());
        if (mastery == null) {
            mastery = new TipMastery();
            mastery.setUserId(userId);
            mastery.setTipId(tip.getId());
            mastery.setReadCount(0);
            mastery.setDrillCount(1);
            mastery.setDrillCorrectCount(correct ? 1 : 0);
            mastery.setMastered(correct ? 1 : 0);
            mastery.setLastCorrect(correct ? 1 : 0);
            mastery.setLastDrillAt(now);
            mastery.setCreatedAt(now);
            mastery.setUpdatedAt(now);
            tipMasteryMapper.insert(mastery);
        } else {
            mastery.setDrillCount(nvl(mastery.getDrillCount()) + 1);
            if (correct) {
                mastery.setDrillCorrectCount(nvl(mastery.getDrillCorrectCount()) + 1);
            }
            if (correct || nvl(mastery.getMastered()) == 1) {
                mastery.setMastered(1);
            }
            mastery.setLastCorrect(correct ? 1 : 0);
            mastery.setLastDrillAt(now);
            mastery.setUpdatedAt(now);
            tipMasteryMapper.updateById(mastery);
        }
        return new TipDtos.TipDrillResponse(tip.getId(), correct, drill.answerIndex(), drill.explain(),
                nvl(mastery.getMastered()) == 1);
    }

    // ------------------------------------------------------------ 内部

    private UsageTip requireTip(Long tipId) {
        if (tipId == null || tipId <= 0) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "技巧 ID 不合法");
        }
        UsageTip tip = usageTipMapper.selectById(tipId);
        if (tip == null || !Integer.valueOf(1).equals(tip.getStatus())) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "技巧不存在或已下架");
        }
        return tip;
    }

    private String normalizeDomain(String raw) {
        if (raw == null || raw.isBlank()) {
            return "";
        }
        String domain = raw.trim().toLowerCase();
        if (!DOMAIN_LABELS.containsKey(domain)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "技巧分类不合法");
        }
        return domain;
    }

    private String normalizeLevel(String raw) {
        if (raw == null || raw.isBlank()) {
            return "";
        }
        String level = raw.trim().toUpperCase();
        if (!LEVELS.contains(level)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "水平筛选不合法");
        }
        return level;
    }

    private TipMastery findMastery(Long userId, Long tipId) {
        if (userId == null || tipId == null) {
            return null;
        }
        return tipMasteryMapper.selectOne(new LambdaQueryWrapper<TipMastery>()
                .eq(TipMastery::getUserId, userId)
                .eq(TipMastery::getTipId, tipId)
                .last("LIMIT 1"));
    }

    private Map<Long, TipMastery> loadMastery(Long userId, List<UsageTip> tips) {
        if (userId == null || tips.isEmpty()) {
            return Map.of();
        }
        List<Long> ids = new ArrayList<>(tips.size());
        for (UsageTip tip : tips) {
            ids.add(tip.getId());
        }
        List<TipMastery> rows = tipMasteryMapper.selectList(new LambdaQueryWrapper<TipMastery>()
                .eq(TipMastery::getUserId, userId)
                .in(TipMastery::getTipId, ids));
        Map<Long, TipMastery> map = new HashMap<>();
        for (TipMastery row : rows) {
            map.put(row.getTipId(), row);
        }
        return map;
    }

    private TipDtos.TipItem toItem(UsageTip tip, TipMastery mastery) {
        return new TipDtos.TipItem(
                tip.getId(),
                tip.getDomain(),
                DOMAIN_LABELS.getOrDefault(tip.getDomain(), tip.getDomain()),
                tip.getLevel(),
                nvlStr(tip.getTitle()),
                nvlStr(tip.getPrinciple()),
                nvlStr(tip.getWrongText()),
                nvlStr(tip.getRightText()),
                nvlStr(tip.getExplanation()),
                readExamples(tip.getExamplesJson()),
                readDrill(tip.getDrillJson()),
                nvlStr(tip.getSceneKey()),
                mastery != null && nvl(mastery.getReadCount()) > 0,
                mastery != null && nvl(mastery.getMastered()) == 1
        );
    }

    private TipDtos.TipDrill readDrill(String json) {
        if (json == null || json.isBlank()) {
            return null;
        }
        try {
            TipDtos.TipDrill drill = objectMapper.readValue(json, TipDtos.TipDrill.class);
            if (drill == null || drill.options() == null || drill.options().isEmpty()
                    || drill.answerIndex() < 0 || drill.answerIndex() >= drill.options().size()) {
                return null;
            }
            return drill;
        } catch (Exception e) {
            log.warn("parse tip drill failed: {}", e.getMessage());
            return null;
        }
    }

    private List<TipDtos.TipExample> readExamples(String json) {
        if (json == null || json.isBlank()) {
            return List.of();
        }
        try {
            List<TipDtos.TipExample> list = objectMapper.readValue(json, new TypeReference<List<TipDtos.TipExample>>() {
            });
            return list == null ? List.of() : list;
        } catch (Exception e) {
            log.warn("parse tip examples failed: {}", e.getMessage());
            return List.of();
        }
    }

    private static int nvl(Integer value) {
        return value == null ? 0 : value;
    }

    private static String nvlStr(String value) {
        return value == null ? "" : value;
    }
}
