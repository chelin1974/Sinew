package com.chelin1974.sinew.web;

import com.chelin1974.sinew.api.model.CheckIn;
import com.chelin1974.sinew.api.model.CoachRequest;
import com.chelin1974.sinew.api.model.CoachTurn;
import com.chelin1974.sinew.api.model.Goal;
import com.chelin1974.sinew.api.model.Photo;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;

/**
 * Rules in contract/openapi.yaml that a schema can't express, checked after Bean Validation.
 * Messages name the field and the problem but never echo what was sent.
 */
public final class RequestChecks {

    public static final int MAX_MESSAGE_LENGTH = 2000;
    /** The largest JPEG accepted, decoded. Matches PhotoReviewRequest.maxPhotoBytes in SinewKit. */
    public static final int MAX_PHOTO_BYTES = 1_500_000;

    private RequestChecks() {
    }

    public static List<String> coach(CoachRequest request) {
        var last = request.getMessages().getLast();
        if (last.getRole() != CoachTurn.RoleEnum.USER) {
            return List.of("messages: The last message must be from the user");
        }
        if (last.getText().isBlank()) {
            return List.of("messages: The message is empty");
        }
        if (last.getText().length() > MAX_MESSAGE_LENGTH) {
            return List.of("messages: Messages can be up to " + MAX_MESSAGE_LENGTH + " characters");
        }
        return List.of();
    }

    public static List<String> photos(PhotoReviewRequest request) {
        var problems = new ArrayList<String>();
        checkIn("current", request.getCurrent(), problems);
        if (request.getEarlier() != null) {
            checkIn("earlier", request.getEarlier(), problems);
            if (!request.getEarlier().getTakenOn().isBefore(request.getCurrent().getTakenOn())) {
                problems.add("earlier.taken_on: The earlier check-in must be before the current one");
            }
        }
        checkGoals(request.getGoals(), problems);
        return problems;
    }

    public static List<String> workoutAdvice(WorkoutAdviceRequest request) {
        var problems = new ArrayList<String>();
        var day = request.getDay();
        if (request.getStrength() == null && request.getCardio() == null) {
            problems.add("strength: A workout has strength, cardio or both");
        }
        checkGoals(request.getGoals(), problems);
        var heartRate = request.getHeartRate();
        if (heartRate != null && heartRate.getPeakBpm() < heartRate.getAverageBpm()) {
            problems.add("heart_rate.peak_bpm: The peak is below the average");
        }
        if (request.getNextSession() != null && !request.getNextSession().isAfter(day)) {
            problems.add("next_session: The next session must be after day");
        }
        if ((request.getBodyWeightKg() == null) != (request.getWeighedOn() == null)) {
            problems.add("weighed_on: A weight needs its day, and a day its weight");
        }
        if ((request.getEarlierWeightKg() == null) != (request.getEarlierWeighedOn() == null)) {
            problems.add("earlier_weighed_on: A weight needs its day, and a day its weight");
        }
        if (request.getWeighedOn() != null && request.getWeighedOn().isAfter(day)) {
            problems.add("weighed_on: The weigh-in can't be after day");
        }
        if (request.getEarlierWeighedOn() != null) {
            if (request.getBodyWeightKg() == null) {
                problems.add("earlier_weight_kg: An earlier weigh-in needs a latest one");
            } else if (request.getWeighedOn() != null && !request.getEarlierWeighedOn().isBefore(request.getWeighedOn())) {
                problems.add("earlier_weighed_on: The earlier weigh-in must be before the latest");
            }
        }
        return problems;
    }

    private static void checkIn(String name, CheckIn checkIn, List<String> problems) {
        var photos = checkIn.getPhotos();
        for (int i = 0; i < photos.size(); i++) {
            var jpeg = photos.get(i).getJpeg();
            var path = name + ".photos[" + i + "].jpeg: ";
            if (jpeg.length > MAX_PHOTO_BYTES) {
                problems.add(path + "Photo too large");
            } else if (jpeg.length < 4 || (jpeg[0] & 0xff) != 0xff || (jpeg[1] & 0xff) != 0xd8 || (jpeg[2] & 0xff) != 0xff) {
                // Every JPEG starts with FF D8 FF.
                problems.add(path + "Expected a JPEG");
            }
        }
        if (photos.stream().map(Photo::getPose).distinct().count() != photos.size()) {
            problems.add(name + ".photos: Each pose at most once");
        }
    }

    private static void checkGoals(List<Goal> goals, List<String> problems) {
        if (new HashSet<>(goals).size() != goals.size()) {
            problems.add("goals: Duplicate goals");
        }
    }
}
