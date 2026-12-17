package com.hx.huixienglish.domain.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.hx.huixienglish.domain.entity.UserQuota;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

import java.time.LocalDate;

public interface UserQuotaMapper extends BaseMapper<UserQuota> {

    @Update("UPDATE hx_user_quota SET daily_article_used = daily_article_used + 1 " +
            "WHERE user_id = #{userId} AND quota_date = #{quotaDate} AND daily_article_used < daily_article_quota")
    int consumeArticle(@Param("userId") Long userId, @Param("quotaDate") LocalDate quotaDate);

    @Update("UPDATE hx_user_quota SET daily_speech_used = daily_speech_used + 1 " +
            "WHERE user_id = #{userId} AND quota_date = #{quotaDate} AND daily_speech_used < daily_speech_quota")
    int consumeSpeech(@Param("userId") Long userId, @Param("quotaDate") LocalDate quotaDate);

    @Update("UPDATE hx_user_quota SET monthly_token_used = monthly_token_used + #{tokens} " +
            "WHERE user_id = #{userId} AND quota_month = #{quotaMonth} AND monthly_token_used + #{tokens} <= monthly_token_quota")
    int consumeTokens(@Param("userId") Long userId, @Param("quotaMonth") String quotaMonth, @Param("tokens") long tokens);
}
