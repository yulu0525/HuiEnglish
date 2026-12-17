package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.hx.huixienglish.application.dto.AuthDtos;
import com.hx.huixienglish.application.dto.UserDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.User;
import com.hx.huixienglish.domain.entity.UserSession;
import com.hx.huixienglish.domain.entity.UserSetting;
import com.hx.huixienglish.domain.mapper.UserMapper;
import com.hx.huixienglish.domain.mapper.UserSessionMapper;
import com.hx.huixienglish.domain.mapper.UserSettingMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;

@Service
@RequiredArgsConstructor
public class UserService {

    private final UserMapper userMapper;
    private final UserSettingMapper settingMapper;
    private final UserSessionMapper sessionMapper;
    private final QuotaService quotaService;
    private final TokenService tokenService;

    public User requireActiveUser(Long userId) {
        User user = userMapper.selectById(userId);
        if (user == null) {
            throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
        }
        if (!Boolean.TRUE.equals(user.getIsActive()) || user.getDeletedAt() != null) {
            throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
        }
        return user;
    }

    public UserDtos.MeResponse me(Long userId, Long currentSessionId) {
        User user = requireActiveUser(userId);
        UserSetting setting = getOrCreateSetting(userId);
        return new UserDtos.MeResponse(toView(user), new UserDtos.SettingView(setting.getDailyWordGoal(),
                setting.getAccentType(), setting.getThemeCode()), quotaService.view(userId));
    }

    public AuthDtos.UserView updateProfile(Long userId, UserDtos.UpdateProfileRequest req) {
        User user = requireActiveUser(userId);
        if (req.nickname() != null) {
            user.setNickname(req.nickname().trim());
        }
        if (req.avatarUrl() != null) {
            user.setAvatarUrl(req.avatarUrl());
        }
        if (req.learnGoal() != null) {
            user.setLearnGoal(req.learnGoal());
        }
        if (req.cefrLevel() != null && !req.cefrLevel().isBlank()) {
            user.setCefrLevel(req.cefrLevel());
        }
        user.setUpdatedAt(LocalDateTime.now());
        userMapper.updateById(user);
        return toView(user);
    }

    public UserDtos.SettingView getSetting(Long userId) {
        UserSetting setting = getOrCreateSetting(userId);
        return new UserDtos.SettingView(setting.getDailyWordGoal(), setting.getAccentType(), setting.getThemeCode());
    }

    public void revokeSession(Long userId, Long sessionId) {
        tokenService.revokeSession(userId, sessionId);
    }

    public UserDtos.SettingView updateSetting(Long userId, UserDtos.UpdateSettingRequest req) {
        UserSetting setting = getOrCreateSetting(userId);
        if (req.dailyWordGoal() != null) {
            setting.setDailyWordGoal(req.dailyWordGoal());
        }
        if (req.accentType() != null) {
            setting.setAccentType(req.accentType());
        }
        if (req.themeCode() != null) {
            setting.setThemeCode(req.themeCode());
        }
        setting.setUpdatedAt(LocalDateTime.now());
        settingMapper.updateById(setting);
        return new UserDtos.SettingView(setting.getDailyWordGoal(), setting.getAccentType(), setting.getThemeCode());
    }

    public List<UserDtos.SessionView> listSessions(Long userId, Long currentSessionId) {
        List<UserSession> sessions = sessionMapper.selectList(new LambdaQueryWrapper<UserSession>()
                .eq(UserSession::getUserId, userId)
                .isNull(UserSession::getRevokedAt)
                .gt(UserSession::getExpiresAt, LocalDateTime.now())
                .orderByDesc(UserSession::getCreatedAt));
        List<UserDtos.SessionView> result = new ArrayList<>();
        for (UserSession s : sessions) {
            result.add(new UserDtos.SessionView(s.getId(), s.getDeviceName(), s.getDeviceId(), s.getIpAddress(),
                    s.getCreatedAt(), s.getExpiresAt(), s.getId().equals(currentSessionId)));
        }
        return result;
    }

    @Transactional
    public UserDtos.AccountDeleteResponse deleteAccount(Long userId) {
        User user = requireActiveUser(userId);
        LocalDateTime now = LocalDateTime.now();
        user.setIsActive(false);
        user.setDeletedAt(now);
        user.setTokenVersion((user.getTokenVersion() == null ? 0 : user.getTokenVersion()) + 1);
        user.setUpdatedAt(now);
        userMapper.updateById(user);
        tokenService.revokeAllSessions(userId);
        return new UserDtos.AccountDeleteResponse(30, now.plusDays(30));
    }

    private UserSetting getOrCreateSetting(Long userId) {
        UserSetting setting = settingMapper.selectOne(new LambdaQueryWrapper<UserSetting>()
                .eq(UserSetting::getUserId, userId));
        if (setting != null) {
            return setting;
        }
        LocalDateTime now = LocalDateTime.now();
        setting = new UserSetting();
        setting.setUserId(userId);
        setting.setDailyWordGoal(20);
        setting.setAccentType("en-GB");
        setting.setThemeCode("light");
        setting.setCreatedAt(now);
        setting.setUpdatedAt(now);
        settingMapper.insert(setting);
        return setting;
    }

    private AuthDtos.UserView toView(User user) {
        return new AuthDtos.UserView(user.getId(), AuthService.maskPhone(user.getPhone()), user.getNickname(),
                user.getAvatarUrl(), user.getLearnGoal(), user.getCefrLevel(), false);
    }
}
