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
import com.chelin1974.sinew.claude.ClaudeCheck;
import com.chelin1974.sinew.api.model.WorkoutAdvice;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.coach.Coach;
import com.chelin1974.sinew.photos.PhotoReviewer;
import com.chelin1974.sinew.photos.ReviewFailedException;
import com.chelin1974.sinew.workouts.AdviceFailedException;
import com.chelin1974.sinew.workouts.WorkoutAdvisor;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.RestController;

/** The endpoints in contract/openapi.yaml. Routes and request validation come from the generated interfaces. */
public final class ApiControllers {

    private ApiControllers() {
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
            var problems = RequestChecks.coach(request);
            if (!problems.isEmpty()) {
                throw ApiException.invalidRequest(String.join("; ", problems));
            }
            try {
                return ResponseEntity.ok(coach.respond(request));
            } catch (RateLimitException e) {
                throw new ApiException(HttpStatus.SERVICE_UNAVAILABLE, "coach_busy",
                        "The coach is busy. Try again in a moment.", e);
            } catch (AnthropicException e) {
                throw new ApiException(HttpStatus.BAD_GATEWAY, "coach_unavailable",
                        "The coach couldn't answer just now. Try again shortly.", e);
            }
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
            var problems = RequestChecks.photos(request);
            if (!problems.isEmpty()) {
                throw ApiException.invalidRequest(String.join("; ", problems));
            }
            try {
                return ResponseEntity.ok(reviewer.review(request));
            } catch (RateLimitException e) {
                throw new ApiException(HttpStatus.SERVICE_UNAVAILABLE, "review_busy",
                        "Photo reviews are busy. Try again in a moment.", e);
            } catch (AnthropicException | ReviewFailedException e) {
                throw new ApiException(HttpStatus.BAD_GATEWAY, "review_unavailable",
                        "The photo review couldn't be done just now. Try again shortly.", e);
            }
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
            var problems = RequestChecks.workoutAdvice(request);
            if (!problems.isEmpty()) {
                throw ApiException.invalidRequest(String.join("; ", problems));
            }
            try {
                return ResponseEntity.ok(advisor.advise(request));
            } catch (RateLimitException e) {
                throw new ApiException(HttpStatus.SERVICE_UNAVAILABLE, "advice_busy",
                        "Workout advice is busy. Try again in a moment.", e);
            } catch (AnthropicException | AdviceFailedException e) {
                throw new ApiException(HttpStatus.BAD_GATEWAY, "advice_unavailable",
                        "The workout advice couldn't be written just now. Try again shortly.", e);
            }
        }
    }
}
