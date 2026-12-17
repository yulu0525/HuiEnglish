package com.hx.huixienglish.api;

import com.hx.huixienglish.domain.service.Sm2Algorithm;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class Sm2AlgorithmTest {

    @Test
    void firstGoodReviewSchedulesOneDay() {
        Sm2Algorithm.Result r = Sm2Algorithm.next(2.5, 0, 0, 0, 4);
        assertEquals(1, r.intervalDays());
        assertEquals(1, r.reviewCount());
        assertEquals("learning", r.learnStatus());
        assertTrue(r.easeFactor() >= 2.5 && r.easeFactor() <= 2.8);
    }

    @Test
    void forgotResetsIntervalAndLapse() {
        Sm2Algorithm.Result r = Sm2Algorithm.next(2.5, 10, 3, 0, 0);
        assertEquals(0, r.intervalDays());
        assertEquals(0, r.reviewCount());
        assertEquals(1, r.lapseCount());
        assertEquals(2.3, r.easeFactor(), 0.001);
    }

    @Test
    void fuzzyReviewKeepsOneDayAndCounts() {
        Sm2Algorithm.Result r = Sm2Algorithm.next(2.5, 10, 3, 0, 2);
        assertEquals(1, r.intervalDays());
        assertEquals(0, r.reviewCount());
        assertEquals(1, r.lapseCount());
    }

    @Test
    void intervalIsCappedAt180AndBecomesMastered() {
        Sm2Algorithm.Result r = Sm2Algorithm.next(2.8, 100, 8, 0, 5);
        assertEquals(180, r.intervalDays());
        assertEquals("mastered", r.learnStatus());
    }

    @Test
    void easeFactorNeverBelowMin() {
        double ef = 2.5;
        int interval = 0;
        int reps = 0;
        int lapses = 0;
        for (int i = 0; i < 20; i++) {
            Sm2Algorithm.Result r = Sm2Algorithm.next(ef, interval, reps, lapses, 0);
            ef = r.easeFactor();
            interval = r.intervalDays();
            reps = r.reviewCount();
            lapses = r.lapseCount();
        }
        assertEquals(1.3, ef, 0.0001);
    }
}
