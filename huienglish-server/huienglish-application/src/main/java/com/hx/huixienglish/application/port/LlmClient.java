package com.hx.huixienglish.application.port;

import java.util.List;

public interface LlmClient {

    /**
     * 以 SSE 方式调用 OpenAI 兼容的 chat/completions 接口，逐段回调增量文本。
     */
    LlmResult stream(LlmCall call, java.util.function.Consumer<String> onDelta);

    /**
     * 非流式最小请求，用于运营后台「测试连接」。
     */
    LlmResult test(LlmCall call);

    record ChatMessage(String role, String content) {
    }

    record LlmCall(String baseUrl, String apiKey, String model, double temperature, int maxTokens,
                   List<ChatMessage> messages, int timeoutSeconds) {
    }

    record LlmResult(String content, int promptTokens, int completionTokens, long durationMs) {
    }
}
