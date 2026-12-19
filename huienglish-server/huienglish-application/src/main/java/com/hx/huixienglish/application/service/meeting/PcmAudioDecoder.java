package com.hx.huixienglish.application.service.meeting;

import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.io.ByteArrayInputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.TimeUnit;

/**
 * 会议音频解码器：把上传的音频解码为 16kHz 单声道 16bit PCM，用于提取说话人声学特征。
 * 支持 WAV（PCM 8/16/24/32bit、32bit float、多声道、任意采样率）、MP3（JLayer 纯 Java），
 * 其余格式（m4a/aac/flac/ogg 等）在服务器装有 ffmpeg 时自动调用 ffmpeg 解码；不可解码不影响转写，仅跳过特征提取。
 */
@Slf4j
@Component
public class PcmAudioDecoder {

    public static final int TARGET_SAMPLE_RATE = 16000;
    /** 特征提取最多使用前 2 小时音频，避免超长会议占满内存 */
    private static final int MAX_DECODE_SECONDS = 2 * 3600;

    public record DecodedAudio(short[] samples, int sampleRate, long durationMs, String sourceFormat) {
    }

    public DecodedAudio decode(String fileName, String contentType, byte[] data) {
        if (data == null || data.length < 16) {
            throw new AudioDecodeException("音频内容为空或过短");
        }
        String name = fileName == null ? "" : fileName.toLowerCase(Locale.ROOT);
        String type = contentType == null ? "" : contentType.toLowerCase(Locale.ROOT);
        if (looksLikeWav(data)) {
            return decodeWav(data);
        }
        if (name.endsWith(".mp3") || type.contains("mpeg") || type.contains("mp3")) {
            try {
                return decodeMp3(data);
            } catch (Exception e) {
                log.warn("mp3 decode failed file={} error={}, trying ffmpeg", fileName, e.getMessage());
                return decodeWithFfmpeg(fileName, data);
            }
        }
        return decodeWithFfmpeg(fileName, data);
    }

    // ------------------------------------------------------------ WAV

    private static boolean looksLikeWav(byte[] data) {
        return data.length >= 12 && data[0] == 'R' && data[1] == 'I' && data[2] == 'F' && data[3] == 'F'
                && data[8] == 'W' && data[9] == 'A' && data[10] == 'V' && data[11] == 'E';
    }

    private DecodedAudio decodeWav(byte[] data) {
        ByteBuffer buffer = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
        int audioFormat = -1;
        int channels = 1;
        int sampleRate = TARGET_SAMPLE_RATE;
        int bitsPerSample = 16;
        int dataOffset = -1;
        int dataLength = 0;
        int pos = 12;
        while (pos + 8 <= data.length) {
            int chunkSize = buffer.getInt(pos + 4);
            String chunkId = new String(data, pos, 4, StandardCharsets.US_ASCII);
            int body = pos + 8;
            if ("fmt ".equals(chunkId) && chunkSize >= 16 && body + 16 <= data.length) {
                audioFormat = buffer.getShort(body) & 0xFFFF;
                channels = Math.max(1, buffer.getShort(body + 2) & 0xFFFF);
                sampleRate = buffer.getInt(body + 4);
                bitsPerSample = buffer.getShort(body + 14) & 0xFFFF;
                if (audioFormat == 0xFFFE && chunkSize >= 26 && body + 26 <= data.length) {
                    // WAVE_FORMAT_EXTENSIBLE：子格式 GUID 前两字节即真实格式码
                    audioFormat = buffer.getShort(body + 24) & 0xFFFF;
                }
            } else if ("data".equals(chunkId)) {
                dataOffset = body;
                dataLength = Math.min(Math.max(0, chunkSize), data.length - body);
                break;
            }
            int next = body + chunkSize + (chunkSize & 1);
            if (next <= pos) {
                break;
            }
            pos = next;
        }
        if (dataOffset < 0 || dataLength <= 0) {
            throw new AudioDecodeException("WAV 文件缺少音频数据块");
        }
        if (sampleRate <= 0 || sampleRate > 192000) {
            throw new AudioDecodeException("WAV 采样率不合法：" + sampleRate);
        }
        int bytesPerSample = bitsPerSample / 8;
        if (bytesPerSample <= 0) {
            throw new AudioDecodeException("WAV 位深不合法：" + bitsPerSample);
        }
        int frameBytes = bytesPerSample * channels;
        int frames = Math.min(dataLength / frameBytes, sampleRate * MAX_DECODE_SECONDS);
        if (frames <= 0) {
            throw new AudioDecodeException("WAV 文件没有可解码的音频帧");
        }
        float[] mono = new float[frames];
        int p = dataOffset;
        for (int i = 0; i < frames; i++) {
            float sum = 0f;
            for (int c = 0; c < channels; c++) {
                sum += readWavSample(data, p, audioFormat, bitsPerSample);
                p += bytesPerSample;
            }
            mono[i] = sum / channels;
        }
        short[] samples = resampleToTarget(mono, sampleRate);
        return new DecodedAudio(samples, TARGET_SAMPLE_RATE, samples.length * 1000L / TARGET_SAMPLE_RATE, "wav");
    }

