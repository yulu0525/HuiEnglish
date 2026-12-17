package com.hx.huixienglish.api;

import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.infra.crypto.AesGcmCipherProvider;
import com.hx.huixienglish.infra.security.JwtService;
import org.junit.jupiter.api.Test;

import java.util.Base64;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

class SecurityComponentTest {

    @Test
    void aesGcmRoundTripAndDifferentIv() {
        AppProperties props = new AppProperties();
        props.getCrypto().setSecret(Base64.getEncoder().encodeToString(new byte[32]));
        AesGcmCipherProvider cipher = new AesGcmCipherProvider(props);

        String secret = "sk-1234567890abcdef";
        String c1 = cipher.encrypt(secret);
        String c2 = cipher.encrypt(secret);
        assertNotEquals(c1, c2, "每次加密应使用不同 IV");
        assertEquals(secret, cipher.decrypt(c1));
        assertEquals(secret, cipher.decrypt(c2));
    }

    @Test
    void jwtIssueParseAndRejectTampered() {
        AppProperties props = new AppProperties();
        props.getJwt().setAccessTokenMinutes(30);
        JwtService jwt = new JwtService(props);

        String token = jwt.createAccessToken(42L, 7L, 3);
        JwtProviderClaimsAssert(jwt.parseAccessToken(token));

        String tampered = token.substring(0, token.length() - 2) + "xx";
        BusinessException ex = assertThrows(BusinessException.class, () -> jwt.parseAccessToken(tampered));
        assertEquals(ErrorCode.TOKEN_INVALID.code(), ex.getCode());
    }

    private static void JwtProviderClaimsAssert(com.hx.huixienglish.application.port.JwtProvider.AccessTokenClaims c) {
        assertEquals(42L, c.userId());
        assertEquals(7L, c.sessionId());
        assertEquals(3, c.tokenVersion());
    }
}
