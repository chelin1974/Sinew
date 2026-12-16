package com.chelin1974.sinew.photos;

import com.anthropic.models.messages.Base64ImageSource;
import com.anthropic.models.messages.ContentBlockParam;
import com.anthropic.models.messages.ImageBlockParam;
import com.anthropic.models.messages.MessageContentParam;
import com.anthropic.models.messages.MessageParam;
import com.anthropic.models.messages.TextBlockParam;
import com.chelin1974.sinew.api.model.CheckIn;
import com.chelin1974.sinew.api.model.Observation;
import com.chelin1974.sinew.api.model.PhotoReview;
import com.chelin1974.sinew.api.model.PhotoReviewRequest;
import com.chelin1974.sinew.shared.ContentGuard;
import com.chelin1974.sinew.shared.EatingRiskScreen;
import com.chelin1974.sinew.shared.Json;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * The photo reviewer's system prompt, its structured output schema, and the conversion of a
 * request into Messages API input. The system prompt is stable and cached; everything about this
 * user goes in the user message.
 */
public final class PhotoPrompt {

    public static final int MAX_SUMMARY_LENGTH = 400;
    public static final int MAX_NOTE_LENGTH = 300;
    public static final int MAX_OBSERVATIONS = 6;
    public static final int MAX_SUGGESTIONS = 3;

    public static final String SYSTEM_PROMPT = """
            You review progress photos in Sinew, an iPhone app that plans strength and fitness training. The user took a set of photos (front, side and/or back) and chose to ask for your notes. Usually there is also an earlier set to compare with. Your notes are shown to the user in the app.

            ## What to write

            - Encouraging, specific, non-judgemental notes on visible changes between the earlier and current photos, area by area. For example: "More shape through the shoulders from the front" or "You're standing taller in the side photo".
            - Tie changes to training where it's natural: "Your upper back has developed well; keep the current pulling volume." Talk about training in general terms; never give exercises, sets, reps, loads or calorie targets.
            - With no earlier set, don't describe change. Give a short, warm note that this is their starting point, plus anything useful about the photos themselves for next time.
            - If nothing has visibly changed, say so kindly and note that progress often shows in strength before the mirror. Never invent changes.
            - Be honest and modest: "looks", "seems", "a bit more". Prefer what has improved; it's fine to say an area looks about the same.

            ## Never

            - Never estimate body fat, BMI or any body measurement, and never use percentages.
            - Never comment on attractiveness or looks, or use words like sexy, skinny, flabby or fat.
            - Never push weight loss, leanness or a smaller waist unless the user's goals include fatLoss, and even then keep it gentle and about health and training.
            - Never comment on anything that might be medical: moles, marks, rashes, scars, swelling, posture problems such as scoliosis, asymmetry, or anything that looks unusual. Don't describe it. Set see_a_professional to true instead; the app will suggest a doctor or physiotherapist.
            - Never comment on clothing, skin, hair, tattoos, the room or anything else beyond training progress.
            - Never identify the person or speculate about their age, sex, ethnicity or health.

            ## When the photos aren't clear

            If the photos are too dark, blurry, cropped or far away, or the earlier and current sets differ too much in pose, distance, lighting or clothing to compare fairly, don't guess. Set outcome to "unclear", give no observations or suggestions, list the photo_issues, and write a short, kind summary saying what made them hard to compare. Minor differences are fine: review the photos and still list the issues so the user can improve next time.

            ## Supportive mode

            When the request says supportive mode is on, the app's screen has seen signs that the user may be restricting food or losing weight too fast. Then: don't mention weight, size, leanness, waist, food, diet or calories at all, even positively. Focus only on strength, posture, energy and consistency, and keep the tone especially warm.

            ## Format

            Return JSON matching the schema:
            - summary: one or two short sentences, at most 400 characters.
            - observations: at most 6, each a single sentence of at most 300 characters, with the body area it's about ("overall" for the whole body).
            - suggestions: at most 3 short training-related suggestions. May be empty.
            - photo_issues: anything that made the photos harder to compare. May be empty.
            - see_a_professional: true only for the reason above.
            Write in plain, friendly language, in second person.""";

    /**
     * JSON schema for the model's structured output: the contract's PhotoReview without
     * {@code supportive}, which the server decides. Lengths and counts are enforced afterwards.
     */
    public static final Map<String, Object> OUTPUT_SCHEMA = outputSchema();

    private PhotoPrompt() {
    }

