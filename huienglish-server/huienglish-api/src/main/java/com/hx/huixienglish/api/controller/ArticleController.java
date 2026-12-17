package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.ArticleDtos;
import com.hx.huixienglish.application.service.ArticleService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/articles")
@RequiredArgsConstructor
public class ArticleController {

    private final ArticleService articleService;

    @GetMapping
    public ApiResponse<List<ArticleDtos.ArticleSummary>> list(
            @RequestParam(name = "includeHidden", defaultValue = "false") boolean includeHidden) {
        return ApiResponse.ok(articleService.list(CurrentUser.userId(), includeHidden));
    }

    @GetMapping("/{id}")
    public ApiResponse<ArticleDtos.ArticleDetail> detail(@PathVariable("id") Long id) {
        return ApiResponse.ok(articleService.detail(CurrentUser.userId(), id));
    }

    @PatchMapping("/{id}")
    public ApiResponse<ArticleDtos.ArticleSummary> update(@PathVariable("id") Long id,
                                                          @Valid @RequestBody ArticleDtos.UpdateArticleRequest req) {
        return ApiResponse.ok(articleService.update(CurrentUser.userId(), id, req));
    }

    @DeleteMapping("/{id}")
    public ApiResponse<Void> delete(@PathVariable("id") Long id) {
        articleService.delete(CurrentUser.userId(), id);
        return ApiResponse.ok();
    }

    @PostMapping("/{id}/translate")
    public ApiResponse<ArticleDtos.TranslateResponse> translate(@PathVariable("id") Long id) {
        return ApiResponse.ok(articleService.translate(CurrentUser.userId(), id));
    }
}
