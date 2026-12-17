package com.hx.huixienglish.domain.service;

/**
 * SM-2 简化四档算法（与客户端 core/review/Sm2.ets 保持一致）。
 * 评分：0 忘记 / 2 模糊 / 4 认识 / 5 熟练。
 * 说明：算法内部沿用 easeFactor / intervalDays 语义，落库时由 Repository 映射到规范列名。
 */
public final class Sm2Algorithm {

    public static final double MIN_EASE_FACTOR = 1.3;
    public static final double MAX_EASE_FACTOR = 2.8;
    public static final int MAX_INTERVAL_DAYS = 180;

    private Sm2Algorithm() {
    }

    public record Result(double easeFactor, int intervalDays, int reviewCount, int lapseCount, String learnStatus) {
    }

    public static Result next(double easeFactor, int intervalDays, int reviewCount, int lapseCount, int grade) {
        double ef = easeFactor <= 0 ? 2.5 : easeFactor;
        int interval;
        int reps = reviewCount;
        int lapses = lapseCount;

        if (grade < 3) {
            // 忘记 / 模糊：重置间隔，难度因子下调
            lapses += 1;
            reps = 0;
            interval = grade == 0 ? 0 : 1;
            ef = clamp(ef - 0.2, MIN_EASE_FACTOR, MAX_EASE_FACTOR);
        } else {
            reps += 1;
            interval = switch (grade) {
                case 5 -> reps == 1 ? 1 : (int) Math.round(intervalDays * ef * 1.3);
                case 4 -> reps == 1 ? 1 : (int) Math.round(intervalDays * ef);
                default -> reps == 1 ? 1 : Math.max(1, intervalDays);
            };
            ef = clamp(ef + (0.1 - (5 - grade) * 0.08), MIN_EASE_FACTOR, MAX_EASE_FACTOR);
        }

        interval = Math.min(interval, MAX_INTERVAL_DAYS);
        String status = interval >= 21 ? "mastered" : "learning";
        return new Result(round2(ef), interval, reps, lapses, status);
    }

    private static double clamp(double value, double min, double max) {
        return Math.max(min, Math.min(max, value));
    }

    private static double round2(double value) {
        return Math.round(value * 100) / 100.0;
    }
}
