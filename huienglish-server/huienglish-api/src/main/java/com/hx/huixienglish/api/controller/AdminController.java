package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.application.dto.AiDtos;
import com.hx.huixienglish.application.service.AdminService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 运营后台接口（服务端模型配置与用户额度）。鉴权：请求头 X-Admin-Token。
 */
@RestController
@RequestMapping("/api/v1/admin")
@RequiredArgsConstructor
public class AdminController {

    private final AdminService adminService;

    // ------------------------------ AI 模型配置 ------------------------------

    @GetMapping("/ai/providers")
    public ApiResponse<List<AiDtos.ProviderView>> listProviders() {
        return ApiResponse.ok(adminService.listProviders());
    }

    @PostMapping("/ai/providers")
    public ApiResponse<AiDtos.ProviderView> createProvider(@Valid @RequestBody AiDtos.CreateProviderRequest req) {
        return ApiResponse.ok(adminService.createProvider(req));
    }

    @PatchMapping("/ai/providers/{id}")
    public ApiResponse<AiDtos.ProviderView> updateProvider(@PathVariable("id") Long id,
                                                           @RequestBody AiDtos.UpdateProviderRequest req) {
        return ApiResponse.ok(adminService.updateProvider(id, req));
    }

    @PostMapping("/ai/providers/{id}/default")
    public ApiResponse<AiDtos.ProviderView> setDefault(@PathVariable("id") Long id) {
        return ApiResponse.ok(adminService.setDefaultProvider(id));
    }

    @PostMapping("/ai/providers/{id}/test")
    public ApiResponse<AiDtos.ProviderTestResponse> testProvider(@PathVariable("id") Long id) {
        return ApiResponse.ok(adminService.testProvider(id));
    }

    // ------------------------------ 额度配置 ------------------------------

    @GetMapping("/quota/plans")
    public ApiResponse<List<AiDtos.QuotaPlanView>> listPlans() {
        return ApiResponse.ok(adminService.listPlans());
    }

    @PatchMapping("/quota/plans/{id}")
    public ApiResponse<AiDtos.QuotaPlanView> updatePlan(@PathVariable("id") Long id,
                                                        @RequestBody AiDtos.UpdateQuotaPlanRequest req) {
        return ApiResponse.ok(adminService.updatePlan(id, req));
    }

    @PutMapping("/quota/users")
    public ApiResponse<UserQuotaView> setUserQuota(@RequestBody AiDtos.SetUserQuotaRequest req) {
        var quota = adminService.setUserQuota(req);
        return ApiResponse.ok(new UserQuotaView(quota.getUserId(), quota.getPlanCode(),
                quota.getDailyArticleQuota(), quota.getDailyArticleUsed(),
                quota.getDailySpeechQuota(), quota.getDailySpeechUsed(),
                quota.getMonthlyTokenQuota(), quota.getMonthlyTokenUsed(),
                quota.getQuotaDate() == null ? null : quota.getQuotaDate().toString(),
                quota.getQuotaMonth()));
    }

    public record UserQuotaView(Long userId, String planCode, Integer dailyArticleQuota, Integer dailyArticleUsed,
                                Integer dailySpeechQuota, Integer dailySpeechUsed, Long monthlyTokenQuota,
                                Long monthlyTokenUsed, String quotaDate, String quotaMonth) {
    }
}
