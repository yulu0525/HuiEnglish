package com.hx.huixienglish.api.config;

import com.hx.huixienglish.application.config.AppProperties;
import lombok.RequiredArgsConstructor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;

@Configuration
@RequiredArgsConstructor
public class ExecutorConfig {

    private final AppProperties properties;

    /**
     * AI 流式生成专用线程池（JDK 17 无虚拟线程，使用有界线程池隔离慢请求）。
     */
    @Bean(name = "aiExecutor")
    public ThreadPoolTaskExecutor aiExecutor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        executor.setCorePoolSize(4);
        executor.setMaxPoolSize(16);
        executor.setQueueCapacity(64);
        executor.setThreadNamePrefix("ai-stream-");
        executor.setWaitForTasksToCompleteOnShutdown(true);
        executor.setAwaitTerminationSeconds(20);
        executor.initialize();
        return executor;
    }

    /**
     * 会议转写与总结线程池：转写任务会阻塞轮询异步任务，线程数与队列需有界，避免拖垮 Web 线程。
     */
    @Bean(name = "meetingExecutor")
    public ThreadPoolTaskExecutor meetingExecutor() {
        AppProperties.Meeting cfg = properties.getMeeting();
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        executor.setCorePoolSize(Math.max(1, cfg.getWorkerCoreSize()));
        executor.setMaxPoolSize(Math.max(1, cfg.getWorkerMaxSize()));
        executor.setQueueCapacity(Math.max(1, cfg.getWorkerQueueCapacity()));
        executor.setThreadNamePrefix("meeting-asr-");
        executor.setWaitForTasksToCompleteOnShutdown(false);
        executor.initialize();
        return executor;
    }
}
