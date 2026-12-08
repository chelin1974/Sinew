package com.chelin1974.sinew.photos;

/** The model's answer couldn't be used. The server reports it as unavailable. */
public final class ReviewFailedException extends RuntimeException {

    private final String reason;

    public ReviewFailedException(String reason) {
        super("Photo review failed: " + reason);
        this.reason = reason;
    }

    /** Why, for the logs. Never includes the model's output. */
    public String reason() {
        return reason;
    }
}
