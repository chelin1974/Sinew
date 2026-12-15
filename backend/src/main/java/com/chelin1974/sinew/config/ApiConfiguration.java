package com.chelin1974.sinew.config;

import com.anthropic.client.AnthropicClient;
import com.anthropic.client.okhttp.AnthropicOkHttpClient;
import com.chelin1974.sinew.claude.ClaudeCheck;
import com.chelin1974.sinew.claude.ObservedMessages;
import com.chelin1974.sinew.coach.Coach;
import com.chelin1974.sinew.photos.PhotoReviewer;
import com.chelin1974.sinew.shared.EventLog;
import com.chelin1974.sinew.shared.RedFlagGate;
import com.chelin1974.sinew.shared.SharedData;
import com.chelin1974.sinew.workouts.WorkoutAdvisor;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.observation.ObservationRegistry;
import java.time.Duration;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/** The coach, the photo reviewer, the workout advisor and what they share. */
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
    Coach coach(
            AnthropicClient client,
            RedFlagGate gate,
            SharedData sharedData,
            ObservationRegistry observations,
            MeterRegistry meters) {
        var messages = new ObservedMessages(client.messages()::create, "coach", observations, meters);
        return new Coach(messages, gate, sharedData.equipmentIds(), EventLog.slf4j(Coach.class), observations);
    }

    @Bean
    PhotoReviewer photoReviewer(AnthropicClient client, ObservationRegistry observations, MeterRegistry meters) {
        // Vision requests with up to six photos take longer.
        var photoClient = client.withOptions(options -> options.timeout(Duration.ofSeconds(120)));
        var messages = new ObservedMessages(photoClient.messages()::create, "photos", observations, meters);
        return new PhotoReviewer(messages, EventLog.slf4j(PhotoReviewer.class), observations);
    }

    @Bean
    ClaudeCheck claudeCheck(AnthropicClient client) {
        // Quick, and no retries: the user is waiting on the connection test.
        var quick = client.withOptions(options -> options.timeout(Duration.ofSeconds(10)).maxRetries(0));
        return new ClaudeCheck(model -> quick.models().retrieve(model), Coach.MODEL, EventLog.slf4j(ClaudeCheck.class));
    }

    @Bean
    WorkoutAdvisor workoutAdvisor(AnthropicClient client, ObservationRegistry observations, MeterRegistry meters) {
        var messages = new ObservedMessages(client.messages()::create, "workouts", observations, meters);
        return new WorkoutAdvisor(messages, EventLog.slf4j(WorkoutAdvisor.class), observations);
    }
}