    private static float readWavSample(byte[] data, int offset, int format, int bits) {
        if (format == 3 && bits == 32) {
            return Float.intBitsToFloat(readIntLE(data, offset));
        }
        if (format == 3 && bits == 64) {
            return (float) Double.longBitsToDouble(readLongLE(data, offset));
        }
        if (bits == 8) {
            return ((data[offset] & 0xFF) - 128) / 128f;
        }
        if (bits == 16) {
            return (short) ((data[offset] & 0xFF) | (data[offset + 1] << 8)) / 32768f;
        }
        if (bits == 24) {
            int value = (data[offset] & 0xFF) | ((data[offset + 1] & 0xFF) << 8) | (data[offset + 2] << 16);
            return value / 8388608f;
        }
        if (bits == 32) {
            return readIntLE(data, offset) / 2147483648f;
        }
        throw new AudioDecodeException("不支持的 WAV 位深：" + bits);
    }

    private static int readIntLE(byte[] data, int offset) {
        return (data[offset] & 0xFF) | ((data[offset + 1] & 0xFF) << 8)
                | ((data[offset + 2] & 0xFF) << 16) | (data[offset + 3] << 24);
    }

    private static long readLongLE(byte[] data, int offset) {
        long value = 0;
        for (int i = 0; i < 8; i++) {
            value |= (long) (data[offset + i] & 0xFF) << (8 * i);
        }
        return value;
    }

    // ------------------------------------------------------------ MP3

    private DecodedAudio decodeMp3(byte[] data) {
        try {
            javazoom.jl.decoder.Bitstream bitstream = new javazoom.jl.decoder.Bitstream(new ByteArrayInputStream(data));
            javazoom.jl.decoder.Decoder decoder = new javazoom.jl.decoder.Decoder();
            javazoom.jl.decoder.Header header;
            List<short[]> chunks = new ArrayList<>();
            int sourceRate = 0;
            long totalSamples = 0;
            long maxSourceSamples = (long) MAX_DECODE_SECONDS * 48000;
            while ((header = bitstream.readFrame()) != null) {
                javazoom.jl.decoder.SampleBuffer output = (javazoom.jl.decoder.SampleBuffer) decoder.decodeFrame(header, bitstream);
                int channels = output.getChannelCount();
                short[] buf = output.getBuffer();
                int len = output.getBufferLength();
                if (sourceRate == 0) {
                    sourceRate = header.frequency();
                }
                if (channels <= 1) {
                    short[] copy = new short[len];
                    System.arraycopy(buf, 0, copy, 0, len);
                    chunks.add(copy);
                    totalSamples += len;
                } else {
                    int frames = len / channels;
                    short[] mono = new short[frames];
                    for (int i = 0; i < frames; i++) {
                        int sum = 0;
                        for (int c = 0; c < channels; c++) {
                            sum += buf[i * channels + c];
                        }
                        mono[i] = (short) (sum / channels);
                    }
                    chunks.add(mono);
                    totalSamples += frames;
                }
                bitstream.closeFrame();
                if (totalSamples >= maxSourceSamples) {
                    break;
                }
            }
            bitstream.close();
            if (sourceRate <= 0 || totalSamples == 0) {
                throw new AudioDecodeException("MP3 未解码出有效音频帧");
            }
            float[] merged = new float[(int) Math.min(totalSamples, Integer.MAX_VALUE - 8)];
            int offset = 0;
            for (short[] chunk : chunks) {
                for (short s : chunk) {
                    if (offset >= merged.length) {
                        break;
                    }
                    merged[offset++] = s / 32768f;
                }
            }
            if (offset < merged.length) {
                float[] trimmed = new float[offset];
                System.arraycopy(merged, 0, trimmed, 0, offset);
                merged = trimmed;
            }
            short[] samples = resampleToTarget(merged, sourceRate);
            return new DecodedAudio(samples, TARGET_SAMPLE_RATE, samples.length * 1000L / TARGET_SAMPLE_RATE, "mp3");
        } catch (AudioDecodeException e) {
            throw e;
        } catch (Exception e) {
            throw new AudioDecodeException("MP3 解码失败：" + e.getMessage());
        }
    }

    // ------------------------------------------------------------ ffmpeg 兜底

