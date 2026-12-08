package com.chelin1974.sinew.claude;

import com.anthropic.models.messages.Message;
import com.anthropic.models.messages.MessageCreateParams;

/** The part of the Anthropic client the coach and reviewer use, so tests can pass a fake. */
@FunctionalInterface
public interface MessageCreator {

    Message create(MessageCreateParams params);
}
