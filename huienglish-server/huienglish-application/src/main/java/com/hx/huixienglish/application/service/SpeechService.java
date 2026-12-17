package com.hx.huixienglish.application.service;

import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.dto.ReportDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.SpeechScore;
import com.hx.huixienglish.domain.mapper.SpeechScoreMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDateTime;

@Service
@RequiredArgsConstructor
public class SpeechService {

    private final AppProperties properties;
    private final QuotaService quotaService;
    private final SpeechScoreMapper speechScoreMapper;

    /**
     * 下发阿里云 NLS 2.0 口语评测凭证，并扣减当日评测次数。
     * 正式版由服务端持有 AccessToken，App 不接触长期密钥。
     */
    public ReportDtos.SpeechTokenResponse issueToken(Long userId) {
        AppProperties.Nls nls = properties.getNls();
        if (nls.getAppKey() == null || nls.getAppKey().isBlank()
                || nls.getAccessToken() == null || nls.getAccessToken().isBlank()) {
            throw new BusinessException(ErrorCode.SPEECH_NOT_CONFIGURED);
        }
        quotaService.consumeSpeech(userId);
        int remaining = Math.max(0, quotaService.view(userId).dailySpeechQuota() - quotaService.view(userId).dailySpeechUsed());
        return new ReportDtos.SpeechTokenResponse(nls.getAppKey(), nls.getAccessToken(), nls.getExpireAt(), remaining);
    }

    public ReportDtos.SpeechScoreResponse saveScore(Long userId, ReportDtos.RecordSpeechScoreRequest req) {
        double accuracy = clampScore(req.accuracyScore());
        double fluency = clampScore(req.fluencyScore());
        double completeness = clampScore(req.completenessScore());
        double overall = round2(0.5 * accuracy + 0.3 * fluency + 0.2 * completeness);

        SpeechScore score = new SpeechScore();
        score.setUserId(userId);
        score.setWordId(req.wordId());
        score.setAccuracyScore(BigDecimal.valueOf(round2(accuracy)));
        score.setFluencyScore(BigDecimal.valueOf(round2(fluency)));
        score.setCompletenessScore(BigDecimal.valueOf(round2(completeness)));
        score.setOverallScore(BigDecimal.valueOf(overall));
        score.setAudioUrl(req.audioUrl() == null ? "" : req.audioUrl());
        score.setCreatedAt(LocalDateTime.now());
        speechScoreMapper.insert(score);
        return new ReportDtos.SpeechScoreResponse(score.getId(), overall, score.getCreatedAt());
    }

    private static double clampScore(Double value) {
        if (value == null) {
            return 0.0;
        }
        return Math.max(0.0, Math.min(100.0, value));
    }

    private static double round2(double v) {
        return BigDecimal.valueOf(v).setScale(2, RoundingMode.HALF_UP).doubleValue();
    }
}
