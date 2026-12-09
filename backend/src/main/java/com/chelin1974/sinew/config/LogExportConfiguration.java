package com.chelin1974.sinew.config;

import io.opentelemetry.api.OpenTelemetry;
import io.opentelemetry.instrumentation.logback.appender.v1_0.OpenTelemetryAppender;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * Connects the Logback appender in logback-spring.xml to Spring Boot's OpenTelemetry SDK. Log
 * events are exported only when the otel profile configures an OTLP endpoint.
 */
@Configuration(proxyBeanMethods = false)
public class LogExportConfiguration {

    @Bean
    InitializingBean installOpenTelemetryAppender(OpenTelemetry openTelemetry) {
        return () -> OpenTelemetryAppender.install(openTelemetry);
    }
}
