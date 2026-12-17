package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.SceneDtos;
import com.hx.huixienglish.application.service.SceneService;
import com.hx.huixienglish.application.support.ApiResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/scenes")
@RequiredArgsConstructor
public class SceneController {

    private final SceneService sceneService;

    /** 场景清单：AI 生成并按全局缓存（refresh=true 重新生成覆盖） */
    @GetMapping
    public ApiResponse<SceneDtos.SceneCatalogResponse> catalog(
            @RequestParam(value = "refresh", required = false, defaultValue = "false") boolean refresh) {
        return ApiResponse.ok(sceneService.listScenes(CurrentUser.userId(), refresh));
    }

    /** 场景分组词汇：按场景由 AI 生成并缓存（refresh=true 重新生成覆盖） */
    @GetMapping("/{key}/words")
    public ApiResponse<SceneDtos.SceneWordsResponse> words(
            @PathVariable("key") String key,
            @RequestParam(value = "refresh", required = false, defaultValue = "false") boolean refresh) {
        return ApiResponse.ok(sceneService.getSceneWords(CurrentUser.userId(), key, refresh));
    }
}
