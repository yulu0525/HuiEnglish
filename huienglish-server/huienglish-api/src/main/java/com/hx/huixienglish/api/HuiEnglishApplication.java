package com.hx.huixienglish.api;

import org.mybatis.spring.annotation.MapperScan;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

@SpringBootApplication(scanBasePackages = "com.hx.huixienglish")
@MapperScan("com.hx.huixienglish.domain.mapper")
public class HuiEnglishApplication {

    public static void main(String[] args) {
        SpringApplication.run(HuiEnglishApplication.class, args);
    }
}
