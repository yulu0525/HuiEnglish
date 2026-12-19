package com.hx.huixienglish.application.support;

public enum ErrorCode {
    OK(0, "ok"),
    PARAM_INVALID(10001, "参数不合法"),
    PHONE_FORMAT_INVALID(10002, "手机号格式不正确"),
    SMS_CODE_INVALID(10010, "验证码错误或已过期"),
    SMS_SEND_TOO_FREQUENT(10011, "验证码发送过于频繁，请稍后再试"),
    SMS_DAILY_LIMIT(10012, "今日验证码发送次数已达上限"),
    SMS_IP_LIMIT(10013, "当前网络请求过于频繁"),
    SMS_NEED_CAPTCHA(10014, "请先完成图形验证"),
    SMS_SEND_FAILED(10015, "短信发送失败，请稍后重试"),
    PHONE_ALREADY_REGISTERED(10020, "该手机号已注册"),
    PHONE_NOT_REGISTERED(10021, "该手机号尚未注册"),
    PASSWORD_WRONG(10022, "手机号或密码错误"),
    LOGIN_LOCKED(10023, "登录失败次数过多，请 15 分钟后再试"),
    PASSWORD_TOO_WEAK(10024, "密码强度不足，至少 8 位且包含字母与数字"),
    ACCOUNT_DISABLED(10025, "账号不可用或已注销"),
    NICKNAME_MISMATCH(10026, "手机号或昵称不匹配"),
    OLD_PASSWORD_REQUIRED(10027, "该账号已设置密码，请输入旧密码"),
    OLD_PASSWORD_WRONG(10028, "旧密码不正确"),
    TOKEN_INVALID(10030, "登录状态已失效，请重新登录"),
    TOKEN_EXPIRED(10031, "登录已过期"),
    REFRESH_TOKEN_INVALID(10032, "刷新令牌无效"),
    REFRESH_TOKEN_REUSED(10033, "会话异常，请重新登录"),
    HUAWEI_AUTH_FAILED(10040, "华为账号授权失败"),
    NOT_FOUND(40400, "资源不存在"),
    SYNC_CURSOR_INVALID(20001, "同步游标不合法"),
    SYNC_BATCH_TOO_LARGE(20002, "单次同步条数超过上限"),
    REPORT_PERIOD_INVALID(30001, "报表周期不合法"),
    REPORT_DATE_INVALID(30002, "报表日期不合法"),
    AI_PROVIDER_NOT_CONFIGURED(40001, "AI 模型尚未配置"),
    AI_PROVIDER_DISABLED(40002, "AI 模型不可用"),
    AI_ARTICLE_QUOTA_EXCEEDED(40021, "今日 AI 文章次数已用完"),
    AI_TOKEN_QUOTA_EXCEEDED(40022, "本月 token 额度已用完"),
    AI_CONTENT_BLOCKED(40023, "内容不符合规范，请调整后重试"),
    AI_UPSTREAM_FAILED(40024, "AI 服务暂时不可用，请稍后重试"),
    AI_SCENE_INVALID(40025, "不支持的 AI 场景"),
    SPEECH_QUOTA_EXCEEDED(40031, "今日口语评测次数已用完"),
    SPEECH_NOT_CONFIGURED(40032, "语音评测服务尚未配置"),
    MEETING_AUDIO_INVALID(40041, "会议音频不合法或超出大小限制"),
    MEETING_STORAGE_NOT_CONFIGURED(40042, "会议音频存储尚未配置"),
    MEETING_ASR_NOT_CONFIGURED(40043, "会议转写服务尚未配置"),
    MEETING_STORAGE_FAILED(40044, "会议音频存储失败"),
    MEETING_ASR_FAILED(40045, "会议转写失败"),
    SYSTEM_ERROR(50000, "系统繁忙，请稍后重试");

    private final int code;
    private final String message;

    ErrorCode(int code, String message) {
        this.code = code;
        this.message = message;
    }

    public int code() {
        return code;
    }

    public String message() {
        return message;
    }
}
