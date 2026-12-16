package com.chelin1974.sinew.web;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.AuthenticationException;
import org.springframework.security.web.AuthenticationEntryPoint;

/** Answers a missing or wrong API token with the contract's error body, like every other error. */
public final class TokenEntryPoint implements AuthenticationEntryPoint {

    @Override
    public void commence(HttpServletRequest request, HttpServletResponse response, AuthenticationException e)
            throws IOException {
        BodySizeLimitFilter.write(response, ApiExceptionHandler.body(
                HttpStatus.UNAUTHORIZED, "unauthorized", "Missing or wrong API token."));
    }
}
