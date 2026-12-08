package com.chelin1974.sinew.config;

import com.anthropic.client.AnthropicClient;
import com.anthropic.client.okhttp.AnthropicOkHttpClient;
import com.chelin1974.sinew.claude.EventLog;
import com.chelin1974.sinew.coach.Coach;
import com.chelin1974.sinew.photos.PhotoReviewer;
import com.chelin1974.sinew.shared.RedFlagGate;
import com.chelin1974.sinew.shared.SharedData;
import java.time.Duration;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/** The coach, the photo reviewer and what they share. */
@Configuration(proxyBeanMethods = false)
public class ApiConfiguration {

    @Bean
    SharedData sharedData(SinewProperties properties) {
        return SharedData.from(properties.sharedData());
    }

    @Bean
    RedFlagGate redFlagGate(SharedData sharedData) {
        return RedFlagGate.load(sharedData);
    }

    /** Credentials come from ANTHROPIC_API_KEY or an `ant auth login` profile. */
    @Bean(destroyMethod = "close")
    AnthropicClient anthropicClient() {
        return AnthropicOkHttpClient.builder()
                .fromEnv()
                .timeout(Duration.ofSeconds(60))
                .maxRetries(2)
                .build();
    }

    @Bean
    Coach coach(AnthropicClient client, RedFlagGate gate, SharedData sharedData) {
        return new Coach(client.messages()::create, gate, sharedData.equipmentIds(), EventLog.slf4j(Coach.class));
    }

    @Bean
    PhotoReviewer photoReviewer(AnthropicClient client) {
        // Vision requests with up to six photos take longer.
        var photoClient = client.withOptions(options -> options.timeout(Duration.ofSeconds(120)));
        return new PhotoReviewer(photoClient.messages()::create, EventLog.slf4j(PhotoReviewer.class));
    }
}
