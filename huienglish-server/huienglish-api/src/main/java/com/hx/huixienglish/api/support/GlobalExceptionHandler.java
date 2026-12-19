package com.hx.huixienglish.api.support;

import com.hx.huixienglish.application.support.ApiResponse;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import jakarta.validation.ConstraintViolationException;
import lombok.extern.slf4j.Slf4j;
import org.slf4j.MDC;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.validation.BindException;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.MissingServletRequestParameterException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

@Slf4j
@RestControllerAdvice
public class GlobalExceptionHandler {

    @ExceptionHandler(BusinessException.class)
    public ResponseEntity<ApiResponse<Object>> handleBusiness(BusinessException e) {
        return ResponseEntity.status(statusOf(e.getCode()))
                .body(ApiResponse.fail(e.getCode(), e.getMessage(), e.getData()).withTraceId(MDC.get("traceId")));
    }

    @ExceptionHandler({MethodArgumentNotValidException.class, BindException.class})
    public ResponseEntity<ApiResponse<Object>> handleValidation(Exception e) {
        String message = ErrorCode.PARAM_INVALID.message();
        if (e instanceof MethodArgumentNotValidException ex && ex.getBindingResult().getFieldError() != null) {
            FieldError fe = ex.getBindingResult().getFieldError();
            message = fe == null ? message : fe.getDefaultMessage();
        } else if (e instanceof BindException ex && ex.getBindingResult().getFieldError() != null) {
            message = ex.getBindingResult().getFieldError().getDefaultMessage();
        }
        return ResponseEntity.badRequest()
                .body(ApiResponse.fail(ErrorCode.PARAM_INVALID.code(), message, null).withTraceId(MDC.get("traceId")));
    }

    @ExceptionHandler(ConstraintViolationException.class)
    public ResponseEntity<ApiResponse<Object>> handleConstraint(ConstraintViolationException e) {
        return ResponseEntity.badRequest()
                .body(ApiResponse.fail(ErrorCode.PARAM_INVALID.code(), e.getMessage(), null).withTraceId(MDC.get("traceId")));
    }

    @ExceptionHandler({HttpMessageNotReadableException.class, MissingServletRequestParameterException.class,
            MethodArgumentTypeMismatchException.class})
    public ResponseEntity<ApiResponse<Object>> handleBadRequest(Exception e) {
        return ResponseEntity.badRequest()
                .body(ApiResponse.fail(ErrorCode.PARAM_INVALID.code(), "请求参数格式不正确", null).withTraceId(MDC.get("traceId")));
    }

    @ExceptionHandler(Exception.class)
    public ResponseEntity<ApiResponse<Object>> handleOther(Exception e) {
        log.error("unhandled exception traceId={}", MDC.get("traceId"), e);
        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR)
                .body(ApiResponse.fail(ErrorCode.SYSTEM_ERROR.code(), ErrorCode.SYSTEM_ERROR.message(), null)
                        .withTraceId(MDC.get("traceId")));
    }

    private static HttpStatus statusOf(int code) {
        if (code == ErrorCode.TOKEN_INVALID.code() || code == ErrorCode.TOKEN_EXPIRED.code()
                || code == ErrorCode.REFRESH_TOKEN_INVALID.code() || code == ErrorCode.REFRESH_TOKEN_REUSED.code()) {
            return HttpStatus.UNAUTHORIZED;
        }
        if (code == ErrorCode.ACCOUNT_DISABLED.code() || code == ErrorCode.HUAWEI_AUTH_FAILED.code()) {
            return HttpStatus.FORBIDDEN;
        }
        if (code == ErrorCode.NOT_FOUND.code()) {
            return HttpStatus.NOT_FOUND;
        }
        if (code == ErrorCode.MEETING_STORAGE_NOT_CONFIGURED.code()
                || code == ErrorCode.MEETING_ASR_NOT_CONFIGURED.code()) {
            return HttpStatus.SERVICE_UNAVAILABLE;
        }
        if (code == ErrorCode.MEETING_AUDIO_INVALID.code() || code == ErrorCode.MEETING_STORAGE_FAILED.code()
                || code == ErrorCode.MEETING_ASR_FAILED.code()) {
            return HttpStatus.BAD_REQUEST;
        }
        if (code >= 40000 && code < 50000) {
            return code == ErrorCode.AI_UPSTREAM_FAILED.code() || code == ErrorCode.AI_PROVIDER_NOT_CONFIGURED.code()
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.TOO_MANY_REQUESTS;
        }
        if (code >= 20000 && code < 40000) {
            return HttpStatus.BAD_REQUEST;
        }
        if (code >= 10000 && code < 20000) {
            return HttpStatus.BAD_REQUEST;
        }
        return HttpStatus.OK;
    }
}
