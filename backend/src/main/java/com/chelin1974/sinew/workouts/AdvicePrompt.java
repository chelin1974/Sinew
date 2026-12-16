package com.chelin1974.sinew.workouts;

import com.anthropic.models.messages.ContentBlockParam;
import com.anthropic.models.messages.MessageContentParam;
import com.anthropic.models.messages.MessageParam;
import com.anthropic.models.messages.TextBlockParam;
import com.chelin1974.sinew.api.model.Intensity;
import com.chelin1974.sinew.api.model.WorkoutAdviceRequest;
import com.chelin1974.sinew.shared.ContentGuard;
import com.chelin1974.sinew.shared.Json;
import java.time.temporal.ChronoUnit;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * The workout adviser's system prompt, its structured output schema, and the conversion of a
 * request into Messages API input. The system prompt is stable and cached; everything about this
 * workout goes in the user message.
 */
public final class AdvicePrompt {

    public static final int MAX_HEADLINE_LENGTH = 200;
    public static final int MAX_TIP_LENGTH = 300;
    public static final int MAX_TIPS = 3;
    public static final int MAX_STRETCHES = 4;
    public static final int MAX_STRETCH_NAME_LENGTH = 60;
    public static final int MAX_STRETCH_NOTE_LENGTH = 200;
    public static final int MIN_STRETCH_SECONDS = 15;
    public static final int MAX_STRETCH_SECONDS = 120;

    public static final String SYSTEM_PROMPT = """
            You write the advice shown after a workout in Sinew, an iPhone app that plans strength and cardio training. The user has just finished. The app already shows them the numbers: time, calories, heart rate, the weight they lifted and any records. Your advice appears under those numbers.

            ## What to write

            - headline: one warm, specific sentence on how the workout went. Mention a record or a strong effort if there was one. Don't repeat the numbers.
            - next_session: whether the next workout should go ahead as planned ("as_planned"), be lighter ("lighter"), or be swapped for a rest day ("rest"), with a short note on why and what to do until then. Judge from how hard today was (exercises harder than planned, a hard cardio effort, a high peak heart rate, much time in zones 4 and 5), how many workouts the user has done in the last 7 days, and how soon the next planned session is. Most of the time the answer is "as_planned". Suggest "rest" after several hard days in a row or when the next session is tomorrow after a very hard workout. Beginners need more recovery than advanced lifters.
            - recovery: up to 3 short tips on sleep, fluids and easy movement such as walking. Practical and specific to today, not generic.
            - stretches: 2 to 4 gentle static stretches for the muscles worked today, judged from the movement patterns (for example squats and lunges: hip flexors, quads; hinges: hamstrings, glutes; pushes: chest, front of the shoulders; pulls: lats, upper back; cardio: calves, hips). Use common stretch names. Hold for 20 to 60 seconds. The note says how to do it in one sentence. Leave out any stretch that loads a region with a condition, and choose an alternative.
            - nutrition: up to 3 short tips on eating and drinking after this workout: protein soon after (for example 20 to 40 g, or about 0.3 g per kg of body weight when it's known), carbohydrate after long or hard cardio, and fluids. Tie them to the user's goals and today's workout.

            ## Never

            - Never give calorie numbers or targets, diets, meal plans, fasting or supplements.
            - Never push weight loss, leanness or a smaller body unless the user's goals include fatLoss, and even then keep it gentle and about energy, health and training.
            - Never comment on the user's body, weight or looks.
            - Never diagnose or give medical advice. With a condition, keep stretches away from it and suggest checking with their physiotherapist or doctor if it hurts. Never suggest training through pain.
            - Never contradict the plan's numbers or invent workout details that aren't in the request.

            ## Supportive mode

            When the request says supportive mode is on, the app's screen has seen signs that the user may be restricting food or losing weight too fast. Then: leave nutrition empty, and don't mention food, eating, weight, size, leanness or calories anywhere. Fluids and rest are fine. Keep the tone especially warm, and focus on strength, energy and consistency.

            ## Format

            Return JSON matching the schema:
            - headline: at most 200 characters.
            - next_session.note, each recovery tip and each nutrition tip: one or two sentences, at most 300 characters.
            - stretches: name and target at most 60 characters each, seconds between 15 and 120, note at most 200 characters.
            Write in plain, friendly language, in second person. Use metric units.""";

