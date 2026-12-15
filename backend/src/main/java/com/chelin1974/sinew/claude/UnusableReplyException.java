package com.chelin1974.sinew.claude;

/**
 * Claude answered, but the answer can't be used: it stopped early or didn't match the output
 * schema. The server reports it as the feature being unavailable.
 */
public final class UnusableReplyException extends RuntimeException {

    private final String reason;

    public UnusableReplyException(String reason) {
        super("Unusable reply: " + reason);
        this.reason = reason;
    }

    /** Why, for the logs. Never includes the model's output. */
    public String reason() {
        return reason;
    }
}
