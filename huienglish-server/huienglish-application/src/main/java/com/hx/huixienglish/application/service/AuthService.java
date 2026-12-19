package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.dto.AuthDtos;
import com.hx.huixienglish.application.port.HuaweiAuthClient;
import com.hx.huixienglish.application.port.PasswordHasher;
import com.hx.huixienglish.application.port.SmsProvider;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.User;
import com.hx.huixienglish.domain.entity.UserHuawei;
import com.hx.huixienglish.domain.entity.UserSession;
import com.hx.huixienglish.domain.entity.UserSetting;
import com.hx.huixienglish.domain.mapper.UserHuaweiMapper;
import com.hx.huixienglish.domain.mapper.UserMapper;
import com.hx.huixienglish.domain.mapper.UserSessionMapper;
import com.hx.huixienglish.domain.mapper.UserSettingMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.security.SecureRandom;
import java.time.Duration;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Set;

@Slf4j
@Service
@RequiredArgsConstructor
public class AuthService {

    private static final SecureRandom RANDOM = new SecureRandom();
    private static final Set<String> SMS_SCENES = Set.of("login", "register", "reset");
    private static final int MAX_CODE_FAIL = 5;
    private static final int MAX_LOGIN_FAIL = 5;
    private static final DateTimeFormatter DAY_FMT = DateTimeFormatter.ofPattern("yyyyMMdd");
    private static final DateTimeFormatter HOUR_FMT = DateTimeFormatter.ofPattern("yyyyMMddHH");

    private final UserMapper userMapper;
    private final UserSettingMapper settingMapper;
    private final UserHuaweiMapper huaweiMapper;
    private final UserSessionMapper sessionMapper;
    private final PasswordHasher passwordHasher;
    private final SmsProvider smsProvider;
    private final StringRedisTemplate redis;
    private final TokenService tokenService;
    private final HuaweiAuthClient huaweiAuthClient;
    private final QuotaService quotaService;
    private final AppProperties properties;

    // ------------------------------------------------------------------ 短信验证码

    public AuthDtos.SmsSendResponse sendSmsCode(String phone, String scene, String captchaToken, String ip) {
        if (!SMS_SCENES.contains(scene)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "短信场景不合法");
        }
        User existing = findUserByPhone(phone);
        if ("register".equals(scene) && existing != null && existing.getDeletedAt() == null) {
            throw new BusinessException(ErrorCode.PHONE_ALREADY_REGISTERED);
        }
        if ("reset".equals(scene) && (existing == null || existing.getDeletedAt() != null)) {
            throw new BusinessException(ErrorCode.PHONE_NOT_REGISTERED);
        }

        // 单号：1 条 / 分钟
        String minuteKey = "sms:minute:" + phone;
        Boolean first = redis.opsForValue().setIfAbsent(minuteKey, "1", Duration.ofSeconds(60));
        if (!Boolean.TRUE.equals(first)) {
            throw new BusinessException(ErrorCode.SMS_SEND_TOO_FREQUENT);
        }

        // 单号：10 条 / 天
        AppProperties.Sms.Limits limits = properties.getSms().getLimits();
        String dayKey = "sms:day:" + phone + ":" + LocalDate.now().format(DAY_FMT);
        Long dayCount = redis.opsForValue().increment(dayKey);
        if (dayCount != null && dayCount == 1) {
            redis.expire(dayKey, Duration.ofSeconds(secondsUntilMidnight()));
        }
        if (dayCount != null && dayCount > limits.getPerPhonePerDay()) {
            throw new BusinessException(ErrorCode.SMS_DAILY_LIMIT);
        }

        // 单 IP：20 条 / 小时
        String ipKey = "sms:ip:" + safeIp(ip) + ":" + LocalDateTime.now().format(HOUR_FMT);
        Long ipCount = redis.opsForValue().increment(ipKey);
        if (ipCount != null && ipCount == 1) {
            redis.expire(ipKey, Duration.ofHours(1));
        }
        if (ipCount != null && ipCount > limits.getPerIpPerHour()) {
            throw new BusinessException(ErrorCode.SMS_IP_LIMIT);
        }

        // 第 3 次起要求图形验证
        boolean captchaRequired = dayCount != null && dayCount >= 3;
        if (captchaRequired && (captchaToken == null || captchaToken.isBlank())) {
            throw new BusinessException(ErrorCode.SMS_NEED_CAPTCHA);
        }

