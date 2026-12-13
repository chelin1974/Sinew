package com.chelin1974.sinew.workouts;

/** The model's answer couldn't be used: it stopped early or didn't match the output schema. */
public class AdviceFailedException extends RuntimeException {

    public AdviceFailedException(String message) {
        super(message);
    }
}
