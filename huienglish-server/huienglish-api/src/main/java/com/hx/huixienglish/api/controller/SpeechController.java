package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.ReportDtos;
import com.hx.huixienglish.application.service.SpeechService;
import com.hx.huixienglish.application.support.ApiResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/speech")
@RequiredArgsConstructor
public class SpeechController {

    private final SpeechService speechService;

    @PostMapping("/token")
    public ApiResponse<ReportDtos.SpeechTokenResponse> token() {
        return ApiResponse.ok(speechService.issueToken(CurrentUser.userId()));
    }

    @PostMapping("/score")
    public ApiResponse<ReportDtos.SpeechScoreResponse> score(@RequestBody ReportDtos.RecordSpeechScoreRequest req) {
        return ApiResponse.ok(speechService.saveScore(CurrentUser.userId(), req));
    }
}
