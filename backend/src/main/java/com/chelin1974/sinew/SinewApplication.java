package com.chelin1974.sinew;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

/** The Sinew API: the coach chat and photo review. See contract/openapi.yaml. */
@SpringBootApplication
@ConfigurationPropertiesScan
public class SinewApplication {

    public static void main(String[] args) {
        SpringApplication.run(SinewApplication.class, args);
    }
}
