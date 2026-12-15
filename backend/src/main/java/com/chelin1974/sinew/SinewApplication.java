package com.chelin1974.sinew;

import com.chelin1974.sinew.config.DotEnv;
import java.nio.file.Path;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

/** The Sinew API: the coach chat, photo review and workout advice. See contract/openapi.yaml. */
@SpringBootApplication
@ConfigurationPropertiesScan
public class SinewApplication {

    public static void main(String[] args) {
        if (System.getProperty(DotEnv.PROPERTY) == null) {
            DotEnv.locate(Path.of("")).ifPresent(file -> System.setProperty(DotEnv.PROPERTY, file.toString()));
        }
        SpringApplication.run(SinewApplication.class, args);
    }
}
