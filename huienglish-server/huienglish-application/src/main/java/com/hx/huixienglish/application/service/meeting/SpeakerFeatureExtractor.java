package com.hx.huixienglish.application.service.meeting;

import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * 说话人声学特征提取：对会议中同一说话人的发言区间计算 MFCC 统计量（20 维均值 + 20 维标准差），
 * L2 归一化后作为该说话人在本次会议中的声纹特征向量，用于后续会议匹配已标记人员。
 * 纯 Java 实现，不依赖外部模型；只使用已分离出的说话人片段，不依赖音色做唯一判断，最终姓名支持人工校正。
 */
@Slf4j
@Component
public class SpeakerFeatureExtractor {

    public static final int FEATURE_VERSION = 1;
    private static final int SAMPLE_RATE = PcmAudioDecoder.TARGET_SAMPLE_RATE;
    private static final int FRAME_LEN = 400;      // 25ms
    private static final int FRAME_HOP = 160;      // 10ms
    private static final int FFT_SIZE = 512;
    private static final int MEL_BINS = 26;
    private static final int MFCC_COUNT = 20;
    private static final int MAX_FRAMES_PER_SPEAKER = 3200;
    private static final int MIN_VOICED_FRAMES = 24;

    private final double[][] melWeights = buildMelWeights();
    private final double[] hamming = buildHamming();
    private final double[][] dct = buildDct();

    public record TimeRange(int beginMs, int endMs) {
    }

    public record FeatureResult(double[] vector, long speechDurationMs, int frames, boolean ok, String quality, String reason) {
    }

    /**
     * @param audio      会议音频（16k 单声道）
     * @param ranges     同一说话人的全部发言时间段（毫秒）
     * @param minSpeechMs 最低有效语音时长
     */
    public FeatureResult extract(PcmAudioDecoder.DecodedAudio audio, List<TimeRange> ranges, int minSpeechMs) {
        if (audio == null || audio.samples() == null || audio.samples().length == 0) {
            return low("没有可用的音频数据");
        }
        if (ranges == null || ranges.isEmpty()) {
            return low("该说话人没有发言片段");
        }
        short[] samples = audio.samples();
        int totalSamples = samples.length;
        List<int[]> frameOffsets = new ArrayList<>();
        long totalRangeMs = 0;
        for (TimeRange range : ranges) {
            if (range == null || range.endMs() <= range.beginMs()) {
                continue;
            }
            long beginSample = Math.max(0L, range.beginMs() * 16L);
            long endSample = Math.min((long) totalSamples, range.endMs() * 16L);
            if (endSample - beginSample < FRAME_LEN) {
                continue;
            }
            totalRangeMs += (endSample - beginSample) * 1000L / SAMPLE_RATE;
            frameOffsets.add(new int[]{(int) beginSample, (int) endSample});
        }
        if (frameOffsets.isEmpty()) {
            return low("发言片段超出音频范围或过短");
        }
        long totalFrames = 0;
        for (int[] range : frameOffsets) {
            totalFrames += Math.max(0, (range[1] - range[0] - FRAME_LEN) / FRAME_HOP + 1);
        }
        int step = (int) Math.max(1, Math.ceil((double) totalFrames / MAX_FRAMES_PER_SPEAKER));

        List<double[]> features = new ArrayList<>();
        List<Double> energies = new ArrayList<>();
        double[] frame = new double[FRAME_LEN];
        for (int[] range : frameOffsets) {
            int start = range[0];
            int end = range[1];
            int frameIndex = 0;
            for (int pos = start; pos + FRAME_LEN <= end; pos += FRAME_HOP, frameIndex++) {
                if (frameIndex % step != 0) {
                    continue;
                }
                double rms = fillFrameAndRms(samples, pos, frame);
                if (rms < 0.0008) {
                    continue;
                }
                features.add(mfcc(frame));
                energies.add(rms);
            }
        }
        if (features.size() < 5) {
            return low("有效语音不足，无法提取稳定特征");
        }
        double[] sorted = new double[energies.size()];
        for (int i = 0; i < sorted.length; i++) {
            sorted[i] = energies.get(i);
        }
        Arrays.sort(sorted);
        double p70 = sorted[(int) Math.floor((sorted.length - 1) * 0.70)];
        double gate = Math.max(0.0015, p70 * 0.35);

        List<double[]> kept = new ArrayList<>();
        for (int i = 0; i < features.size(); i++) {
            if (energies.get(i) >= gate) {
                kept.add(features.get(i));
            }
        }
        if (kept.size() < MIN_VOICED_FRAMES) {
            return low("有效语音帧不足（" + kept.size() + " 帧），建议增加发言或提高录音音量");
        }
        int dim = MFCC_COUNT * 2;
        double[] mean = new double[MFCC_COUNT];
        double[] std = new double[MFCC_COUNT];
        for (double[] vec : kept) {
            for (int k = 0; k < MFCC_COUNT; k++) {
                mean[k] += vec[k];
            }
        }
        for (int k = 0; k < MFCC_COUNT; k++) {
            mean[k] /= kept.size();
        }
        for (double[] vec : kept) {
            for (int k = 0; k < MFCC_COUNT; k++) {
                double d = vec[k] - mean[k];
                std[k] += d * d;
            }
        }
        for (int k = 0; k < MFCC_COUNT; k++) {
            std[k] = Math.sqrt(std[k] / kept.size());
        }
        double[] vector = new double[dim];
        System.arraycopy(mean, 0, vector, 0, MFCC_COUNT);
        System.arraycopy(std, 0, vector, MFCC_COUNT, MFCC_COUNT);
        double norm = 0;
        for (double v : vector) {
            norm += v * v;
        }
        norm = Math.sqrt(norm);
        if (norm < 1e-9) {
            return low("声学特征能量过低");
        }
        for (int i = 0; i < dim; i++) {
            vector[i] /= norm;
        }
        long speechDurationMs = Math.min(totalRangeMs, (long) kept.size() * step * (FRAME_HOP * 1000L / SAMPLE_RATE));
        if (speechDurationMs < minSpeechMs) {
            return low("有效语音时长约 " + Math.max(1, speechDurationMs / 1000) + " 秒，低于 "
                    + Math.max(1, minSpeechMs / 1000) + " 秒，未保存声纹特征");
        }
        return new FeatureResult(vector, speechDurationMs, kept.size(), true, "ok", "");
    }

