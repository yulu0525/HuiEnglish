package com.hx.huixienglish.infra.sms;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.SmsProvider;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Base64;
import java.util.Map;
import java.util.TreeMap;
import java.util.UUID;

/**
 * 阿里云短信服务（dysmsapi 2017-05-25，RPC 签名，HMAC-SHA1）。
 * 与官方 SDK 等价的签名实现，避免引入额外依赖；AccessKey 只从服务端配置读取。
 */
@Slf4j
@Component
@RequiredArgsConstructor
@ConditionalOnProperty(name = "app.sms.provider", havingValue = "aliyun")
public class AliyunSmsProvider implements SmsProvider {

    private static final DateTimeFormatter ISO8601 = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss'Z'");
    private static final ObjectMapper MAPPER = new ObjectMapper();

    private final AppProperties properties;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(5))
            .version(HttpClient.Version.HTTP_1_1)
            .build();

    @Override
    public String channel() {
        return "aliyun";
    }

    @Override
    public void sendCode(String phone, String scene, String code, ErrorCode errorOnFail) {
        AppProperties.Sms.AliyunSms cfg = properties.getSms().getAliyun();
        String templateCode = switch (scene) {
            case "register" -> cfg.getTemplateRegister();
            case "reset" -> cfg.getTemplateReset();
            default -> cfg.getTemplateLogin();
        };
        if (cfg.getAccessKeyId().isBlank() || cfg.getAccessKeySecret().isBlank()
                || cfg.getSignName().isBlank() || templateCode == null || templateCode.isBlank()) {
            log.warn("阿里云短信配置不完整（accessKeyId / secret / signName / templateCode）");
            throw new BusinessException(errorOnFail);
        }
        Map<String, String> params = new TreeMap<>();
        params.put("AccessKeyId", cfg.getAccessKeyId());
        params.put("Action", "SendSms");
        params.put("Format", "JSON");
        params.put("PhoneNumbers", phone);
        params.put("RegionId", "cn-hangzhou");
        params.put("SignName", cfg.getSignName());
        params.put("SignatureMethod", "HMAC-SHA1");
        params.put("SignatureNonce", UUID.randomUUID().toString());
        params.put("SignatureVersion", "1.0");
        params.put("TemplateCode", templateCode);
        params.put("TemplateParam", "{\"code\":\"" + code + "\"}");
        params.put("Timestamp", ZonedDateTime.now(ZoneOffset.UTC).format(ISO8601));
        params.put("Version", "2017-05-25");
        try {
            String canonical = canonicalize(params);
            String stringToSign = "GET&" + percentEncode("/") + "&" + percentEncode(canonical);
            String signature = sign(cfg.getAccessKeySecret() + "&", stringToSign);
            String url = cfg.getEndpoint() + "/?Signature=" + percentEncode(signature) + "&" + canonical;
            HttpRequest request = HttpRequest.newBuilder(URI.create(url))
                    .timeout(Duration.ofSeconds(8))
                    .GET()
                    .build();
            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            JsonNode json = MAPPER.readTree(response.body());
            String respCode = json.path("Code").asText("");
            if (!"OK".equals(respCode)) {
                log.warn("阿里云短信发送失败 httpStatus={} code={} message={}", response.statusCode(), respCode,
                        json.path("Message").asText(""));
                throw new BusinessException(errorOnFail);
            }
            log.info("阿里云短信已发送 phone={} scene={} bizId={}", mask(phone), scene, json.path("BizId").asText(""));
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            log.warn("阿里云短信发送异常 phone={} scene={}", mask(phone), scene, e);
            throw new BusinessException(errorOnFail);
        }
    }

    private static String canonicalize(Map<String, String> sortedParams) {
        StringBuilder sb = new StringBuilder();
        boolean first = true;
        for (Map.Entry<String, String> entry : sortedParams.entrySet()) {
            if (!first) {
                sb.append('&');
            }
            first = false;
            sb.append(percentEncode(entry.getKey())).append('=').append(percentEncode(entry.getValue()));
        }
        return sb.toString();
    }

    private static String percentEncode(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8)
                .replace("+", "%20")
                .replace("*", "%2A")
                .replace("%7E", "~");
    }

    private static String sign(String secret, String stringToSign) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA1");
        mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA1"));
        return Base64.getEncoder().encodeToString(mac.doFinal(stringToSign.getBytes(StandardCharsets.UTF_8)));
    }

    private static String mask(String phone) {
        return phone.length() < 7 ? phone : phone.substring(0, 3) + "****" + phone.substring(phone.length() - 4);
    }
}