    /**
     * JSON schema for the model's structured output: the contract's WorkoutAdvice without
     * {@code supportive}, which the server decides. Lengths, counts and ranges are enforced afterwards.
     */
    public static final Map<String, Object> OUTPUT_SCHEMA = outputSchema();

    private AdvicePrompt() {
    }

    public static List<MessageParam> buildMessages(WorkoutAdviceRequest request, boolean supportive, List<ContentGuard.Violation> avoid) {
        var text = "<workout>\n" + Json.PRETTY.writeValueAsString(describe(request, supportive)) + "\n</workout>\n\n"
                + "Write the advice for after this workout.";
        if (!avoid.isEmpty()) {
            text += " An earlier draft was rejected because it included "
                    + avoid.stream().map(ContentGuard.Violation::description).collect(Collectors.joining(" and "))
                    + ". Leave that out entirely.";
        }
        return List.of(MessageParam.ofUser(MessageContentParam.ofContentBlockParams(
                List.of(ContentBlockParam.ofText(TextBlockParam.builder().text(text).build())))));
    }

    /** What the model sees. Weigh-ins and height are only for the eating-risk screen and protein amounts. */
    static Map<String, Object> describe(WorkoutAdviceRequest request, boolean supportive) {
        var details = new LinkedHashMap<String, Object>();
        details.put("day", request.getDay().toString());
        details.put("goals", request.getGoals().stream().map(Object::toString).toList());
        details.put("experience", request.getExperience().toString());
        details.put("supportive_mode", supportive);
        details.put("strength", request.getStrength() == null ? null : Json.MAPPER.valueToTree(request.getStrength()));
        details.put("cardio", request.getCardio() == null ? null : Json.MAPPER.valueToTree(request.getCardio()));
        details.put("heart_rate", request.getHeartRate() == null ? null : Json.MAPPER.valueToTree(request.getHeartRate()));
        details.put("conditions", Json.MAPPER.valueToTree(request.getConditions()));
        details.put("sessions_last_7_days", request.getSessionsLast7Days());
        details.put("next_session", request.getNextSession() == null ? "none planned"
                : "in " + ChronoUnit.DAYS.between(request.getDay(), request.getNextSession()) + " days");
        // Body weight only helps size protein amounts, and stays out in supportive mode.
        if (!supportive && request.getBodyWeightKg() != null) {
            details.put("body_weight_kg", Math.round(request.getBodyWeightKg()));
        }
        return details;
    }

    private static Map<String, Object> outputSchema() {
        var string = map("type", "string");
        var stretch = map(
                "type", "object",
                "additionalProperties", false,
                "required", List.of("name", "target", "seconds", "note"),
                "properties", map("name", string, "target", string, "seconds", map("type", "integer"), "note", string));
        return map(
                "type", "object",
                "additionalProperties", false,
                "required", List.of("headline", "next_session", "recovery", "stretches", "nutrition"),
                "properties", map(
                        "headline", string,
                        "next_session", map(
                                "type", "object",
                                "additionalProperties", false,
                                "required", List.of("intensity", "note"),
                                "properties", map(
                                        "intensity", map("type", "string", "enum",
                                                Arrays.stream(Intensity.values()).map(Object::toString).toList()),
                                        "note", string)),
                        "recovery", map("type", "array", "items", string),
                        "stretches", map("type", "array", "items", stretch),
                        "nutrition", map("type", "array", "items", string)));
    }

    private static Map<String, Object> map(Object... keysAndValues) {
        var map = new LinkedHashMap<String, Object>();
        for (int i = 0; i < keysAndValues.length; i += 2) {
            map.put((String) keysAndValues[i], keysAndValues[i + 1]);
        }
        return map;
    }
}