    private DecodedAudio decodeWithFfmpeg(String fileName, byte[] data) {
        Path dir = null;
        try {
            dir = Files.createTempDirectory("meeting-audio-");
            String suffix = extensionOf(fileName);
            Path input = dir.resolve("input" + suffix);
            Path output = dir.resolve("output.pcm");
            Path logFile = dir.resolve("ffmpeg.log");
            Files.write(input, data);
            ProcessBuilder builder = new ProcessBuilder("ffmpeg", "-v", "error", "-y", "-i", input.toString(),
                    "-t", String.valueOf(MAX_DECODE_SECONDS), "-vn", "-f", "s16le", "-acodec", "pcm_s16le",
                    "-ac", "1", "-ar", String.valueOf(TARGET_SAMPLE_RATE), output.toString());
            builder.redirectErrorStream(true);
            builder.redirectOutput(logFile.toFile());
            Process process = builder.start();
            boolean finished = process.waitFor(180, TimeUnit.SECONDS);
            if (!finished) {
                process.destroyForcibly();
                throw new AudioDecodeException("音频解码超时（ffmpeg）");
            }
            byte[] logs = Files.exists(logFile) ? Files.readAllBytes(logFile) : new byte[0];
            if (process.exitValue() != 0 || !Files.exists(output)) {
                String logText = new String(logs, StandardCharsets.UTF_8).replaceAll("\\s+", " ").trim();
                if (logText.length() > 160) {
                    logText = logText.substring(0, 160);
                }
                throw new AudioDecodeException("当前格式需要服务器安装 ffmpeg 才能提取说话人特征" + (logText.isEmpty() ? "" : "：" + logText));
            }
            byte[] pcm = Files.readAllBytes(output);
            int shortCount = pcm.length / 2;
            short[] samples = new short[shortCount];
            for (int i = 0; i < shortCount; i++) {
                samples[i] = (short) ((pcm[i * 2] & 0xFF) | (pcm[i * 2 + 1] << 8));
            }
            return new DecodedAudio(samples, TARGET_SAMPLE_RATE, samples.length * 1000L / TARGET_SAMPLE_RATE, "ffmpeg");
        } catch (AudioDecodeException e) {
            throw e;
        } catch (Exception e) {
            if (e instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
            String msg = e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage();
            throw new AudioDecodeException("当前音频格式无法解码（WAV/MP3 可直接处理，其他格式需服务器安装 ffmpeg）：" + msg);
        } finally {
            if (dir != null) {
                deleteDirQuietly(dir);
            }
        }
    }

    private static void deleteDirQuietly(Path dir) {
        try (var files = Files.list(dir)) {
            files.forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (Exception ignored) {
                    // 临时文件清理失败不影响主流程
                }
            });
            Files.deleteIfExists(dir);
        } catch (Exception ignored) {
            // 临时目录清理失败不影响主流程
        }
    }

    private static String extensionOf(String fileName) {
        if (fileName == null) {
            return ".bin";
        }
        int dot = fileName.lastIndexOf('.');
        if (dot < 0 || dot == fileName.length() - 1) {
            return ".bin";
        }
        String ext = fileName.substring(dot).replaceAll("[^A-Za-z0-9.]", "");
        return ext.length() > 10 ? ".bin" : ext;
    }

    // ------------------------------------------------------------ 重采样

    /** 将任意采样率的单声道 float PCM 转为 16k 单声道 16bit PCM；降采样时按窗口取均值抑制混叠 */
    private static short[] resampleToTarget(float[] mono, int sourceRate) {
        if (sourceRate == TARGET_SAMPLE_RATE) {
            short[] out = new short[mono.length];
            for (int i = 0; i < mono.length; i++) {
                out[i] = toPcm16(mono[i]);
            }
            return out;
        }
        int targetLength = (int) Math.max(1, Math.round((double) mono.length * TARGET_SAMPLE_RATE / sourceRate));
        short[] out = new short[targetLength];
        double step = (double) sourceRate / TARGET_SAMPLE_RATE;
        for (int i = 0; i < targetLength; i++) {
            double start = i * step;
            double end = Math.min(mono.length, Math.max(start + step, start + 1.0));
            int from = (int) Math.floor(start);
            int to = Math.min(mono.length, (int) Math.ceil(end));
            if (from >= mono.length) {
                break;
            }
            if (to <= from) {
                to = from + 1;
            }
            double sum = 0;
            for (int j = from; j < to; j++) {
                sum += mono[j];
            }
            out[i] = toPcm16((float) (sum / (to - from)));
        }
        return out;
    }

    private static short toPcm16(float value) {
        float clamped = Math.max(-1f, Math.min(1f, value));
        return (short) Math.round(clamped * 32767f);
    }

    public static class AudioDecodeException extends RuntimeException {
        public AudioDecodeException(String message) {
            super(message);
        }
    }
}
