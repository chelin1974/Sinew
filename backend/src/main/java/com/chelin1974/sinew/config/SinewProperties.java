package com.chelin1974.sinew.config;

import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

/**
 * Settings from application.yml, which reads them from the environment or a `.env` file.
 *
 * @param apiToken   the bearer token the app must send (`SINEW_API_TOKEN`)
 * @param sharedData a folder holding SinewKit's JSON (`SINEW_SHARED_DATA`), or blank to use
 *                   the copies bundled at build time
 */
@Validated
@ConfigurationProperties("sinew")
public record SinewProperties(
        @NotNull
        @Size(min = 32, message = "Set SINEW_API_TOKEN to a random string of at least 32 characters, for example the output of: openssl rand -hex 32")
        String apiToken,
        String sharedData) {
}
