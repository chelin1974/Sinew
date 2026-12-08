package com.chelin1974.sinew.shared;

import com.chelin1974.sinew.api.model.RedFlag;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;
import tools.jackson.databind.JsonNode;

/**
 * The deterministic red-flag gate (docs/SPEC.md section 5). It runs on every user message
 * before any model call, using the same rules file as the iOS app.
 */
public final class RedFlagGate {

    /** A rule from red-flags.json. The patterns are never sent to the app. */
    public record Rule(RedFlag flag, List<String> patterns) {
    }

    private record Compiled(RedFlag flag, List<Pattern> expressions) {
    }

    private final List<Compiled> rules;

    public RedFlagGate(List<Rule> rules) {
        this.rules = rules.stream()
                .map(rule -> new Compiled(rule.flag(), rule.patterns().stream()
                        .map(pattern -> compile(rule.flag().getId(), pattern))
                        .toList()))
                .toList();
    }

    /** The rules in SinewKit's red-flags.json. */
    public static RedFlagGate load(SharedData data) {
        var rules = new ArrayList<Rule>();
        for (JsonNode node : data.read("red-flags.json").path("flags")) {
            rules.add(parse(node));
        }
        if (rules.isEmpty()) {
            throw new IllegalStateException("red-flags.json has no flags");
        }
        return new RedFlagGate(rules);
    }

    public List<RedFlag> flags() {
        return rules.stream().map(Compiled::flag).toList();
    }

    /** Every flag `text` raises, in file order. Empty means it's safe to continue. */
    public List<RedFlag> check(String text) {
        var normalised = normalise(text);
        return rules.stream()
                .filter(rule -> rule.expressions().stream().anyMatch(e -> e.matcher(normalised).find()))
                .map(Compiled::flag)
                .toList();
    }

    /** Lower-cases and turns curly apostrophes into straight ones, as SinewKit does. */
    static String normalise(String text) {
        return text.toLowerCase(Locale.ROOT).replace('‘', '\'').replace('’', '\'');
    }

    private static Pattern compile(String id, String pattern) {
        try {
            return Pattern.compile(pattern, Pattern.CASE_INSENSITIVE);
        } catch (PatternSyntaxException e) {
            throw new IllegalArgumentException("Invalid red-flag pattern in " + id + ": " + pattern, e);
        }
    }

    private static Rule parse(JsonNode node) {
        var id = node.path("id").asString("");
        var title = node.path("title").asString("");
        var advice = node.path("advice").asString("");
        var urgency = node.path("urgency").asString("");
        var patterns = new ArrayList<String>();
        node.path("patterns").forEach(p -> patterns.add(p.asString("")));
        if (id.isEmpty() || title.isEmpty() || advice.isEmpty() || patterns.isEmpty()
                || patterns.contains("") || !List.of("emergency", "urgent").contains(urgency)) {
            throw new IllegalStateException("red-flags.json is malformed at " + (id.isEmpty() ? "a flag" : id));
        }
        var flag = new RedFlag(id, title, RedFlag.UrgencyEnum.fromValue(urgency), advice);
        return new Rule(flag, List.copyOf(patterns));
    }
}