    private static FeatureResult low(String reason) {
        return new FeatureResult(null, 0, 0, false, "low", reason);
    }

    private static double fillFrameAndRms(short[] samples, int offset, double[] frame) {
        double energy = 0;
        for (int i = 0; i < FRAME_LEN; i++) {
            double v = samples[offset + i] / 32768.0;
            energy += v * v;
            frame[i] = v;
        }
        return Math.sqrt(energy / FRAME_LEN);
    }

    private double[] mfcc(double[] raw) {
        double[] x = new double[FFT_SIZE * 2];
        double prev = 0;
        for (int i = 0; i < FRAME_LEN; i++) {
            double v = raw[i];
            // 预加重 + 汉明窗；实部/虚部交错存储
            x[2 * i] = (v - 0.97 * prev) * hamming[i];
            prev = v;
        }
        fft(x);
        double[] melEnergies = new double[MEL_BINS];
        for (int m = 0; m < MEL_BINS; m++) {
            double sum = 0;
            double[] weights = melWeights[m];
            for (int k = 1; k <= FFT_SIZE / 2; k++) {
                double re = x[2 * k];
                double im = x[2 * k + 1];
                sum += (re * re + im * im) * weights[k];
            }
            melEnergies[m] = Math.log(Math.max(sum, 1e-10));
        }
        double[] out = new double[MFCC_COUNT];
        for (int c = 0; c < MFCC_COUNT; c++) {
            double sum = 0;
            double[] cos = dct[c];
            for (int m = 0; m < MEL_BINS; m++) {
                sum += melEnergies[m] * cos[m];
            }
            out[c] = sum;
        }
        return out;
    }

    /** 原地基 2 FFT，输入为实部/虚部交错数组 */
    private static void fft(double[] a) {
        int n = FFT_SIZE;
        int j = 0;
        for (int i = 1; i < n; i++) {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) {
                j ^= bit;
            }
            j ^= bit;
            if (i < j) {
                double tr = a[2 * i];
                double ti = a[2 * i + 1];
                a[2 * i] = a[2 * j];
                a[2 * i + 1] = a[2 * j + 1];
                a[2 * j] = tr;
                a[2 * j + 1] = ti;
            }
        }
        for (int len = 2; len <= n; len <<= 1) {
            double ang = -2 * Math.PI / len;
            double wlenR = Math.cos(ang);
            double wlenI = Math.sin(ang);
            for (int i = 0; i < n; i += len) {
                double wR = 1;
                double wI = 0;
                for (int k = 0; k < len / 2; k++) {
                    int u = 2 * (i + k);
                    int v = 2 * (i + k + len / 2);
                    double vr = a[v] * wR - a[v + 1] * wI;
                    double vi = a[v] * wI + a[v + 1] * wR;
                    a[v] = a[u] - vr;
                    a[v + 1] = a[u + 1] - vi;
                    a[u] += vr;
                    a[u + 1] += vi;
                    double nextR = wR * wlenR - wI * wlenI;
                    wI = wR * wlenI + wI * wlenR;
                    wR = nextR;
                }
            }
        }
    }

    private static double[] buildHamming() {
        double[] w = new double[FRAME_LEN];
        for (int i = 0; i < FRAME_LEN; i++) {
            w[i] = 0.54 - 0.46 * Math.cos(2 * Math.PI * i / (FRAME_LEN - 1));
        }
        return w;
    }

    private static double[][] buildDct() {
        double[][] table = new double[MFCC_COUNT][MEL_BINS];
        for (int c = 0; c < MFCC_COUNT; c++) {
            double scale = Math.sqrt(2.0 / MEL_BINS);
            for (int m = 0; m < MEL_BINS; m++) {
                // 跳过 c0（整体能量受音量影响大），取 c1..c20
                table[c][m] = scale * Math.cos(Math.PI * (c + 1) * (m + 0.5) / MEL_BINS);
            }
        }
        return table;
    }

    private static double[][] buildMelWeights() {
        double lowMel = hzToMel(60);
        double highMel = hzToMel(7600);
        double[] points = new double[MEL_BINS + 2];
        for (int i = 0; i < points.length; i++) {
            points[i] = melToHz(lowMel + (highMel - lowMel) * i / (points.length - 1));
        }
        int bins = FFT_SIZE / 2 + 1;
        double[][] weights = new double[MEL_BINS][bins];
        for (int m = 0; m < MEL_BINS; m++) {
            double left = points[m];
            double center = points[m + 1];
            double right = points[m + 2];
            for (int k = 0; k < bins; k++) {
                double freq = (double) k * SAMPLE_RATE / FFT_SIZE;
                if (freq > left && freq < right) {
                    weights[m][k] = freq <= center
                            ? (freq - left) / (center - left)
                            : (right - freq) / (right - center);
                }
            }
        }
        return weights;
    }

    private static double hzToMel(double hz) {
        return 2595.0 * Math.log10(1.0 + hz / 700.0);
    }

    private static double melToHz(double mel) {
        return 700.0 * (Math.pow(10.0, mel / 2595.0) - 1.0);
    }
}
