package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.TipDtos;
import com.hx.huixienglish.application.service.TipService;
import com.hx.huixienglish.application.support.ApiResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/tips")
@RequiredArgsConstructor
public class TipController {

    private final TipService tipService;

    /** 英语使用技巧列表：按分类 / 水平筛选，游标分页（cursor 为上一页最后一条 id） */
    @GetMapping
    public ApiResponse<TipDtos.TipListResponse> list(
            @RequestParam(value = "domain", required = false) String domain,
            @RequestParam(value = "level", required = false) String level,
            @RequestParam(value = "cursor", required = false) Long cursor,
            @RequestParam(value = "limit", required = false, defaultValue = "12") Integer limit) {
        return ApiResponse.ok(tipService.list(CurrentUser.userId(), domain, level, cursor, limit));
    }

    /** 每日技巧：全站按日期轮换一条 */
    @GetMapping("/daily")
    public ApiResponse<TipDtos.TipDailyResponse> daily() {
        return ApiResponse.ok(tipService.daily(CurrentUser.userId()));
    }

    /** 标记技巧已读：首次阅读时 firstRead=true，客户端据此累计日报 tipReadCount */
    @PostMapping("/{id}/read")
    public ApiResponse<TipDtos.TipReadResponse> read(@PathVariable("id") Long id) {
        return ApiResponse.ok(tipService.markRead(CurrentUser.userId(), id));
    }

    /** 提交 30 秒微练习答案，返回是否正确、正确答案与解析 */
    @PostMapping("/{id}/drill")
    public ApiResponse<TipDtos.TipDrillResponse> drill(@PathVariable("id") Long id,
                                                       @RequestBody(required = false) TipDtos.TipDrillRequest req) {
        return ApiResponse.ok(tipService.drill(CurrentUser.userId(), id, req));
    }
}
