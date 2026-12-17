package com.hx.huixienglish.api.security;

public record AuthUser(Long userId, Long sessionId, Integer tokenVersion) {
}
