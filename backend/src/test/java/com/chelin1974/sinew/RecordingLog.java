package com.chelin1974.sinew;

import com.chelin1974.sinew.claude.EventLog;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** An event log that keeps what it was given, for assertions. */
public final class RecordingLog implements EventLog {

    public final List<Map<String, Object>> events = new ArrayList<>();

    @Override
    public void info(String event, Map<String, ?> fields) {
        record("info", event, fields);
    }

    @Override
    public void warn(String event, Map<String, ?> fields) {
        record("warn", event, fields);
    }

    public List<Map<String, Object>> warnings() {
        return events.stream().filter(e -> "warn".equals(e.get("level"))).map(e -> {
            var copy = new LinkedHashMap<>(e);
            copy.remove("level");
            return (Map<String, Object>) copy;
        }).toList();
    }

    private void record(String level, String event, Map<String, ?> fields) {
        var entry = new LinkedHashMap<String, Object>();
        entry.put("level", level);
        entry.put("event", event);
        entry.putAll(fields);
        events.add(entry);
    }
}
