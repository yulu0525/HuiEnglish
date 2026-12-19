package com.hx.huixienglish.application.port;

import java.util.List;

/**
 * 会议音频转写端口（带时间戳与说话人分离）。
 * 默认对接阿里云百炼 Paraformer-v2 录音文件识别。
 */
public interface MeetingAudioTranscriber {

    String provider();

    boolean isConfigured();

    String configurationHint();

    AsrResult transcribe(AsrRequest request);

    record AsrRequest(String audioUrl, String fileName, int expectedSpeakers, boolean diarizationEnabled) {
    }

    /** 一条带时间戳的发言（speakerKey 由转写服务的 speaker_id 归一化得到，如 S0） */
    record Utterance(String speakerKey, int beginMs, int endMs, String text) {
    }

    record AsrResult(String provider, String taskId, long durationMs, List<Utterance> utterances) {
    }
}