        String code = String.format("%06d", RANDOM.nextInt(1_000_000));
        String codeKey = codeKey(scene, phone);
        redis.opsForValue().set(codeKey, code, Duration.ofMinutes(5));
        redis.delete(failKey(scene, phone));

        smsProvider.sendCode(phone, scene, code, ErrorCode.SMS_SEND_FAILED);
        return new AuthDtos.SmsSendResponse(300, 60, captchaRequired);
    }

    private void verifySmsCode(String scene, String phone, String code) {
        String codeKey = codeKey(scene, phone);
        String expected = redis.opsForValue().get(codeKey);
        if (expected == null) {
            throw new BusinessException(ErrorCode.SMS_CODE_INVALID);
        }
        if (!expected.equals(code)) {
            String fKey = failKey(scene, phone);
            Long fails = redis.opsForValue().increment(fKey);
            if (fails != null && fails == 1) {
                redis.expire(fKey, Duration.ofMinutes(10));
            }
            if (fails != null && fails >= MAX_CODE_FAIL) {
                redis.delete(codeKey);
                redis.delete(fKey);
            }
            throw new BusinessException(ErrorCode.SMS_CODE_INVALID);
        }
        redis.delete(codeKey);
        redis.delete(failKey(scene, phone));
    }

    // ------------------------------------------------------------------ 注册 / 登录 / 找回

    @Transactional
    public AuthDtos.TokenResponse register(AuthDtos.RegisterRequest req, String ip, String deviceId, String deviceName) {
        verifySmsCode("register", req.phone(), req.smsCode());
        if (findUserByPhone(req.phone()) != null) {
            throw new BusinessException(ErrorCode.PHONE_ALREADY_REGISTERED);
        }
        validatePasswordStrength(req.password());
        User user = createUser(req.phone(), passwordHasher.hash(req.password()), defaultNickname(req.phone()));
        return issueResponse(user, ip, deviceId, deviceName, true);
    }

    public AuthDtos.TokenResponse loginByPassword(AuthDtos.LoginPasswordRequest req, String ip) {
        String failKey = "login:fail:" + req.phone();
        String failCount = redis.opsForValue().get(failKey);
        if (failCount != null && Integer.parseInt(failCount) >= MAX_LOGIN_FAIL) {
            throw new BusinessException(ErrorCode.LOGIN_LOCKED);
        }
        User user = findUserByPhone(req.phone());
        if (user == null || user.getPasswordHash() == null || user.getPasswordHash().isBlank()
                || !passwordHasher.matches(req.password(), user.getPasswordHash())) {
            Long fails = redis.opsForValue().increment(failKey);
            if (fails != null && fails == 1) {
                redis.expire(failKey, Duration.ofMinutes(15));
            }
            throw new BusinessException(ErrorCode.PASSWORD_WRONG);
        }
        if (!Boolean.TRUE.equals(user.getIsActive()) || user.getDeletedAt() != null) {
            throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
        }
        redis.delete(failKey);
        return issueResponse(user, ip, req.deviceId(), req.deviceName(), false);
    }

    @Transactional
    public AuthDtos.TokenResponse loginBySms(AuthDtos.LoginSmsRequest req, String ip) {
        verifySmsCode("login", req.phone(), req.smsCode());
        User user = findUserByPhone(req.phone());
        boolean newUser = false;
        if (user == null) {
            user = createUser(req.phone(), null, defaultNickname(req.phone()));
            newUser = true;
        } else if (!Boolean.TRUE.equals(user.getIsActive()) || user.getDeletedAt() != null) {
            throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
        }
        return issueResponse(user, ip, req.deviceId(), req.deviceName(), newUser);
    }

    @Transactional
    public void resetPassword(AuthDtos.ResetPasswordRequest req) {
        verifySmsCode("reset", req.phone(), req.smsCode());
        validatePasswordStrength(req.newPassword());
        User user = findUserByPhone(req.phone());
        if (user == null || user.getDeletedAt() != null) {
            throw new BusinessException(ErrorCode.PHONE_NOT_REGISTERED);
        }
        LocalDateTime now = LocalDateTime.now();
        user.setPasswordHash(passwordHasher.hash(req.newPassword()));
        user.setTokenVersion((user.getTokenVersion() == null ? 0 : user.getTokenVersion()) + 1);
        user.setUpdatedAt(now);
        userMapper.updateById(user);
        tokenService.revokeAllSessions(user.getId());
    }

    /**
     * 登录页凭手机号 + 昵称修改密码（不依赖短信验证码）。
     * 已设置密码的账号需要同时验证旧密码；从未设置过密码的账号（短信/华为登录创建）可跳过旧密码。
     */
    @Transactional
    public void changePasswordByNickname(AuthDtos.ChangePasswordByNicknameRequest req) {
        User user = findUserByPhone(req.phone().trim());
        if (user == null || user.getDeletedAt() != null) {
            throw new BusinessException(ErrorCode.PHONE_NOT_REGISTERED);
        }
        if (!Boolean.TRUE.equals(user.getIsActive())) {
            throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
        }
        String accountNickname = user.getNickname() == null ? "" : user.getNickname().trim();
        if (accountNickname.isEmpty() || !accountNickname.equals(req.nickname().trim())) {
            throw new BusinessException(ErrorCode.NICKNAME_MISMATCH);
        }
        boolean hasPassword = !isBlank(user.getPasswordHash());
        if (hasPassword) {
            if (isBlank(req.oldPassword())) {
                throw new BusinessException(ErrorCode.OLD_PASSWORD_REQUIRED);
            }
            if (!passwordHasher.matches(req.oldPassword(), user.getPasswordHash())) {
                throw new BusinessException(ErrorCode.OLD_PASSWORD_WRONG);
            }
        }
        validatePasswordStrength(req.newPassword());
        LocalDateTime now = LocalDateTime.now();
        user.setPasswordHash(passwordHasher.hash(req.newPassword()));
        user.setTokenVersion((user.getTokenVersion() == null ? 0 : user.getTokenVersion()) + 1);
        user.setUpdatedAt(now);
        userMapper.updateById(user);
        tokenService.revokeAllSessions(user.getId());
    }

    @Transactional
    public AuthDtos.TokenResponse loginByHuawei(AuthDtos.HuaweiLoginRequest req, String ip) {
        HuaweiAuthClient.HuaweiAccount account = huaweiAuthClient.exchangeCode(req.authorizationCode());
        boolean newUser = false;
        UserHuawei binding = huaweiMapper.selectOne(new LambdaQueryWrapper<UserHuawei>()
                .eq(UserHuawei::getOpenid, account.openid()));
        User user;
        if (binding != null) {
            user = userMapper.selectById(binding.getUserId());
            if (user == null) {
                throw new BusinessException(ErrorCode.HUAWEI_AUTH_FAILED);
            }
            if (!Boolean.TRUE.equals(user.getIsActive()) || user.getDeletedAt() != null) {
                throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
            }
            if (isBlank(binding.getPhone()) && !isBlank(account.phone())) {
                binding.setPhone(account.phone());
                binding.setUpdatedAt(LocalDateTime.now());
                huaweiMapper.updateById(binding);
            }
        } else {
            String phone = isBlank(account.phone()) ? null : account.phone();
            User byPhone = phone == null ? null : findUserByPhone(phone);
            if (byPhone != null) {
                if (!Boolean.TRUE.equals(byPhone.getIsActive()) || byPhone.getDeletedAt() != null) {
                    throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
                }
                user = byPhone;
            } else {
                user = createUser(phone, null, "华为用户" + suffix(account.openid()));
                newUser = true;
            }
            UserHuawei hw = new UserHuawei();
            hw.setUserId(user.getId());
            hw.setOpenid(account.openid());
            hw.setUnionid(account.unionid() == null ? "" : account.unionid());
            hw.setPhone(phone == null ? "" : phone);
            LocalDateTime now = LocalDateTime.now();
            hw.setCreatedAt(now);
            hw.setUpdatedAt(now);
            huaweiMapper.insert(hw);
        }
        return issueResponse(user, ip, req.deviceId(), req.deviceName(), newUser);
    }

    public AuthDtos.TokenResponse refreshTokens(String refreshToken, String ip) {
        TokenService.IssuedTokens tokens = tokenService.refresh(refreshToken, ip);
        UserSession session = sessionMapper.selectById(tokens.sessionId());
        if (session == null) {
            throw new BusinessException(ErrorCode.REFRESH_TOKEN_INVALID);
        }
        User user = userMapper.selectById(session.getUserId());
        if (user == null) {
            throw new BusinessException(ErrorCode.REFRESH_TOKEN_INVALID);
        }
        AuthDtos.UserView view = new AuthDtos.UserView(user.getId(), maskPhone(user.getPhone()), user.getNickname(),
                user.getAvatarUrl(), user.getLearnGoal(), user.getCefrLevel(), false);
        return new AuthDtos.TokenResponse(tokens.accessToken(), tokens.refreshToken(), "Bearer", tokens.expiresIn(), view);
    }

    public void logout(Long userId, Long sessionId, String refreshToken) {
        if (refreshToken != null && !refreshToken.isBlank()) {
            tokenService.revokeByRefreshToken(refreshToken);
        }
        if (sessionId != null) {
            tokenService.revokeSession(userId, sessionId);
        }
    }

    // ------------------------------------------------------------------ 内部

    private AuthDtos.TokenResponse issueResponse(User user, String ip, String deviceId, String deviceName, boolean newUser) {
        TokenService.IssuedTokens tokens = tokenService.issue(user, deviceId, deviceName, ip);
        AuthDtos.UserView view = new AuthDtos.UserView(user.getId(), maskPhone(user.getPhone()), user.getNickname(),
                user.getAvatarUrl(), user.getLearnGoal(), user.getCefrLevel(), newUser);
        return new AuthDtos.TokenResponse(tokens.accessToken(), tokens.refreshToken(), "Bearer",
                tokens.expiresIn(), view);
    }

    private User createUser(String phone, String passwordHash, String nickname) {
        LocalDateTime now = LocalDateTime.now();
        User user = new User();
        user.setPhone(phone);
        user.setPasswordHash(passwordHash);
        user.setNickname(nickname);
        user.setAvatarUrl("");
        user.setLearnGoal("");
        user.setCefrLevel("B1");
        user.setTokenVersion(0);
        user.setIsActive(true);
        user.setCreatedAt(now);
        user.setUpdatedAt(now);
        userMapper.insert(user);

        UserSetting setting = new UserSetting();
        setting.setUserId(user.getId());
        setting.setDailyWordGoal(20);
        setting.setAccentType("en-GB");
        setting.setThemeCode("light");
        setting.setCreatedAt(now);
        setting.setUpdatedAt(now);
        settingMapper.insert(setting);

        quotaService.getOrInit(user.getId(), "free");
        return user;
    }

    private User findUserByPhone(String phone) {
        return userMapper.selectOne(new LambdaQueryWrapper<User>().eq(User::getPhone, phone));
    }

    private void validatePasswordStrength(String password) {
        boolean hasLetter = password.chars().anyMatch(Character::isLetter);
        boolean hasDigit = password.chars().anyMatch(Character::isDigit);
        if (password.length() < 8 || !hasLetter || !hasDigit) {
            throw new BusinessException(ErrorCode.PASSWORD_TOO_WEAK);
        }
    }

    private static String defaultNickname(String phone) {
        return "学习者" + phone.substring(phone.length() - 4);
    }

    private static String suffix(String openid) {
        return openid.length() <= 4 ? openid : openid.substring(openid.length() - 4);
    }

    public static String maskPhone(String phone) {
        if (phone == null || phone.isBlank()) {
            // 华为账号登录的新用户可能尚未绑定手机号，统一返回空串避免客户端拿到 null
            return "";
        }
        if (phone.length() < 7) {
            return phone;
        }
        return phone.substring(0, 3) + "****" + phone.substring(phone.length() - 4);
    }

    private static boolean isBlank(String s) {
        return s == null || s.isBlank();
    }

    private static String safeIp(String ip) {
        if (ip == null || ip.isBlank()) {
            return "unknown";
        }
        return ip.replace(':', '_');
    }

    private static String codeKey(String scene, String phone) {
        return "sms:code:" + scene + ":" + phone;
    }

    private static String failKey(String scene, String phone) {
        return "sms:code:fail:" + scene + ":" + phone;
    }

    private static long secondsUntilMidnight() {
        LocalDateTime now = LocalDateTime.now();
        return Duration.between(now, now.toLocalDate().plusDays(1).atStartOfDay()).getSeconds();
    }

    // 保留给管理端查询会话使用
    public UserSession findSession(Long sessionId) {
        return sessionMapper.selectById(sessionId);
    }

    public void updateLastActive(Long userId) {
        // 预留：可扩展记录最近活跃时间
    }

    public void bumpTokenVersion(Long userId) {
        userMapper.update(null, new LambdaUpdateWrapper<User>()
                .eq(User::getId, userId)
                .setSql("token_version = token_version + 1"));
    }
}
