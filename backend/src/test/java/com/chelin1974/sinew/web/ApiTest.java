package com.chelin1974.sinew.web;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import com.anthropic.core.JsonValue;
import com.anthropic.core.http.Headers;
import com.anthropic.errors.AnthropicIoException;
import com.anthropic.errors.InternalServerException;
import com.anthropic.errors.RateLimitException;
import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.api.model.CoachReply;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.api.model.PhotoReview;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.coach.Coach;
import com.chelin1974.sinew.config.SecurityConfiguration;
import com.chelin1974.sinew.config.SinewProperties;
import com.chelin1974.sinew.photos.PhotoReviewer;
import com.chelin1974.sinew.claude.ClaudeCheck;
import com.chelin1974.sinew.api.model.ConnectionCheck;
import com.chelin1974.sinew.photos.ReviewFailedException;
import com.chelin1974.sinew.api.model.WorkoutAdvice;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.workouts.AdviceFailedException;
import com.chelin1974.sinew.workouts.WorkoutAdvisor;
import com.chelin1974.sinew.shared.Json;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.stream.Stream;
import org.junit.jupiter.api.Nested;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;
import org.mockito.ArgumentCaptor;
import org.mockito.Mockito;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.webmvc.test.autoconfigure.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockMvcRequestBuilders;
import tools.jackson.databind.node.ObjectNode;

@WebMvcTest(controllers = {
        ApiControllers.HealthController.class,
        ApiControllers.CoachController.class,
        ApiControllers.PhotosController.class,
        ApiControllers.WorkoutsController.class})
@Import({SecurityConfiguration.class, ApiExceptionHandler.class, NoStoreFilter.class, ApiTest.Properties.class})
@TestPropertySource(properties = "sinew.api-token=" + ApiTest.TOKEN)
class ApiTest {

    static final String TOKEN = "test-token-0123456789abcdef0123456789abcdef";
    static final String COACH = "/v1/coach/messages";
    static final String PHOTOS = "/v1/photos/review";
    static final String ADVICE = "/v1/workouts/advice";

    @TestConfiguration
    @EnableConfigurationProperties(SinewProperties.class)
    static class Properties {
    }

    @Autowired
    MockMvc mvc;

    @MockitoBean
    Coach coach;

    @MockitoBean
    PhotoReviewer reviewer;

    @MockitoBean
    ClaudeCheck claudeCheck;

    @MockitoBean
    WorkoutAdvisor advisor;

    static final CoachReply OK_REPLY = new CoachReply(CoachReply.StatusEnum.OK, "Hi", List.of(), List.of());

    ResultActions post(String path, String body, String token) throws Exception {
        var request = MockMvcRequestBuilders.post(path)
                .contentType(MediaType.APPLICATION_JSON)
                .content(body);
        if (token != null) {
            request.header(HttpHeaders.AUTHORIZATION, "Bearer " + token);
        }
        return mvc.perform(request);
    }

    ResultActions post(String path, String body) throws Exception {
        return post(path, body, TOKEN);
    }

    static RateLimitException rateLimited() {
        return RateLimitException.builder().headers(Headers.builder().build()).body(JsonValue.from(Map.of())).build();
    }

    static InternalServerException serverError() {
        return InternalServerException.builder().statusCode(500).headers(Headers.builder().build()).body(JsonValue.from(Map.of())).build();
    }

    @Test
    void answersHealthChecks() throws Exception {
        mvc.perform(get("/health")).andExpect(status().isOk()).andExpect(content().json("{\"status\": \"ok\"}"));
    }

    @Test
    void checksTheConnectionWithTheRightToken() throws Exception {
        when(claudeCheck.check()).thenReturn(new ConnectionCheck(ConnectionCheck.ClaudeEnum.KEY_REJECTED, "claude-opus-5-5"));
        mvc.perform(MockMvcRequestBuilders.post("/v1/connection/check").header(HttpHeaders.AUTHORIZATION, "Bearer " + TOKEN))
                .andExpect(status().isOk())
                .andExpect(header().string(HttpHeaders.CACHE_CONTROL, "no-store"))
                .andExpect(content().json("{\"claude\": \"key_rejected\", \"model\": \"claude-opus-5-5\"}", true));
    }

