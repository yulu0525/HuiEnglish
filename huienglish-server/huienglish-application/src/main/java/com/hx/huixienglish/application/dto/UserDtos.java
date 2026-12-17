package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;
import java.time.LocalDateTime;

public final class UserDtos {

    private UserDtos() {
    }

    public record UpdateProfileRequest(
            @Size(max = 64, message = "昵称最长 64 字符") String nickname,
            @Size(max = 512, message = "头像地址过长") String avatarUrl,
            @Size(max = 255, message = "学习目标最长 255 字符") String learnGoal,
            @Size(max = 8) String cefrLevel) {
    }

    public record UpdateSettingRequest(
            @Min(5) @Max(200) Integer dailyWordGoal,
            @Pattern(regexp = "en-GB|en-US", message = "口音只支持 en-GB / en-US") String accentType,
            @Pattern(regexp = "light|dark|auto", message = "主题只支持 light / dark / auto") String themeCode) {
    }

    public record SettingView(Integer dailyWordGoal, String accentType, String themeCode) {
    }

    public record SessionView(Long id, String deviceName, String deviceId, String ipAddress,
                              LocalDateTime createdAt, LocalDateTime expiresAt, boolean current) {
    }

    public record QuotaView(String planCode, int dailyArticleQuota, int dailyArticleUsed,
                            int dailySpeechQuota, int dailySpeechUsed,
                            long monthlyTokenQuota, long monthlyTokenUsed,
                            LocalDate quotaDate, String quotaMonth, LocalDateTime resetAt) {
    }

    public record MeResponse(AuthDtos.UserView user, SettingView setting, QuotaView quota) {
    }

    public record AccountDeleteResponse(int coolingOffDays, LocalDateTime purgeAt) {
    }
}
