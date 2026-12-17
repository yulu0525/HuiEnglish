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
public class MonthlyReportJob extends QuartzJobBean {

    @Autowired
    private ReportService reportService;

    @Override
    protected void executeInternal(JobExecutionContext context) {
        LocalDate target = LocalDate.now().minusDays(1);
        int count = reportService.generateForAllUsers("month", target);
        log.info("[MonthlyReportJob] generated for date={} users={}", target, count);
    }
}
