package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.WordDtos;
import com.hx.huixienglish.application.service.WordAssocService;
import com.hx.huixienglish.application.service.WordExamplesService;
import com.hx.huixienglish.application.support.ApiResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/words")
@RequiredArgsConstructor
public class WordAssocController {

    private final WordAssocService wordAssocService;
    private final WordExamplesService wordExamplesService;

    /** 单词四层联想：形近词 / 关联词 / 同类词 / 场景词（AI 生成并按词缓存） */
    @GetMapping("/assoc")
    public ApiResponse<WordDtos.WordAssocResponse> assoc(@RequestParam("word") String word) {
        return ApiResponse.ok(wordAssocService.get(CurrentUser.userId(), word));
    }

    /** 单词多条 AI 例句：不同词义/搭配/场景，含中文翻译（AI 生成并按词缓存，refresh=true 强制重生成） */
    @GetMapping("/examples")
    public ApiResponse<WordDtos.WordExamplesResponse> examples(
            @RequestParam("word") String word,
            @RequestParam(value = "count", required = false, defaultValue = "5") int count,
            @RequestParam(value = "refresh", required = false, defaultValue = "false") boolean refresh) {
        return ApiResponse.ok(wordExamplesService.get(CurrentUser.userId(), word, count, refresh));
    }
}
