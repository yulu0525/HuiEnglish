package com.hx.huixienglish.jobs;

import com.hx.huixienglish.application.service.ReportService;
import lombok.extern.slf4j.Slf4j;
import org.quartz.DisallowConcurrentExecution;
import org.quartz.JobExecutionContext;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.scheduling.quartz.QuartzJobBean;

import java.time.LocalDate;

@Slf4j
@DisallowConcurrentExecution
public class WeeklyReportJob extends QuartzJobBean {

    @Autowired
    private ReportService reportService;

    @Override
    protected void executeInternal(JobExecutionContext context) {
        LocalDate target = LocalDate.now().minusDays(1);
        int count = reportService.generateForAllUsers("week", target);
        log.info("[WeeklyReportJob] generated for date={} users={}", target, count);
    }
}
