package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

public final class AuthDtos {

    private AuthDtos() {
    }

    public record RegisterRequest(
            @NotBlank(message = "手机号不能为空")
            @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确")
            String phone,
            @NotBlank(message = "密码不能为空")
            @Size(min = 8, max = 64, message = "密码长度需为 8-64 位")
            String password,
            @NotBlank(message = "验证码不能为空")
            String smsCode) {
    }

    public record LoginPasswordRequest(
            @NotBlank(message = "手机号不能为空")
            @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确")
            String phone,
            @NotBlank(message = "密码不能为空")
            String password,
            String deviceId,
            String deviceName) {
    }

    public record SmsSendRequest(
            @NotBlank(message = "手机号不能为空")
            @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确")
            String phone,
            @NotBlank(message = "场景不能为空")
            String scene,
            String captchaToken) {
    }

    public record SmsSendResponse(long expiresInSeconds, long resendAfterSeconds, boolean captchaRequired) {
    }

    public record LoginSmsRequest(
            @NotBlank(message = "手机号不能为空")
            @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确")
            String phone,
            @NotBlank(message = "验证码不能为空")
            String smsCode,
            String deviceId,
            String deviceName) {
    }

    public record ResetPasswordRequest(
            @NotBlank(message = "手机号不能为空")
            @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确")
            String phone,
            @NotBlank(message = "验证码不能为空")
            String smsCode,
            @NotBlank(message = "新密码不能为空")
            @Size(min = 8, max = 64, message = "密码长度需为 8-64 位")
            String newPassword) {
    }

    /** 登录页修改密码：手机号 + 昵称匹配即可；已设置密码的账号需校验旧密码，无密码账号可留空旧密码 */
    public record ChangePasswordByNicknameRequest(
            @NotBlank(message = "手机号不能为空")
            @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确")
            String phone,
            @NotBlank(message = "昵称不能为空")
            String nickname,
            String oldPassword,
            @NotBlank(message = "新密码不能为空")
            @Size(min = 8, max = 64, message = "密码长度需为 8-64 位")
            String newPassword) {
    }

    public record RefreshRequest(@NotBlank(message = "刷新令牌不能为空") String refreshToken) {
    }

    public record LogoutRequest(String refreshToken) {
    }

    public record HuaweiLoginRequest(@NotBlank(message = "授权码不能为空") String authorizationCode,
                                     String deviceId,
                                     String deviceName) {
    }

    public record UserView(Long id, String phone, String nickname, String avatarUrl, String learnGoal,
                           String cefrLevel, boolean newUser) {
    }

    public record TokenResponse(String accessToken, String refreshToken, String tokenType, long expiresIn,
                                UserView user) {
    }
}
