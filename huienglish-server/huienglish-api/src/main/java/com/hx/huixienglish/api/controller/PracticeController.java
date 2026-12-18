package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.PracticeDtos;
import com.hx.huixienglish.application.service.PracticeService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/practice")
@RequiredArgsConstructor
public class PracticeController {

    private final PracticeService practiceService;

    /** AI 造句批改：非流式返回结构化评分、问题清单与更地道版本 */
    @PostMapping("/evaluate")
    public ApiResponse<PracticeDtos.EvaluateResponse> evaluate(@Valid @RequestBody PracticeDtos.EvaluateRequest req) {
        return ApiResponse.ok(practiceService.evaluate(CurrentUser.userId(), req));
    }
}
