package com.hx.huixienglish.infra.security;

import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.JwtProvider;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import io.jsonwebtoken.Claims;
import io.jsonwebtoken.ExpiredJwtException;
import io.jsonwebtoken.JwtException;
import io.jsonwebtoken.Jwts;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.Base64;
import java.util.Date;
import java.util.UUID;

/**
 * RS256 访问令牌。
 * 生产：app.jwt.private-key-path / public-key-path 指向 PEM 文件（多实例共享密钥）。
 * 开发：未配置时启动自动生成临时 RSA 密钥对（重启后旧令牌失效）。
 */
@Slf4j
@Component
public class JwtService implements JwtProvider {

    private final AppProperties properties;
    private final PrivateKey privateKey;
    private final PublicKey publicKey;

    public JwtService(AppProperties properties) {
        this.properties = properties;
        KeyPair keys = loadOrGenerateKeys();
        this.privateKey = keys.getPrivate();
        this.publicKey = keys.getPublic();
    }

    @Override
    public String createAccessToken(Long userId, Long sessionId, int tokenVersion) {
        long now = System.currentTimeMillis();
        long ttlMs = accessTokenTtlSeconds() * 1000L;
        return Jwts.builder()
                .subject(String.valueOf(userId))
                .claim("sid", sessionId)
                .claim("ver", tokenVersion)
                .id(UUID.randomUUID().toString())
                .issuedAt(new Date(now))
                .expiration(new Date(now + ttlMs))
                .signWith(privateKey, Jwts.SIG.RS256)
                .compact();
    }

    @Override
    public long accessTokenTtlSeconds() {
        return properties.getJwt().getAccessTokenMinutes() * 60L;
    }

    @Override
    public AccessTokenClaims parseAccessToken(String token) {
        try {
            Claims claims = Jwts.parser().verifyWith(publicKey).build().parseSignedClaims(token).getPayload();
            Long userId = Long.parseLong(claims.getSubject());
            Long sessionId = claims.get("sid") == null ? null : ((Number) claims.get("sid")).longValue();
            int version = claims.get("ver") == null ? 0 : ((Number) claims.get("ver")).intValue();
            return new AccessTokenClaims(userId, sessionId, version);
        } catch (ExpiredJwtException e) {
            throw new BusinessException(ErrorCode.TOKEN_EXPIRED);
        } catch (JwtException | IllegalArgumentException e) {
            throw new BusinessException(ErrorCode.TOKEN_INVALID);
        }
    }

    private KeyPair loadOrGenerateKeys() {
        try {
            String privatePath = properties.getJwt().getPrivateKeyPath();
            String publicPath = properties.getJwt().getPublicKeyPath();
            if (privatePath != null && !privatePath.isBlank() && publicPath != null && !publicPath.isBlank()) {
                KeyPair pair = loadPemPair(Path.of(privatePath), Path.of(publicPath));
                log.info("JWT RS256 密钥已从配置路径加载");
                return pair;
            }
            // 开发模式：持久化到用户目录，避免每次重启后端都生成新密钥导致已登录用户全部 10030 失效
            Path dir = Path.of(System.getProperty("user.home"), ".huienglish");
            Path devPrivate = dir.resolve("jwt_private.pem");
            Path devPublic = dir.resolve("jwt_public.pem");
            if (Files.exists(devPrivate) && Files.exists(devPublic)) {
                KeyPair pair = loadPemPair(devPrivate, devPublic);
                log.info("JWT RS256 开发密钥已从 {} 加载", dir);
                return pair;
            }
            KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
            generator.initialize(2048);
            KeyPair pair = generator.generateKeyPair();
            Files.createDirectories(dir);
            writePem(devPrivate, "PRIVATE KEY", pair.getPrivate().getEncoded());
            writePem(devPublic, "PUBLIC KEY", pair.getPublic().getEncoded());
            log.warn("app.jwt.private-key-path 未配置，已生成并持久化开发 RSA 密钥到 {}（重启后旧令牌保持有效）", dir);
            return pair;
        } catch (Exception e) {
            throw new IllegalStateException("init JWT keys failed", e);
        }
    }

    private static KeyPair loadPemPair(Path privatePemPath, Path publicPemPath) throws Exception {
        KeyFactory kf = KeyFactory.getInstance("RSA");
        String privatePem = Files.readString(privatePemPath);
        String publicPem = Files.readString(publicPemPath);
        PrivateKey privateKey = kf.generatePrivate(new PKCS8EncodedKeySpec(pemBody(privatePem)));
        PublicKey publicKey = kf.generatePublic(new X509EncodedKeySpec(pemBody(publicPem)));
        return new KeyPair(publicKey, privateKey);
    }

    private static void writePem(Path path, String type, byte[] der) throws IOException {
        String body = Base64.getMimeEncoder(64, "\n".getBytes(StandardCharsets.UTF_8)).encodeToString(der);
        String pem = "-----BEGIN " + type + "-----\n" + body + "\n-----END " + type + "-----\n";
        Files.writeString(path, pem, StandardCharsets.UTF_8);
    }

    private static byte[] pemBody(String pem) {
        String body = pem.replaceAll("-----BEGIN [A-Z ]+-----", "")
                .replaceAll("-----END [A-Z ]+-----", "")
                .replaceAll("\\s", "");
        return Base64.getDecoder().decode(body);
    }
}
