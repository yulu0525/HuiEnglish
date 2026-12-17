package com.hx.huixienglish.domain.enums;

public enum LearnStatus {
    new_word("new"),
    learning("learning"),
    mastered("mastered");

    private final String code;

    LearnStatus(String code) {
        this.code = code;
    }

    public String code() {
        return code;
    }

    public static LearnStatus of(String code) {
        if (code == null) {
            return learning;
        }
        for (LearnStatus status : values()) {
            if (status.code.equalsIgnoreCase(code)) {
                return status;
            }
        }
        return learning;
    }
}
