package com.chelin1974.sinew.web;

import com.anthropic.errors.AnthropicException;
import com.anthropic.errors.RateLimitException;
import com.chelin1974.sinew.api.CoachApi;
import com.chelin1974.sinew.api.HealthApi;
import com.chelin1974.sinew.api.PhotosApi;
import com.chelin1974.sinew.api.WorkoutsApi;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.api.model.CoachResponse;
import com.chelin1974.sinew.api.model.ConnectionCheck;
import com.chelin1974.sinew.api.model.Health;
import com.chelin1974.sinew.api.model.PhotoReview;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.api.model.WorkoutAdvice;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.claude.ClaudeCheck;
import com.chelin1974.sinew.claude.UnusableReplyException;
import com.chelin1974.sinew.coach.Coach;
import com.chelin1974.sinew.photos.PhotoReviewer;
import com.chelin1974.sinew.workouts.WorkoutAdvisor;
import java.util.List;
import java.util.function.Supplier;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.RestController;

/** The endpoints in contract/openapi.yaml. Routes and request validation come from the generated interfaces. */
public final class ApiControllers {

    private static final Feature COACH = new Feature("coach",
            "The coach is busy. Try again in a moment.",
            "The coach couldn't answer just now. Try again shortly.");
    private static final Feature REVIEW = new Feature("review",
            "Photo reviews are busy. Try again in a moment.",
            "The photo review couldn't be done just now. Try again shortly.");
    private static final Feature ADVICE = new Feature("advice",
            "Workout advice is busy. Try again in a moment.",
            "The workout advice couldn't be written just now. Try again shortly.");

    private ApiControllers() {
    }

    /**
     * How a feature that calls Claude reports failures: {@code {code}_busy} (503) when Claude is
     * rate limited, {@code {code}_unavailable} (502) when it fails or its reply can't be used. Each
     * feature has its own codes so the app can tell them apart.
     */
    private record Feature(String code, String busyMessage, String unavailableMessage) {

        <T> ResponseEntity<T> answer(List<String> problems, Supplier<T> call) {
            if (!problems.isEmpty()) {
                throw ApiException.invalidRequest(String.join("; ", problems));
            }
            try {
                return ResponseEntity.ok(call.get());
            } catch (RateLimitException e) {
                throw new ApiException(HttpStatus.SERVICE_UNAVAILABLE, code + "_busy", busyMessage, e);
            } catch (AnthropicException | UnusableReplyException e) {
                throw new ApiException(HttpStatus.BAD_GATEWAY, code + "_unavailable", unavailableMessage, e);
            }
        }
    }

    @RestController
    public static class HealthController implements HealthApi {

        private final ClaudeCheck claude;

        public HealthController(ClaudeCheck claude) {
            this.claude = claude;
        }

        @Override
        public ResponseEntity<Health> health() {
            return ResponseEntity.ok(new Health(Health.StatusEnum.OK));
        }

        /** Only reached with the right token: the security filter answers 401 before this. */
        @Override
        public ResponseEntity<ConnectionCheck> checkConnection() {
            return ResponseEntity.ok(claude.check());
        }
    }

    @RestController
    public static class CoachController implements CoachApi {

        private final Coach coach;

        public CoachController(Coach coach) {
            this.coach = coach;
        }

        @Override
        public ResponseEntity<CoachResponse> sendCoachMessage(CoachRequest request) {
            return COACH.answer(RequestChecks.coach(request), () -> coach.respond(request));
        }
    }

    /** The photo route has its own error codes, so the app can tell the reviewer and the coach apart. */
    @RestController
    public static class PhotosController implements PhotosApi {

        private final PhotoReviewer reviewer;

        public PhotosController(PhotoReviewer reviewer) {
            this.reviewer = reviewer;
        }

        @Override
        public ResponseEntity<PhotoReview> reviewPhotos(PhotoReviewRequest request) {
            return REVIEW.answer(RequestChecks.photos(request), () -> reviewer.review(request));
        }
    }

    /** Advice after a workout, with its own error codes. */
    @RestController
    public static class WorkoutsController implements WorkoutsApi {

        private final WorkoutAdvisor advisor;

        public WorkoutsController(WorkoutAdvisor advisor) {
            this.advisor = advisor;
        }

        @Override
        public ResponseEntity<WorkoutAdvice> adviseAfterWorkout(WorkoutAdviceRequest request) {
            return ADVICE.answer(RequestChecks.workoutAdvice(request), () -> advisor.advise(request));
        }
    }
}
