package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.ReportDtos;
import com.hx.huixienglish.application.service.ReportService;
import com.hx.huixienglish.application.support.ApiResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/reports")
@RequiredArgsConstructor
public class ReportController {

    private final ReportService reportService;

    @GetMapping("/summary")
    public ApiResponse<ReportDtos.ReportResponse> summary(
            @RequestParam(name = "period", defaultValue = "week") String period,
            @RequestParam(name = "date", required = false) String date) {
        return ApiResponse.ok(reportService.summary(CurrentUser.userId(), period, date));
    }
}
