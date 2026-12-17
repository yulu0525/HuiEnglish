package com.hx.huixienglish.api.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.port.JwtProvider;
import com.hx.huixienglish.application.support.ApiResponse;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.domain.entity.User;
import com.hx.huixienglish.domain.mapper.UserMapper;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.RequiredArgsConstructor;
import org.slf4j.MDC;
import org.springframework.http.MediaType;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.List;

@Component
@RequiredArgsConstructor
public class JwtAuthFilter extends OncePerRequestFilter {

    private final JwtProvider jwtProvider;
    private final UserMapper userMapper;
    private final ObjectMapper objectMapper;

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        String header = request.getHeader("Authorization");
        if (header == null || !header.startsWith("Bearer ")) {
            chain.doFilter(request, response);
            return;
        }
        String token = header.substring(7).trim();
        try {
            JwtProvider.AccessTokenClaims claims = jwtProvider.parseAccessToken(token);
            User user = userMapper.selectById(claims.userId());
            if (user == null || !Boolean.TRUE.equals(user.getIsActive()) || user.getDeletedAt() != null
                    || user.getTokenVersion() == null || !user.getTokenVersion().equals(claims.tokenVersion())) {
                writeError(response, HttpServletResponse.SC_UNAUTHORIZED, 10030, "登录状态已失效，请重新登录");
                return;
            }
            AuthUser principal = new AuthUser(claims.userId(), claims.sessionId(), claims.tokenVersion());
            UsernamePasswordAuthenticationToken authentication = new UsernamePasswordAuthenticationToken(
                    principal, null, List.of(new SimpleGrantedAuthority("ROLE_USER")));
            SecurityContextHolder.getContext().setAuthentication(authentication);
            chain.doFilter(request, response);
        } catch (BusinessException e) {
            writeError(response, HttpServletResponse.SC_UNAUTHORIZED, e.getCode(), e.getMessage());
        }
    }

    private void writeError(HttpServletResponse response, int status, int code, String message) throws IOException {
        response.setStatus(status);
        response.setCharacterEncoding(StandardCharsets.UTF_8.name());
        response.setContentType(MediaType.APPLICATION_JSON_VALUE);
        response.getWriter().write(objectMapper.writeValueAsString(
                ApiResponse.fail(code, message, null).withTraceId(MDC.get("traceId"))));
    }
}