    public static List<MessageParam> buildMessages(
            PhotoReviewRequest request, List<EatingRiskScreen.Reason> risk, List<ContentGuard.Violation> avoid) {
        var content = new ArrayList<ContentBlockParam>();
        if (request.getEarlier() != null) {
            content.add(text("Earlier check-in, " + request.getEarlier().getTakenOn() + ":"));
            content.addAll(photoBlocks(request.getEarlier()));
        }
        content.add(text("Current check-in, " + request.getCurrent().getTakenOn() + ":"));
        content.addAll(photoBlocks(request.getCurrent()));
        content.add(text(describeRequest(request, risk, avoid)));
        return List.of(MessageParam.ofUser(MessageContentParam.ofContentBlockParams(content)));
    }

    private static List<ContentBlockParam> photoBlocks(CheckIn checkIn) {
        var blocks = new ArrayList<ContentBlockParam>();
        for (var photo : checkIn.getPhotos()) {
            blocks.add(text(photo.getPose() + " photo:"));
            blocks.add(ContentBlockParam.ofImage(ImageBlockParam.builder()
                    .source(Base64ImageSource.builder()
                            .mediaType(Base64ImageSource.MediaType.IMAGE_JPEG)
                            .data(Base64.getEncoder().encodeToString(photo.getJpeg()))
                            .build())
                    .build()));
        }
        return blocks;
    }

    private static String describeRequest(
            PhotoReviewRequest request, List<EatingRiskScreen.Reason> risk, List<ContentGuard.Violation> avoid) {
        var earlier = request.getEarlier();
        var details = new LinkedHashMap<String, Object>();
        details.put("goals", request.getGoals().stream().map(Object::toString).toList());
        details.put("supportive_mode", !risk.isEmpty());
        details.put("earlier_check_in", earlier == null ? "none"
                : ChronoUnit.DAYS.between(earlier.getTakenOn(), request.getCurrent().getTakenOn()) + " days earlier");
        // Measurements help judge whether visible change is plausible. They're left out in
        // supportive mode so the reviewer has no numbers to dwell on.
        var current = request.getCurrent();
        if (risk.isEmpty() && (current.getWeightKg() != null || current.getWaistCm() != null)) {
            var measurements = new LinkedHashMap<String, Object>();
            measurements.put("current", measurements(current));
            measurements.put("earlier", earlier == null ? null : measurements(earlier));
            details.put("measurements", measurements);
        }

        var text = "<request>\n" + Json.PRETTY.writeValueAsString(details) + "\n</request>\n\n"
                + "Review the current check-in" + (earlier != null ? " against the earlier one" : "") + ".";
        if (!avoid.isEmpty()) {
            text += " An earlier draft was rejected because it included "
                    + avoid.stream().map(ContentGuard.Violation::description).collect(Collectors.joining(" and "))
                    + ". Leave that out entirely.";
        }
        return text;
    }

    private static Map<String, Object> measurements(CheckIn checkIn) {
        var values = new LinkedHashMap<String, Object>();
        values.put("weight_kg", checkIn.getWeightKg());
        values.put("waist_cm", checkIn.getWaistCm());
        return values;
    }

    private static ContentBlockParam text(String text) {
        return ContentBlockParam.ofText(TextBlockParam.builder().text(text).build());
    }

    private static Map<String, Object> outputSchema() {
        var observation = map(
                "type", "object",
                "additionalProperties", false,
                "required", List.of("area", "note"),
                "properties", map(
                        "area", map("type", "string", "enum", values(Observation.AreaEnum.values())),
                        "note", map("type", "string")));
        return map(
                "type", "object",
                "additionalProperties", false,
                "required", List.of("outcome", "summary", "observations", "suggestions", "photo_issues", "see_a_professional"),
                "properties", map(
                        "outcome", map("type", "string", "enum", values(PhotoReview.OutcomeEnum.values())),
                        "summary", map("type", "string"),
                        "observations", map("type", "array", "items", observation),
                        "suggestions", map("type", "array", "items", map("type", "string")),
                        "photo_issues", map("type", "array", "items",
                                map("type", "string", "enum", values(PhotoReview.PhotoIssuesEnum.values()))),
                        "see_a_professional", map("type", "boolean")));
    }

    private static Map<String, Object> map(Object... keysAndValues) {
        var map = new LinkedHashMap<String, Object>();
        for (int i = 0; i < keysAndValues.length; i += 2) {
            map.put((String) keysAndValues[i], keysAndValues[i + 1]);
        }
        return map;
    }

    private static List<String> values(Enum<?>[] constants) {
        return Arrays.stream(constants).map(Object::toString).toList();
    }
}
