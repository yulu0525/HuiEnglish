package com.hx.huixienglish.api.security;

import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;

public final class CurrentUser {

    private CurrentUser() {
    }

    public static AuthUser get() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !(auth.getPrincipal() instanceof AuthUser user)) {
            throw new BusinessException(ErrorCode.TOKEN_INVALID);
        }
        return user;
    }

    public static Long userId() {
        return get().userId();
    }

    public static Long sessionId() {
        return get().sessionId();
    }
}
