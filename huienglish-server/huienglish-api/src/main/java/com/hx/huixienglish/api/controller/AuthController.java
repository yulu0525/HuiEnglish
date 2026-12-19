package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.AuthDtos;
import com.hx.huixienglish.application.service.AuthService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/auth")
@RequiredArgsConstructor
public class AuthController {

    private final AuthService authService;

    @PostMapping("/register")
    public ApiResponse<AuthDtos.TokenResponse> register(@Valid @RequestBody AuthDtos.RegisterRequest req,
                                                        HttpServletRequest http) {
        return ApiResponse.ok(authService.register(req, clientIp(http), null, null));
    }

    @PostMapping("/login/password")
    public ApiResponse<AuthDtos.TokenResponse> loginByPassword(@Valid @RequestBody AuthDtos.LoginPasswordRequest req,
                                                               HttpServletRequest http) {
        return ApiResponse.ok(authService.loginByPassword(req, clientIp(http)));
    }

    @PostMapping("/sms/send")
    public ApiResponse<AuthDtos.SmsSendResponse> sendSms(@Valid @RequestBody AuthDtos.SmsSendRequest req,
                                                         HttpServletRequest http) {
        return ApiResponse.ok(authService.sendSmsCode(req.phone(), req.scene(), req.captchaToken(), clientIp(http)));
    }

    @PostMapping("/login/sms")
    public ApiResponse<AuthDtos.TokenResponse> loginBySms(@Valid @RequestBody AuthDtos.LoginSmsRequest req,
                                                          HttpServletRequest http) {
        return ApiResponse.ok(authService.loginBySms(req, clientIp(http)));
    }

    @PostMapping("/login/huawei")
    public ApiResponse<AuthDtos.TokenResponse> loginByHuawei(@Valid @RequestBody AuthDtos.HuaweiLoginRequest req,
                                                             HttpServletRequest http) {
        return ApiResponse.ok(authService.loginByHuawei(req, clientIp(http)));
    }

    @PostMapping("/password/reset")
    public ApiResponse<Void> resetPassword(@Valid @RequestBody AuthDtos.ResetPasswordRequest req) {
        authService.resetPassword(req);
        return ApiResponse.ok();
    }

    @PostMapping("/password/change")
    public ApiResponse<Void> changePassword(@Valid @RequestBody AuthDtos.ChangePasswordByNicknameRequest req) {
        authService.changePasswordByNickname(req);
        return ApiResponse.ok();
    }

    @PostMapping("/token/refresh")
    public ApiResponse<AuthDtos.TokenResponse> refresh(@Valid @RequestBody AuthDtos.RefreshRequest req,
                                                       HttpServletRequest http) {
        return ApiResponse.ok(authService.refreshTokens(req.refreshToken(), clientIp(http)));
    }

    @PostMapping("/logout")
    public ApiResponse<Void> logout(@RequestBody(required = false) AuthDtos.LogoutRequest req) {
        Long userId = CurrentUser.userId();
        Long sessionId = CurrentUser.sessionId();
        authService.logout(userId, sessionId, req == null ? null : req.refreshToken());
        return ApiResponse.ok();
    }

    private static String clientIp(HttpServletRequest request) {
        String forwarded = request.getHeader("X-Forwarded-For");
        if (forwarded != null && !forwarded.isBlank()) {
            String first = forwarded.split(",")[0].trim();
            if (!first.isEmpty()) {
                return first;
            }
        }
        String realIp = request.getHeader("X-Real-IP");
        if (realIp != null && !realIp.isBlank()) {
            return realIp.trim();
        }
        return request.getRemoteAddr();
    }
}
