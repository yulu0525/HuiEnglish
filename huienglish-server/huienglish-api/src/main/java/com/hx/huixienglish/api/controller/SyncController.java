package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.SyncDtos;
import com.hx.huixienglish.application.service.SyncService;
import com.hx.huixienglish.application.support.ApiResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/sync")
@RequiredArgsConstructor
public class SyncController {

    private final SyncService syncService;

    @GetMapping("/pull")
    public ApiResponse<SyncDtos.PullResponse> pull(@RequestParam(name = "cursor", required = false) String cursor,
                                                   @RequestParam(name = "limit", required = false) Integer limit) {
        return ApiResponse.ok(syncService.pull(CurrentUser.userId(), cursor, limit));
    }

    @PostMapping("/push")
    public ApiResponse<SyncDtos.PushResponse> push(@RequestBody SyncDtos.PushRequest req) {
        return ApiResponse.ok(syncService.push(CurrentUser.userId(), req));
    }
}
