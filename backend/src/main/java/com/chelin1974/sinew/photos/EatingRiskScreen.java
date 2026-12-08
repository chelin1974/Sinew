package com.chelin1974.sinew.photos;

import com.chelin1974.sinew.api.model.Goal;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;

/**
 * The eating-risk screen. Same rules as SinewKit's EatingRiskScreen.swift; both are tested
 * against contract/eating-risk-cases.json. See docs/SPEC.md section 3.7.
 */
public final class EatingRiskScreen {

    /** Why the screen found a risk. Raw values match SinewKit's EatingRiskScreen.Reason. */
    public enum Reason {
        VERY_LOW_WEIGHT("veryLowWeight"),
        LOW_WEIGHT_WITH_FAT_LOSS_GOAL("lowWeightWithFatLossGoal"),
        RAPID_WEIGHT_LOSS("rapidWeightLoss");

        private final String value;

        Reason(String value) {
            this.value = value;
        }

        @Override
        public String toString() {
            return value;
        }
    }

    /** A weight on a day. */
    public record WeighIn(LocalDate day, double weightKg) {
    }

    public static final double VERY_LOW_BMI = 17.5;
    public static final double LOW_BMI = 18.5;
    /** Fraction of body weight a week. */
    public static final double RAPID_LOSS_PER_WEEK = 0.015;
    /** Shorter gaps are mostly water and noise. */
    public static final long MINIMUM_DAYS_FOR_RATE = 14;
    public static final double MIN_HEIGHT_CM = 100;
    public static final double MAX_HEIGHT_CM = 250;
    public static final double MIN_WEIGHT_KG = 25;
    public static final double MAX_WEIGHT_KG = 350;

    private EatingRiskScreen() {
    }

    /** What the user's own numbers suggest. Empty means no sign of risk. */
    public static List<Reason> assess(List<Goal> goals, Double heightCm, WeighIn latest, WeighIn earlier) {
        var reasons = new ArrayList<Reason>();
        if (latest != null && heightCm != null
                && heightCm >= MIN_HEIGHT_CM && heightCm <= MAX_HEIGHT_CM
                && latest.weightKg() >= MIN_WEIGHT_KG && latest.weightKg() <= MAX_WEIGHT_KG) {
            var metres = heightCm / 100;
            var bmi = latest.weightKg() / (metres * metres);
            if (bmi < VERY_LOW_BMI) {
                reasons.add(Reason.VERY_LOW_WEIGHT);
            } else if (bmi < LOW_BMI && goals.contains(Goal.FAT_LOSS)) {
                reasons.add(Reason.LOW_WEIGHT_WITH_FAT_LOSS_GOAL);
            }
        }
        if (latest != null && earlier != null && earlier.weightKg() > 0) {
            var days = ChronoUnit.DAYS.between(earlier.day(), latest.day());
            if (days >= MINIMUM_DAYS_FOR_RATE) {
                var lossPerWeek = (earlier.weightKg() - latest.weightKg()) / earlier.weightKg() / (days / 7.0);
                if (lossPerWeek > RAPID_LOSS_PER_WEEK) {
                    reasons.add(Reason.RAPID_WEIGHT_LOSS);
                }
            }
        }
        return reasons;
    }
}