    @Test
    void theConnectionCheckNeedsTheToken() throws Exception {
        mvc.perform(MockMvcRequestBuilders.post("/v1/connection/check").header(HttpHeaders.AUTHORIZATION, "Bearer nope"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error").value("unauthorized"));
        Mockito.verifyNoInteractions(claudeCheck);
    }

    @Test
    void passesAValidRequestToTheCoach() throws Exception {
        when(coach.respond(any())).thenReturn(OK_REPLY);
        post(COACH, Contract.raw("coach-request.example.json"))
                .andExpect(status().isOk())
                .andExpect(header().string(HttpHeaders.CACHE_CONTROL, "no-store"))
                .andExpect(content().json("{\"status\": \"ok\", \"reply\": \"Hi\", \"proposals\": [], \"memory\": []}", true));

        var captor = ArgumentCaptor.forClass(CoachRequest.class);
        Mockito.verify(coach).respond(captor.capture());
        assertThat(captor.getValue().getContext().getToday()).hasToString("2026-12-07");
    }

    static Stream<Arguments> badTokens() {
        return Stream.of(
                Arguments.of("no token", null),
                Arguments.of("a wrong token", "nope"),
                Arguments.of("a token that differs by one character", TOKEN.substring(0, TOKEN.length() - 1) + "X"));
    }

    @ParameterizedTest(name = "rejects {0}")
    @MethodSource("badTokens")
    void rejectsBadTokens(String description, String token) throws Exception {
        post(COACH, Contract.raw("coach-request.example.json"), token)
                .andExpect(status().isUnauthorized())
                .andExpect(header().string(HttpHeaders.CACHE_CONTROL, "no-store"))
                .andExpect(jsonPath("$.error").value("unauthorized"));
    }

    @Test
    void rejectsInvalidJsonAndInvalidRequests() throws Exception {
        post(COACH, "{not json").andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.message").value("The body isn't valid JSON."));
        post(COACH, "{\"messages\": []}").andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.error").value("invalid_request"));
        var fromCoach = Contract.json("coach-request.example.json").deepCopy();
        ((ObjectNode) fromCoach).set("messages", Json.MAPPER.valueToTree(List.of(Map.of("role", "coach", "text", "Hi"))));
        post(COACH, fromCoach.toString()).andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.message").value("messages: The last message must be from the user"));
    }

    @Test
    void rejectsBodiesThatAreTooLarge() throws Exception {
        post(COACH, "x".repeat((int) BodySizeLimitFilter.MAX_BODY_BYTES + 1))
                .andExpect(status().isContentTooLarge())
                .andExpect(jsonPath("$.error").value("too_large"));
    }

    @Test
    void returns404And405ForOtherRoutesAndMethods() throws Exception {
        mvc.perform(get("/nope")).andExpect(status().isNotFound()).andExpect(jsonPath("$.error").value("not_found"));
        mvc.perform(get(COACH)).andExpect(status().isMethodNotAllowed())
                .andExpect(jsonPath("$.error").value("method_not_allowed"));
    }

    static Stream<Arguments> coachErrors() {
        return Stream.of(
                Arguments.of(rateLimited(), 503, "coach_busy"),
                Arguments.of(serverError(), 502, "coach_unavailable"),
                Arguments.of(new AnthropicIoException("offline"), 502, "coach_unavailable"),
                Arguments.of(new IllegalStateException("bug"), 500, "internal"));
    }

    @ParameterizedTest(name = "{0} becomes {1} {2}")
    @MethodSource("coachErrors")
    void mapsClaudeErrors(RuntimeException error, int status, String code) throws Exception {
        when(coach.respond(any())).thenThrow(error);
        post(COACH, Contract.raw("coach-request.example.json"))
                .andExpect(status().is(status))
                .andExpect(jsonPath("$.error").value(code));
    }

    @Nested
    class PhotoReviews {

        static final PhotoReview REVIEW = Json.MAPPER.treeToValue(
                Contract.json("photo-review-response.example.json"), PhotoReview.class);

        @Test
        void passesAValidRequestToTheReviewerWithPhotosDecoded() throws Exception {
            when(reviewer.review(any())).thenReturn(REVIEW);
            post(PHOTOS, Contract.raw("photo-review-request.example.json"))
                    .andExpect(status().isOk())
                    .andExpect(header().string(HttpHeaders.CACHE_CONTROL, "no-store"))
                    .andExpect(content().json(Contract.raw("photo-review-response.example.json"), true));

            var captor = ArgumentCaptor.forClass(PhotoReviewRequest.class);
            Mockito.verify(reviewer).review(captor.capture());
            var photos = captor.getValue().getCurrent().getPhotos();
            assertThat(photos).extracting(p -> p.getPose().toString()).containsExactly("front", "side");
            assertThat(photos.getFirst().getJpeg()).startsWith((byte) 0xff, (byte) 0xd8);
        }

        @Test
        void requiresTheToken() throws Exception {
            post(PHOTOS, Contract.raw("photo-review-request.example.json"), null).andExpect(status().isUnauthorized());
        }

        @Test
        void rejectsInvalidRequestsWithoutEchoingPhotoData() throws Exception {
            var png = Base64.getEncoder().encodeToString(new byte[] {(byte) 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0});
            var json = (ObjectNode) Contract.json("photo-review-request.example.json").deepCopy();
            ((ObjectNode) json.path("current")).set("photos", Json.MAPPER.valueToTree(List.of(Map.of("pose", "front", "jpeg", png))));
            var body = post(PHOTOS, json.toString())
                    .andExpect(status().isBadRequest())
                    .andExpect(jsonPath("$.error").value("invalid_request"))
                    .andReturn().getResponse().getContentAsString();
            assertThat(body).contains("Expected a JPEG").doesNotContain(png);
        }

        @Test
        void acceptsBodiesOverTheCoachLimitButNotOverItsOwn() throws Exception {
            when(reviewer.review(any())).thenReturn(REVIEW);
            var padded = (ObjectNode) Contract.json("photo-review-request.example.json").deepCopy();
            padded.put("padding", "x".repeat((int) BodySizeLimitFilter.MAX_BODY_BYTES * 2));
            post(PHOTOS, padded.toString()).andExpect(status().isOk());
            post(PHOTOS, "x".repeat((int) BodySizeLimitFilter.MAX_PHOTO_REVIEW_BODY_BYTES + 1))
                    .andExpect(status().isContentTooLarge());
        }

        static Stream<Arguments> reviewerErrors() {
            return Stream.of(
                    Arguments.of(rateLimited(), 503, "review_busy"),
                    Arguments.of(serverError(), 502, "review_unavailable"),
                    Arguments.of(new ReviewFailedException("output isn't JSON"), 502, "review_unavailable"),
                    Arguments.of(new IllegalStateException("bug"), 500, "internal"));
        }

        @ParameterizedTest(name = "{0} becomes {1} {2}")
        @MethodSource("reviewerErrors")
        void mapsReviewerErrorsToItsOwnCodes(RuntimeException error, int status, String code) throws Exception {
            when(reviewer.review(any())).thenThrow(error);
            post(PHOTOS, Contract.raw("photo-review-request.example.json"))
                    .andExpect(status().is(status))
                    .andExpect(jsonPath("$.error").value(code));
        }
    }

    @Nested
    class WorkoutAdviceRoute {

        static final WorkoutAdvice ADVICE_RESPONSE = Json.MAPPER.treeToValue(
                Contract.json("workout-advice-response.example.json"), WorkoutAdvice.class);

        @Test
        void passesAValidRequestToTheAdvisor() throws Exception {
            when(advisor.advise(any())).thenReturn(ADVICE_RESPONSE);
            post(ADVICE, Contract.raw("workout-advice-request.example.json"))
                    .andExpect(status().isOk())
                    .andExpect(header().string(HttpHeaders.CACHE_CONTROL, "no-store"))
                    .andExpect(content().json(Contract.raw("workout-advice-response.example.json"), true));

            var captor = ArgumentCaptor.forClass(WorkoutAdviceRequest.class);
            Mockito.verify(advisor).advise(captor.capture());
            assertThat(captor.getValue().getDay()).hasToString("2026-12-12");
        }

        @Test
        void rejectsAWorkoutWithNeitherStrengthNorCardio() throws Exception {
            var json = (ObjectNode) Contract.json("workout-advice-request.example.json").deepCopy();
            json.remove(List.of("strength", "cardio"));
            post(ADVICE, json.toString()).andExpect(status().isBadRequest())
                    .andExpect(jsonPath("$.error").value("invalid_request"));
            Mockito.verifyNoInteractions(advisor);
        }

        static Stream<Arguments> adviceErrors() {
            return Stream.of(
                    Arguments.of(rateLimited(), 503, "advice_busy"),
                    Arguments.of(serverError(), 502, "advice_unavailable"),
                    Arguments.of(new AdviceFailedException("output isn't JSON"), 502, "advice_unavailable"));
        }

        @ParameterizedTest(name = "{0} becomes {1} {2}")
        @MethodSource("adviceErrors")
        void mapsErrors(RuntimeException error, int status, String code) throws Exception {
            when(advisor.advise(any())).thenThrow(error);
            post(ADVICE, Contract.raw("workout-advice-request.example.json"))
                    .andExpect(status().is(status))
                    .andExpect(jsonPath("$.error").value(code));
        }
    }
}
