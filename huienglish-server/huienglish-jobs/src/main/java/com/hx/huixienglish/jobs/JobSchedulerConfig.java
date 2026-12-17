package com.hx.huixienglish.jobs;

import org.quartz.CronScheduleBuilder;
import org.quartz.JobBuilder;
import org.quartz.JobDetail;
import org.quartz.Trigger;
import org.quartz.TriggerBuilder;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * 报表预聚合调度（与方案一致的触发时间）：
 * 日报 00:05 · 周报周一 00:10 · 月报 1 日 00:20 · 年报 1 月 1 日 00:30
 * Quartz 使用内存 JobStore（单实例）；多实例部署请改用 JDBC JobStore 或 XXL-Job。
 */
@Configuration
public class JobSchedulerConfig {

    @Bean
    public JobDetail dailyReportJobDetail() {
        return JobBuilder.newJob(DailyReportJob.class)
                .withIdentity("dailyReportJob", "report")
                .withDescription("日报预聚合")
                .storeDurably()
                .build();
    }

    @Bean
    public Trigger dailyReportTrigger() {
        return TriggerBuilder.newTrigger()
                .forJob(dailyReportJobDetail())
                .withIdentity("dailyReportTrigger", "report")
                .withSchedule(CronScheduleBuilder.cronSchedule("0 5 0 * * ?").withMisfireHandlingInstructionFireAndProceed())
                .build();
    }

    @Bean
    public JobDetail weeklyReportJobDetail() {
        return JobBuilder.newJob(WeeklyReportJob.class)
                .withIdentity("weeklyReportJob", "report")
                .withDescription("周报预聚合")
                .storeDurably()
                .build();
    }

    @Bean
    public Trigger weeklyReportTrigger() {
        return TriggerBuilder.newTrigger()
                .forJob(weeklyReportJobDetail())
                .withIdentity("weeklyReportTrigger", "report")
                .withSchedule(CronScheduleBuilder.cronSchedule("0 10 0 ? * MON").withMisfireHandlingInstructionFireAndProceed())
                .build();
    }

    @Bean
    public JobDetail monthlyReportJobDetail() {
        return JobBuilder.newJob(MonthlyReportJob.class)
                .withIdentity("monthlyReportJob", "report")
                .withDescription("月报预聚合")
                .storeDurably()
                .build();
    }

    @Bean
    public Trigger monthlyReportTrigger() {
        return TriggerBuilder.newTrigger()
                .forJob(monthlyReportJobDetail())
                .withIdentity("monthlyReportTrigger", "report")
                .withSchedule(CronScheduleBuilder.cronSchedule("0 20 0 1 * ?").withMisfireHandlingInstructionFireAndProceed())
                .build();
    }

    @Bean
    public JobDetail yearlyReportJobDetail() {
        return JobBuilder.newJob(YearlyReportJob.class)
                .withIdentity("yearlyReportJob", "report")
                .withDescription("年报预聚合")
                .storeDurably()
                .build();
    }

    @Bean
    public Trigger yearlyReportTrigger() {
        return TriggerBuilder.newTrigger()
                .forJob(yearlyReportJobDetail())
                .withIdentity("yearlyReportTrigger", "report")
                .withSchedule(CronScheduleBuilder.cronSchedule("0 30 0 1 1 ?").withMisfireHandlingInstructionFireAndProceed())
                .build();
    }
}
