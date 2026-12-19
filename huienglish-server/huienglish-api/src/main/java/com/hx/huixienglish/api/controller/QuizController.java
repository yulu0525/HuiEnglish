package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.QuizDtos;
import com.hx.huixienglish.application.service.QuizService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 单词测评云端记录：上传每批测评清单（clientUuid 幂等）、查询历史批次与逐词明细。
 * 全部接口需登录，数据按当前用户隔离。
 */
@RestController
@RequestMapping("/api/v1/quiz")
@RequiredArgsConstructor
public class QuizController {

    private final QuizService quizService;

    /** 上传一批单词测评（含逐词明细）；重复上传同一 clientUuid 返回已保存记录 */
    @PostMapping("/sessions")
    public ApiResponse<QuizDtos.QuizSessionView> saveSession(
            @Valid @RequestBody QuizDtos.SaveSessionRequest req) {
        return ApiResponse.ok(quizService.saveSession(CurrentUser.userId(), req));
    }

    /** 最近测评记录（含逐词明细），按完成时间倒序 */
    @GetMapping("/sessions")
    public ApiResponse<List<QuizDtos.QuizSessionView>> listSessions(
            @RequestParam(name = "limit", required = false) Integer limit) {
        return ApiResponse.ok(quizService.listSessions(CurrentUser.userId(), limit));
    }

    @GetMapping("/sessions/{clientUuid}")
    public ApiResponse<QuizDtos.QuizSessionView> getSession(@PathVariable String clientUuid) {
        return ApiResponse.ok(quizService.getSession(CurrentUser.userId(), clientUuid));
    }
}
