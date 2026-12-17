export interface Sm2Next {
  easeFactor: number;
  intervalDays: number;
  reviewCount: number;
  lapseCount: number;
  learnStatus: string;
  dueAt: number;
}

export const MIN_EASE_FACTOR: number = 1.3;
export const MAX_EASE_FACTOR: number = 2.8;
export const MAX_INTERVAL_DAYS: number = 180;

function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, value));
}

function round2(value: number): number {
  return Math.round(value * 100) / 100;
}

/**
 * SM-2 简化四档（与服务端 Sm2Algorithm.java 保持一致）
 * 0 忘记 · 2 模糊 · 4 认识 · 5 熟练
 */
export function sm2Next(easeFactor: number, intervalDays: number, reviewCount: number,
  lapseCount: number, grade: number): Sm2Next {
  let ef: number = easeFactor <= 0 ? 2.5 : easeFactor;
  let interval: number;
  let reps: number = reviewCount;
  let lapses: number = lapseCount;

  if (grade < 3) {
    lapses += 1;
    reps = 0;
    interval = grade === 0 ? 0 : 1;
    ef = clamp(ef - 0.2, MIN_EASE_FACTOR, MAX_EASE_FACTOR);
  } else {
    reps += 1;
    if (grade === 5) {
      interval = reps === 1 ? 1 : Math.round(intervalDays * ef * 1.3);
    } else if (grade === 4) {
      interval = reps === 1 ? 1 : Math.round(intervalDays * ef);
    } else {
      interval = reps === 1 ? 1 : Math.max(1, intervalDays);
    }
    ef = clamp(ef + (0.1 - (5 - grade) * 0.08), MIN_EASE_FACTOR, MAX_EASE_FACTOR);
  }

  interval = Math.min(interval, MAX_INTERVAL_DAYS);
  const status: string = interval >= 21 ? 'mastered' : 'learning';
  const dueAt: number = Date.now() + interval * 24 * 60 * 60 * 1000;
  return {
    easeFactor: round2(ef),
    intervalDays: interval,
    reviewCount: reps,
    lapseCount: lapses,
    learnStatus: status,
    dueAt: dueAt
  };
}
