package com.hx.huixienglish.application.support;

import lombok.Getter;

@Getter
public class BusinessException extends RuntimeException {

    private final int code;
    private final transient Object data;

    public BusinessException(ErrorCode code) {
        this(code, code.message(), null);
    }

    public BusinessException(ErrorCode code, String message) {
        this(code, message, null);
    }

    public BusinessException(ErrorCode code, String message, Object data) {
        super(message);
        this.code = code.code();
        this.data = data;
    }

    private BusinessException(ErrorCode errorCode, String message, Object data, boolean marker) {
        super(message);
        this.code = errorCode.code();
        this.data = data;
    }
}
