package com.chelin1974.sinew.config;

import com.chelin1974.sinew.web.BearerTokenFilter;
import com.chelin1974.sinew.web.BodySizeLimitFilter;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.security.authentication.AuthenticationManager;
import org.springframework.security.authentication.ProviderNotFoundException;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.access.intercept.AuthorizationFilter;

/**
 * The API's security: every POST under /v1 needs the app's bearer token. Other routes are open
 * so that unknown paths and wrong methods get their own 404 and 405 answers.
 */
@Configuration(proxyBeanMethods = false)
public class SecurityConfiguration {

    @Bean
    SecurityFilterChain apiSecurity(HttpSecurity http, SinewProperties properties) {
        http.csrf(csrf -> csrf.disable())
                .httpBasic(basic -> basic.disable())
                .formLogin(form -> form.disable())
                .logout(logout -> logout.disable())
                .requestCache(cache -> cache.disable())
                .sessionManagement(session -> session.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
                // NoStoreFilter sets Cache-Control on every response.
                .headers(headers -> headers.cacheControl(cache -> cache.disable()))
                .authorizeHttpRequests(requests -> requests
                        .requestMatchers(HttpMethod.POST, "/v1/**").authenticated()
                        .anyRequest().permitAll())
                .exceptionHandling(errors -> errors.authenticationEntryPoint((request, response, e) -> {
                    response.setStatus(HttpStatus.UNAUTHORIZED.value());
                    response.setContentType(MediaType.APPLICATION_JSON_VALUE);
                    response.getWriter().write("{\"error\":\"unauthorized\",\"message\":\"Missing or wrong API token.\"}");
                }))
                .addFilterBefore(new BearerTokenFilter(properties.apiToken()), AuthorizationFilter.class)
                // After authorization, so a wrong token is a 401 whatever the body's size.
                .addFilterAfter(new BodySizeLimitFilter(), AuthorizationFilter.class);
        return http.build();
    }

    /** There are no users or passwords; this stops Spring Boot from making one up. */
    @Bean
    AuthenticationManager noUsers() {
        return authentication -> {
            throw new ProviderNotFoundException("Only the bearer token is accepted");
        };
    }
}
