package com.hx.huixienglish.infra.huawei;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.HuaweiAuthClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * 华为账号一键登录：服务端用 authorizationCode 换取 access_token，再取 openid / unionid / 手机号。
 * 开发联调可设置 app.huawei.mock=true 走本地模拟账号。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class HuaweiOAuthClient implements HuaweiAuthClient {

    private static final ObjectMapper MAPPER = new ObjectMapper();

    private final AppProperties properties;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(8))
            .version(HttpClient.Version.HTTP_1_1)
            .build();

    @Override
    public HuaweiAccount exchangeCode(String authorizationCode) {
        AppProperties.Huawei cfg = properties.getHuawei();
        if (authorizationCode == null || authorizationCode.isBlank()) {
            throw new BusinessException(ErrorCode.HUAWEI_AUTH_FAILED, "授权码为空");
        }
        if (cfg.isMock()) {
            log.warn("华为登录处于 mock 模式，openid={}（生产环境请设置 app.huawei.mock=false）", cfg.getMockOpenid());
            return new HuaweiAccount(cfg.getMockOpenid(), "", cfg.getMockPhone());
        }
        if (cfg.getClientId().isBlank() || cfg.getClientSecret().isBlank()) {
            throw new BusinessException(ErrorCode.HUAWEI_AUTH_FAILED, "华为登录未配置 client_id / client_secret");
        }
        try {
            // 1. code -> access_token
            String form = formEncode(Map.of(
                    "grant_type", "authorization_code",
                    "client_id", cfg.getClientId(),
                    "client_secret", cfg.getClientSecret(),
                    "code", authorizationCode));
            HttpRequest tokenReq = HttpRequest.newBuilder(URI.create(cfg.getTokenUrl()))
                    .timeout(Duration.ofSeconds(10))
                    .header("Content-Type", "application/x-www-form-urlencoded")
                    .POST(HttpRequest.BodyPublishers.ofString(form))
                    .build();
            HttpResponse<String> tokenResp = httpClient.send(tokenReq, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            JsonNode tokenJson = MAPPER.readTree(tokenResp.body());
            String accessToken = tokenJson.path("access_token").asText("");
            if (accessToken.isBlank()) {
                log.warn("华为 OAuth 换取 token 失败 status={} error={} sub_error={} description={}",
                        tokenResp.statusCode(),
                        tokenJson.path("error").asText(""),
                        tokenJson.path("sub_error").asText(""),
                        tokenJson.path("error_description").asText(""));
                throw new BusinessException(ErrorCode.HUAWEI_AUTH_FAILED);
            }
            // 2. access_token -> user info（官方要求 POST x-www-form-urlencoded，access_token 放在表单 body）
            String infoBody = "access_token=" + URLEncoder.encode(accessToken, StandardCharsets.UTF_8)
                    + "&getNickName=1";
            HttpRequest infoReq = HttpRequest.newBuilder(URI.create(cfg.getUserInfoUrl()))
                    .timeout(Duration.ofSeconds(10))
                    .header("Content-Type", "application/x-www-form-urlencoded")
                    .POST(HttpRequest.BodyPublishers.ofString(infoBody))
                    .build();
            HttpResponse<String> infoResp = httpClient.send(infoReq, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            JsonNode info = MAPPER.readTree(infoResp.body());
            String openid = firstNonBlank(info, "openID", "openid", "openId");
            if (openid.isBlank()) {
                log.warn("华为用户信息缺少 openID status={} error={} description={}",
                        infoResp.statusCode(),
                        info.path("error").asText(""),
                        info.path("error_description").asText(""));
                throw new BusinessException(ErrorCode.HUAWEI_AUTH_FAILED);
            }
            String unionid = firstNonBlank(info, "unionID", "unionid", "unionId");
            String phone = firstNonBlank(info, "mobileNumber", "loginMobileNumber", "mobilePhone", "phoneNumber", "phone");
            return new HuaweiAccount(openid, unionid, phone);
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            log.warn("华为登录换取用户信息异常", e);
            throw new BusinessException(ErrorCode.HUAWEI_AUTH_FAILED);
        }
    }

    private static String formEncode(Map<String, String> params) {
        return params.entrySet().stream()
                .map(e -> URLEncoder.encode(e.getKey(), StandardCharsets.UTF_8) + "="
                        + URLEncoder.encode(e.getValue(), StandardCharsets.UTF_8))
                .collect(Collectors.joining("&"));
    }

    private static String firstNonBlank(JsonNode node, String... fields) {
        for (String field : fields) {
            String v = node.path(field).asText("");
            if (!v.isBlank()) {
                return v;
            }
        }
        return "";
    }

    private static String abbreviate(String s) {
        if (s == null) {
            return "";
        }
        return s.length() > 200 ? s.substring(0, 200) : s;
    }
}
