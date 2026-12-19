package com.hx.huixienglish.application.service.meeting;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.domain.entity.MeetingFeature;
import com.hx.huixienglish.domain.entity.MeetingPerson;
import com.hx.huixienglish.domain.mapper.MeetingFeatureMapper;
import com.hx.huixienglish.domain.mapper.MeetingPersonMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 人员声纹特征样本管理与跨会议匹配：保存已确认说话人的特征样本，匹配时按人员聚合质心并计算余弦相似度。
 * 仅给出候选与置信度，是否自动确认由阈值控制，最终可由人工校正。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SpeakerFeatureMatcher {

    private final MeetingFeatureMapper featureMapper;
    private final MeetingPersonMapper personMapper;
    private final AppProperties properties;
    private final ObjectMapper objectMapper;

    public record MatchCandidate(Long personId, String name, String alias, double score) {
    }

    // ------------------------------------------------------------ 编码 / 解码

    public String encodeVector(double[] vector) {
        if (vector == null || vector.length == 0) {
            return "";
        }
        ObjectNode root = objectMapper.createObjectNode();
        root.put("version", SpeakerFeatureExtractor.FEATURE_VERSION);
        root.put("dim", vector.length);
        ArrayNode array = root.putArray("vector");
        for (double v : vector) {
            array.add(Math.round(v * 1_000_000d) / 1_000_000d);
        }
        return root.toString();
    }

    public double[] decodeVector(String json) {
        if (json == null || json.isBlank()) {
            return null;
        }
        try {
            JsonNode root = objectMapper.readTree(json);
            JsonNode array = root.path("vector");
            if (!array.isArray()) {
                array = root;
            }
            if (!array.isArray() || array.isEmpty()) {
                return null;
            }
            double[] vector = new double[array.size()];
            for (int i = 0; i < array.size(); i++) {
                vector[i] = array.get(i).asDouble(0);
            }
            return vector;
        } catch (Exception e) {
            log.warn("decode speaker feature vector failed: {}", e.getMessage());
            return null;
        }
    }

    // ------------------------------------------------------------ 特征样本

    /** 保存（或覆盖）某个会议内说话人的特征样本；同一说话人重复标注时只保留最新样本 */
    public void saveSample(Long userId, Long personId, Long meetingId, Long meetingSpeakerId,
                           double[] vector, long durationMs, String quality) {
        if (personId == null || meetingSpeakerId == null || vector == null || vector.length == 0) {
            return;
        }
        String json = encodeVector(vector);
        LocalDateTime now = LocalDateTime.now();
        MeetingFeature existing = featureMapper.selectOne(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getMeetingSpeakerId, meetingSpeakerId).last("LIMIT 1"));
        Long previousPersonId = existing == null ? null : existing.getPersonId();
        if (existing == null) {
            MeetingFeature feature = new MeetingFeature();
            feature.setUserId(userId);
            feature.setPersonId(personId);
            feature.setMeetingId(meetingId);
            feature.setMeetingSpeakerId(meetingSpeakerId);
            feature.setFeatureVersion(SpeakerFeatureExtractor.FEATURE_VERSION);
            feature.setFeatureDim(vector.length);
            feature.setVectorJson(json);
            feature.setDurationMs(durationMs);
            feature.setQuality(quality == null || quality.isBlank() ? "ok" : quality);
            feature.setCreatedAt(now);
            feature.setUpdatedAt(now);
            featureMapper.insert(feature);
        } else {
            existing.setPersonId(personId);
            existing.setVectorJson(json);
            existing.setFeatureDim(vector.length);
            existing.setFeatureVersion(SpeakerFeatureExtractor.FEATURE_VERSION);
            existing.setDurationMs(durationMs);
            existing.setQuality(quality == null || quality.isBlank() ? "ok" : quality);
            existing.setUpdatedAt(now);
            featureMapper.updateById(existing);
        }
        refreshSampleCount(previousPersonId);
        refreshSampleCount(personId);
    }

    public void removeSampleBySpeaker(Long meetingSpeakerId) {
        if (meetingSpeakerId == null) {
            return;
        }
        MeetingFeature existing = featureMapper.selectOne(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getMeetingSpeakerId, meetingSpeakerId).last("LIMIT 1"));
        if (existing == null) {
            return;
        }
        featureMapper.deleteById(existing.getId());
        refreshSampleCount(existing.getPersonId());
    }

    public void removeSamplesByPerson(Long userId, Long personId) {
        List<MeetingFeature> list = featureMapper.selectList(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getUserId, userId).eq(MeetingFeature::getPersonId, personId));
        for (MeetingFeature f : list) {
            featureMapper.deleteById(f.getId());
        }
    }

    public void removeSamplesByMeeting(Long meetingId) {
        List<MeetingFeature> list = featureMapper.selectList(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getMeetingId, meetingId));
        List<Long> personIds = new ArrayList<>();
        for (MeetingFeature f : list) {
            featureMapper.deleteById(f.getId());
            if (f.getPersonId() != null) {
                personIds.add(f.getPersonId());
            }
        }
        for (Long personId : personIds) {
            refreshSampleCount(personId);
        }
    }

    private void refreshSampleCount(Long personId) {
        if (personId == null) {
            return;
        }
        Long count = featureMapper.selectCount(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getPersonId, personId));
        personMapper.update(null, new LambdaUpdateWrapper<MeetingPerson>()
                .eq(MeetingPerson::getId, personId)
                .set(MeetingPerson::getSampleCount, count == null ? 0 : count.intValue()));
    }

    // ------------------------------------------------------------ 人员匹配

    /**
     * 将待识别说话人的特征向量与人员库匹配，返回按相似度降序的 Top 候选（最多 3 个）。
     */
    public List<MatchCandidate> match(Long userId, double[] probe) {
        if (userId == null || probe == null || probe.length == 0) {
            return List.of();
        }
        List<MeetingPerson> persons = personMapper.selectList(new LambdaQueryWrapper<MeetingPerson>()
                .eq(MeetingPerson::getUserId, userId));
        if (persons.isEmpty()) {
            return List.of();
        }
        Map<Long, MeetingPerson> personMap = new HashMap<>();
        for (MeetingPerson p : persons) {
            personMap.put(p.getId(), p);
        }
        AppProperties.Meeting.SpeakerMatch cfg = properties.getMeeting().getSpeakerMatch();
        int limit = Math.max(1, cfg.getMaxSamplesPerPerson());
        List<MeetingFeature> features = featureMapper.selectList(new LambdaQueryWrapper<MeetingFeature>()
                .eq(MeetingFeature::getUserId, userId).orderByDesc(MeetingFeature::getId).last("LIMIT 3000"));

        Map<Long, double[]> sums = new LinkedHashMap<>();
        Map<Long, Double> weights = new HashMap<>();
        Map<Long, Integer> counts = new HashMap<>();
        for (MeetingFeature f : features) {
            if (f.getPersonId() == null || !personMap.containsKey(f.getPersonId())) {
                continue;
            }
            int used = counts.getOrDefault(f.getPersonId(), 0);
            if (used >= limit) {
                continue;
            }
            double[] v = decodeVector(f.getVectorJson());
            if (v == null || v.length != probe.length) {
                continue;
            }
            double weight = f.getDurationMs() == null ? 1.0 : Math.max(1.0, Math.min(300.0, f.getDurationMs() / 1000.0));
            double[] sum = sums.get(f.getPersonId());
            if (sum == null) {
                sum = new double[probe.length];
                sums.put(f.getPersonId(), sum);
            }
            for (int i = 0; i < probe.length; i++) {
                sum[i] += v[i] * weight;
            }
            weights.merge(f.getPersonId(), weight, Double::sum);
            counts.merge(f.getPersonId(), 1, Integer::sum);
        }
        List<MatchCandidate> candidates = new ArrayList<>();
        for (Map.Entry<Long, double[]> entry : sums.entrySet()) {
            double[] centroid = entry.getValue();
            double w = weights.getOrDefault(entry.getKey(), 1.0);
            double norm = 0;
            for (int i = 0; i < centroid.length; i++) {
                centroid[i] /= w;
                norm += centroid[i] * centroid[i];
            }
            norm = Math.sqrt(norm);
            if (norm < 1e-9) {
                continue;
            }
            for (int i = 0; i < centroid.length; i++) {
                centroid[i] /= norm;
            }
            double score = cosine(probe, centroid);
            MeetingPerson person = personMap.get(entry.getKey());
            candidates.add(new MatchCandidate(person.getId(), person.getPersonName(), person.getAliasName(), score));
        }
        candidates.sort(Comparator.comparingDouble(MatchCandidate::score).reversed());
        return candidates.size() <= 3 ? candidates : new ArrayList<>(candidates.subList(0, 3));
    }

    public static double cosine(double[] a, double[] b) {
        if (a == null || b == null || a.length != b.length || a.length == 0) {
            return 0;
        }
        double dot = 0;
        double na = 0;
        double nb = 0;
        for (int i = 0; i < a.length; i++) {
            dot += a[i] * b[i];
            na += a[i] * a[i];
            nb += b[i] * b[i];
        }
        if (na < 1e-12 || nb < 1e-12) {
            return 0;
        }
        double score = dot / (Math.sqrt(na) * Math.sqrt(nb));
        return Math.max(-1.0, Math.min(1.0, score));
    }
}
