package com.chelin1974.sinew.claude;

import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.event.Level;

/**
 * Structured log events: a name plus fields. Never include message text, notes, photos or
 * anything else the user wrote.
 */
public interface EventLog {

    void info(String event, Map<String, ?> fields);

    void warn(String event, Map<String, ?> fields);

    /** Events as SLF4J key-value pairs, which Spring Boot's structured logging writes as JSON. */
    static EventLog slf4j(Class<?> source) {
        Logger logger = LoggerFactory.getLogger(source);
        return new EventLog() {
            @Override
            public void info(String event, Map<String, ?> fields) {
                log(Level.INFO, event, fields);
            }

            @Override
            public void warn(String event, Map<String, ?> fields) {
                log(Level.WARN, event, fields);
            }

            private void log(Level level, String event, Map<String, ?> fields) {
                var builder = logger.atLevel(level).setMessage(event).addKeyValue("event", event);
                fields.forEach(builder::addKeyValue);
                builder.log();
            }
        };
    }
}
