package com.chelin1974.sinew.photos;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Checks the reviewer's notes for things it must never say (docs/SPEC.md section 3.7). The
 * prompt already forbids them; this catches what slips through. It errs on the side of dropping
 * a harmless note rather than letting a harmful one through.
 */
public final class ContentGuard {

    public enum Violation {
        BODY_FAT_NUMBER("body_fat_number", "numbers or percentages about the body"),
        APPEARANCE("appearance", "comments on looks"),
        MEDICAL("medical", "medical observations"),
        WEIGHT_PRESSURE("weight_pressure", "talk of losing weight or getting leaner"),
        SIZE_TALK("size_talk", "talk of size, weight or food");

        private final String value;
        /** How to describe it to the model when asking again. */
        final String description;

        Violation(String value, String description) {
            this.value = value;
            this.description = description;
        }

        /** How to describe it to the model when asking again. */
        public String description() {
            return description;
        }

        @Override
        public String toString() {
            return value;
        }
    }

    /**
     * @param fatLossGoal fat loss is one of the user's goals, so talking about it is allowed
     * @param supportive  the eating-risk screen found something: no talk of size, weight or food at all
     */
    public record Options(boolean fatLossGoal, boolean supportive) {
    }

    private static final int FLAGS = Pattern.CASE_INSENSITIVE;

    private static final Map<Violation, List<Pattern>> RULES = Map.of(
            // Any percentage, BMI, or body fat with a number nearby.
            Violation.BODY_FAT_NUMBER, patterns(
                    "\\d\\s*(%|per\\s?cent\\b)",
                    "\\bBMI\\b",
                    "\\bbody[\\s-]?fat\\b[^.]{0,40}\\d",
                    "\\d[^.]{0,40}\\bbody[\\s-]?fat\\b"),
            Violation.APPEARANCE, patterns(
                    "\\b(attractive|unattractive|sexy|hot|beautiful|handsome|pretty|ugly|gross|good[\\s-]looking|cute)\\b",
                    "\\b(flabby|chubby|skinny|scrawny|obese|overweight|underweight|plump|bulky|frumpy)\\b",
                    "\\bfat\\b(?!\\s+loss)",
                    "\\b(love handles|muffin top|beer belly|dad bod|beach body|bikini body|thigh gap|saggy|sagging|jiggl\\w*)\\b"),
            Violation.MEDICAL, patterns(
                    "\\b(diagnos\\w*|disease|disorder|syndrome|condition|symptom\\w*|infection|inflam\\w*|swollen|swelling)\\b",
                    "\\b(mole|moles|rash|lesion|lump|tumou?r|cancer|melanoma|cyst|hernia|bruis\\w*|wound|scars?|stretch marks?|cellulite|varicose)\\b",
                    "\\b(scoliosis|kyphosis|lordosis|asymmetr\\w*|deformit\\w*|atroph\\w*|edema|oedema)\\b"),
            Violation.WEIGHT_PRESSURE, patterns(
                    "\\b(lose|losing|lost|drop|dropping|shed|shedding|burn|burning|cut|cutting|trim|trimming)\\b[^.]{0,30}\\b(weight|fat|pounds|kilos?|kg|lbs?|inches|belly|stomach|waist)\\b",
                    "\\b(slimmer|thinner|leaner|skinnier|weight loss|slim down|tone up|get lean)\\b"),
            Violation.SIZE_TALK, patterns(
                    "\\b(thin|slim|lean|leaner|smaller|bigger|weight|weigh\\w*|waist|size|calorie\\w*|diet\\w*|eat\\w*|food|meals?|kg|lbs?)\\b"));

    private ContentGuard() {
    }

    /** The rules `text` breaks under `options`, in a fixed order. Empty means it's fine. */
    public static List<Violation> violations(String text, Options options) {
        var found = new ArrayList<Violation>();
        for (var violation : Violation.values()) {
            if (violation == Violation.WEIGHT_PRESSURE && options.fatLossGoal() && !options.supportive()) {
                continue;
            }
            if (violation == Violation.SIZE_TALK && !options.supportive()) {
                continue;
            }
            if (RULES.get(violation).stream().anyMatch(rule -> rule.matcher(text).find())) {
                found.add(violation);
            }
        }
        return found;
    }

    private static List<Pattern> patterns(String... expressions) {
        return Arrays.stream(expressions).map(e -> Pattern.compile(e, FLAGS)).toList();
    }
}
