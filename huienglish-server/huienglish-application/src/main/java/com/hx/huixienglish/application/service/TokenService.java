package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.JwtProvider;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.User;
import com.hx.huixienglish.domain.entity.UserSession;
import com.hx.huixienglish.domain.mapper.UserMapper;
import com.hx.huixienglish.domain.mapper.UserSessionMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.LocalDateTime;
import java.util.Base64;
import java.util.HexFormat;

@Service
@RequiredArgsConstructor
public class TokenService {

    private static final SecureRandom RANDOM = new SecureRandom();

    private final JwtProvider jwtProvider;
    private final UserSessionMapper sessionMapper;
    private final UserMapper userMapper;
    private final AppProperties properties;

    public record IssuedTokens(String accessToken, String refreshToken, long expiresIn, Long sessionId) {
    }

    public IssuedTokens issue(User user, String deviceId, String deviceName, String ip) {
        String refreshToken = newRefreshToken();
        LocalDateTime now = LocalDateTime.now();
        UserSession session = new UserSession();
        session.setUserId(user.getId());
        session.setRefreshTokenHash(sha256Hex(refreshToken));
        session.setDeviceId(deviceId == null ? "" : deviceId);
        session.setDeviceName(deviceName == null ? "" : deviceName);
        session.setIpAddress(ip == null ? "" : ip);
        session.setExpiresAt(now.plusDays(properties.getJwt().getRefreshTokenDays()));
        session.setCreatedAt(now);
        session.setUpdatedAt(now);
        sessionMapper.insert(session);

        String accessToken = jwtProvider.createAccessToken(user.getId(), session.getId(), user.getTokenVersion());
        return new IssuedTokens(accessToken, refreshToken, jwtProvider.accessTokenTtlSeconds(), session.getId());
    }

    public IssuedTokens refresh(String refreshToken, String ip) {
        String hash = sha256Hex(refreshToken);
        UserSession session = sessionMapper.selectOne(new LambdaQueryWrapper<UserSession>()
                .eq(UserSession::getRefreshTokenHash, hash));
        if (session == null) {
            throw new BusinessException(ErrorCode.REFRESH_TOKEN_INVALID);
        }
        if (session.getRevokedAt() != null) {
            // 复用检测：已吊销的刷新令牌再次出现，视为令牌泄露，吊销该用户全部会话
            revokeAllSessions(session.getUserId());
            throw new BusinessException(ErrorCode.REFRESH_TOKEN_REUSED);
        }
        LocalDateTime now = LocalDateTime.now();
        if (session.getExpiresAt().isBefore(now)) {
            session.setRevokedAt(now);
            session.setUpdatedAt(now);
            sessionMapper.updateById(session);
            throw new BusinessException(ErrorCode.REFRESH_TOKEN_INVALID);
        }
        User user = userMapper.selectById(session.getUserId());
        if (user == null || !Boolean.TRUE.equals(user.getIsActive()) || user.getDeletedAt() != null) {
            throw new BusinessException(ErrorCode.ACCOUNT_DISABLED);
        }
        // 轮换：旧 refresh 立即失效，同一会话签出新的 refresh
        String newRefresh = newRefreshToken();
        session.setRefreshTokenHash(sha256Hex(newRefresh));
        session.setExpiresAt(now.plusDays(properties.getJwt().getRefreshTokenDays()));
        session.setIpAddress(ip == null ? "" : ip);
        session.setUpdatedAt(now);
        sessionMapper.updateById(session);

        String accessToken = jwtProvider.createAccessToken(user.getId(), session.getId(), user.getTokenVersion());
        return new IssuedTokens(accessToken, newRefresh, jwtProvider.accessTokenTtlSeconds(), session.getId());
    }

    public void revokeByRefreshToken(String refreshToken) {
        if (refreshToken == null || refreshToken.isBlank()) {
            return;
        }
        UserSession session = sessionMapper.selectOne(new LambdaQueryWrapper<UserSession>()
                .eq(UserSession::getRefreshTokenHash, sha256Hex(refreshToken)));
        if (session != null && session.getRevokedAt() == null) {
            LocalDateTime now = LocalDateTime.now();
            session.setRevokedAt(now);
            session.setUpdatedAt(now);
            sessionMapper.updateById(session);
        }
    }

    public void revokeSession(Long userId, Long sessionId) {
        UserSession session = sessionMapper.selectById(sessionId);
        if (session == null || !session.getUserId().equals(userId)) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "会话不存在");
        }
        if (session.getRevokedAt() == null) {
            LocalDateTime now = LocalDateTime.now();
            session.setRevokedAt(now);
            session.setUpdatedAt(now);
            sessionMapper.updateById(session);
        }
    }

    public void revokeAllSessions(Long userId) {
        LocalDateTime now = LocalDateTime.now();
        sessionMapper.update(null, new LambdaUpdateWrapper<UserSession>()
                .eq(UserSession::getUserId, userId)
                .isNull(UserSession::getRevokedAt)
                .set(UserSession::getRevokedAt, now)
                .set(UserSession::getUpdatedAt, now));
    }

    public static String sha256Hex(String input) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(md.digest(input.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 unavailable", e);
        }
    }

    private static String newRefreshToken() {
        byte[] bytes = new byte[48];
        RANDOM.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }
}
