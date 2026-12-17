package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.AuthDtos;
import com.hx.huixienglish.application.dto.UserDtos;
import com.hx.huixienglish.application.service.UserService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1")
@RequiredArgsConstructor
public class UserController {

    private final UserService userService;

    @GetMapping("/user/me")
    public ApiResponse<UserDtos.MeResponse> me() {
        return ApiResponse.ok(userService.me(CurrentUser.userId(), CurrentUser.sessionId()));
    }

    @PatchMapping("/user/profile")
    public ApiResponse<AuthDtos.UserView> updateProfile(@Valid @RequestBody UserDtos.UpdateProfileRequest req) {
        return ApiResponse.ok(userService.updateProfile(CurrentUser.userId(), req));
    }

    @GetMapping("/user/settings")
    public ApiResponse<UserDtos.SettingView> setting() {
        return ApiResponse.ok(userService.getSetting(CurrentUser.userId()));
    }

    @PutMapping("/user/settings")
    public ApiResponse<UserDtos.SettingView> updateSetting(@Valid @RequestBody UserDtos.UpdateSettingRequest req) {
        return ApiResponse.ok(userService.updateSetting(CurrentUser.userId(), req));
    }

    @GetMapping("/sessions")
    public ApiResponse<List<UserDtos.SessionView>> sessions() {
        return ApiResponse.ok(userService.listSessions(CurrentUser.userId(), CurrentUser.sessionId()));
    }

    @DeleteMapping("/sessions/{sid}")
    public ApiResponse<Void> deleteSession(@PathVariable("sid") Long sid) {
        userService.revokeSession(CurrentUser.userId(), sid);
        return ApiResponse.ok();
    }

    @DeleteMapping("/user/account")
    public ApiResponse<UserDtos.AccountDeleteResponse> deleteAccount() {
        return ApiResponse.ok(userService.deleteAccount(CurrentUser.userId()));
    }
}
