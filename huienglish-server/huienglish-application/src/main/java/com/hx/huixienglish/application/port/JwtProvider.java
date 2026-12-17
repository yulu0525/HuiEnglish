package com.hx.huixienglish.application.port;

public interface JwtProvider {

    String createAccessToken(Long userId, Long sessionId, int tokenVersion);

    long accessTokenTtlSeconds();

    /** 校验并解析访问令牌，失败抛 BusinessException(TOKEN_INVALID / TOKEN_EXPIRED) */
    AccessTokenClaims parseAccessToken(String token);

    record AccessTokenClaims(Long userId, Long sessionId, int tokenVersion) {
    }
}
