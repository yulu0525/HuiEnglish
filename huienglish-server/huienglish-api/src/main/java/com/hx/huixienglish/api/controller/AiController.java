package com.hx.huixienglish.api.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.AiDtos;
import com.hx.huixienglish.application.service.AiChatService;
import jakarta.validation.Valid;
import lombok.extern.slf4j.Slf4j;
import org.slf4j.MDC;
import org.springframework.http.MediaType;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.util.LinkedHashMap;
import java.util.Map;

@Slf4j
@RestController
@RequestMapping("/api/v1/ai")
public class AiController {

    private final AiChatService aiChatService;
    private final ThreadPoolTaskExecutor aiExecutor;
    private final ObjectMapper objectMapper;

    public AiController(AiChatService aiChatService,
                        @org.springframework.beans.factory.annotation.Qualifier("aiExecutor") ThreadPoolTaskExecutor aiExecutor,
                        ObjectMapper objectMapper) {
        this.aiChatService = aiChatService;
        this.aiExecutor = aiExecutor;
        this.objectMapper = objectMapper;
    }

    /**
     * AI 流式生成（SSE）。
     * 事件：delta {text} · done {promptTokens, completionTokens, durationMs, providerId, model, chars} · error {code, message, data}
     */
    @PostMapping(value = "/stream", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    public SseEmitter stream(@Valid @RequestBody AiDtos.AiStreamRequest req) {
        Long userId = CurrentUser.userId();
        String requestId = MDC.get("traceId");
        // 校验与额度扣减同步执行：失败直接抛 BusinessException，由全局异常处理返回 JSON 错误
        AiChatService.PreparedChat prepared = aiChatService.prepare(userId, requestId, req);

        SseEmitter emitter = new SseEmitter(180_000L);
        emitter.onTimeout(emitter::complete);
        emitter.onError(t -> emitter.complete());
        aiExecutor.execute(() -> aiChatService.execute(prepared, new AiChatService.ChatSink() {
            @Override
            public void onDelta(String delta) {
                Map<String, Object> payload = new LinkedHashMap<>();
                payload.put("text", delta);
                send(emitter, "delta", payload);
            }

            @Override
            public void onDone(AiChatService.DoneInfo info) {
                Map<String, Object> payload = new LinkedHashMap<>();
                payload.put("promptTokens", info.promptTokens());
                payload.put("completionTokens", info.completionTokens());
                payload.put("durationMs", info.durationMs());
                payload.put("providerId", info.providerId());
                payload.put("model", info.modelName());
                payload.put("chars", info.fullText() == null ? 0 : info.fullText().length());
                payload.put("articleId", info.articleId());
                send(emitter, "done", payload);
                emitter.complete();
            }

            @Override
            public void onError(int code, String message, Object data) {
                Map<String, Object> payload = new LinkedHashMap<>();
                payload.put("code", code);
                payload.put("message", message);
                payload.put("data", data);
                send(emitter, "error", payload);
                emitter.complete();
            }
        }));
        return emitter;
    }

    private void send(SseEmitter emitter, String event, Object data) {
        try {
            emitter.send(SseEmitter.event().name(event).data(objectMapper.writeValueAsString(data)));
        } catch (Exception e) {
            log.debug("sse send failed event={}", event);
        }
    }
}
