package com.chelin1974.sinew.coach;

import com.anthropic.core.JsonValue;
import com.anthropic.models.messages.Tool;
import com.chelin1974.sinew.api.model.BodyRegion;
import com.chelin1974.sinew.api.model.BodySide;
import com.chelin1974.sinew.api.model.Clearance;
import com.chelin1974.sinew.api.model.ConditionKind;
import com.chelin1974.sinew.api.model.ConditionStatus;
import com.chelin1974.sinew.api.model.EquipmentStatus;
import com.chelin1974.sinew.api.model.Goal;
import com.chelin1974.sinew.api.model.Intensity;
import com.chelin1974.sinew.api.model.MovementPattern;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The coach's tools (docs/SPEC.md section 6.3): the five typed actions the user confirms, the two
 * note tools, which are applied without asking, and the reply tool. Every tool is {@code strict},
 * so inputs always match these schemas. Strict schemas can't express ranges or lengths, so
 * {@link ToolCallValidator} checks those against the contract's models afterwards.
 *
 * <p>Tool definitions come before the system prompt in the cached prefix, so they must be
 * identical between requests: no per-user values, and a fixed order. Enum values come from the
 * models generated from contract/openapi.yaml.
 */
public final class CoachTools {

    /** The actions the user confirms, in tool order. Matches CoachAction in the contract. */
    public static final List<String> ACTION_TOOLS =
            List.of("add_condition", "update_condition", "set_equipment_status", "adjust_session", "update_goal");
    /** Changes to the coach's notes, applied without asking. Matches MemoryChange in the contract. */
    public static final List<String> MEMORY_TOOLS = List.of("save_note", "forget_note");
    /**
     * The coach's message to the user, as a tool. On Claude Opus 5.5, text written alongside tool
     * calls comes back as hidden progress notes rather than as text, so a reply that goes with
     * proposals or notes is sent through this tool instead, word for word.
     */
    public static final String REPLY_TOOL = "reply_to_user";

    private CoachTools() {
    }

    /** Every tool, in a fixed order: actions, notes, then the reply tool. */
    public static List<Tool> all(List<String> equipmentIds) {
        return List.of(
                tool("add_condition",
                        "Propose recording a new injury, illness or other health condition the user has described. Use it only for something that isn't already in the user's conditions; use update_condition for those. Before proposing, make sure you know roughly where it is and how bad it is (pain 0-10); if not, ask first. The user sees this as a proposal and confirms or declines it; nothing is saved until they confirm. Say in your reply_to_user message what you're proposing and why.",
                        map(
                                "kind", map(
                                        "type", "string",
                                        "enum", values(ConditionKind.values()),
                                        "description", "What sort of condition it is."),
                                "region", map(
                                        "anyOf", List.of(map("type", "string", "enum", values(BodyRegion.values())), map("type", "null")),
                                        "description", "The body region affected, or null for something whole-body such as an illness."),
                                "side", map(
                                        "type", "string",
                                        "enum", values(BodySide.values()),
                                        "description", "Which side. Use notApplicable for the neck, back or a whole-body condition."),
                                "description", map(
                                        "type", "string",
                                        "description", "The user's own description, lightly tidied, in one sentence of at most 200 characters."),
                                "severity", map("type", "integer", "description", "Pain from 0 to 10, as the user reported it."),
                                "aggravating_movements", map(
                                        "type", "array",
                                        "items", map("type", "string", "enum", values(MovementPattern.values())),
                                        "description", "Movement patterns the user says make it worse. Empty if they haven't said."),
                                "onset", map(
                                        "anyOf", List.of(
                                                map(
                                                        "type", "string",
                                                        "format", "date",
                                                        "description", "When it started, if the user said. Never in the future."),
                                                map("type", "null"))),
                                "status", map(
                                        "type", "string",
                                        "enum", values(ConditionStatus.values()),
                                        "description", "acute for new or flaring problems, recovering if it's improving."),
                                "clearance", map(
                                        "type", "string",
                                        "enum", values(Clearance.values()),
                                        "description", "Whether a professional has cleared them to train. unknown unless they said."))),
                tool("update_condition",
                        "Propose changing one of the user's existing conditions, for example a new pain level, marking it as recovering or resolved, or recording a professional's clearance. Set fields that don't change to null, and change at least one. The user sees this as a proposal and confirms or declines it; nothing is saved until they confirm. Say in your reply_to_user message what you're proposing and why.",
                        map(
                                "condition_id", map("type", "string", "description", "The id of a condition from the user's state."),
                                "severity", map(
                                        "anyOf", List.of(map("type", "integer"), map("type", "null")),
                                        "description", "New pain level from 0 to 10, or null."),
                                "status", map(
                                        "anyOf", List.of(
                                                map("type", "string", "enum", values(ConditionStatus.values())),
                                                map("type", "null")),
                                        "description", "New status, or null."),
                                "clearance", map(
                                        "anyOf", List.of(map("type", "string", "enum", values(Clearance.values())), map("type", "null")),
                                        "description", "New clearance, or null."),
                                "aggravating_movements", map(
                                        "anyOf", List.of(
                                                map(
                                                        "type", "array",
                                                        "items", map("type", "string", "enum", values(MovementPattern.values()))),
                                                map("type", "null")),
                                        "description", "The full new list of movement patterns that make it worse, or null to keep the current list."))),
                tool("set_equipment_status",
                        "Propose changing whether a piece of equipment can be used at one of the user's gyms: broken or busy (temporarily_unavailable), not there at all (absent), or back in use (available). Pick the closest catalogue item; if nothing in the catalogue matches, don't call this tool and say so. The user sees this as a proposal and confirms or declines it; nothing is saved until they confirm. Say in your reply_to_user message what you're proposing and why.",
                        map(
                                "gym_id", map(
                                        "type", "string",
                                        "description", "The id of a gym from the user's state. Use the current gym unless the user named another."),
                                "equipment_id", map(
                                        "type", "string",
                                        "enum", equipmentIds,
                                        "description", "The equipment catalogue item."),
                                "status", map("type", "string", "enum", values(EquipmentStatus.values())),
                                "until", map(
                                        "anyOf", List.of(
                                                map(
                                                        "type", "string",
                                                        "format", "date",
                                                        "description", "For temporarily_unavailable: the last day it's out of use, if the user said. Otherwise null."),
                                                map("type", "null"))))),
                tool("adjust_session",
                        "Propose a one-off change to today's session only: less time, lighter, a rest day, or keeping a body region out of it. It never carries over to another day; for lasting changes use the other tools. The user sees this as a proposal and confirms or declines it; nothing is saved until they confirm. Say in your reply_to_user message what you're proposing and why.",
                        map(
                                "day", map(
                                        "type", "string",
                                        "format", "date",
                                        "description", "Today's date from the user's state. Always today."),
                                "max_minutes", map(
                                        "anyOf", List.of(map("type", "integer"), map("type", "null")),
                                        "description", "Time available today in minutes, between 10 and 240, or null."),
                                "intensity", map("type", "string", "enum", values(Intensity.values())),
                                "avoid_regions", map(
                                        "type", "array",
                                        "items", map("type", "string", "enum", values(BodyRegion.values())),
                                        "description", "Body regions to keep out of today's session. Empty if none."),
                                "reason", map("type", "string", "description", "Why, in a few words, for the Today screen."))),
                tool("update_goal",
                        "Propose new training goals, most important first, and optionally an event the user is training for. Include every goal they want to keep, not only the new one. The user sees this as a proposal and confirms or declines it; nothing is saved until they confirm. Say in your reply_to_user message what you're proposing and why.",
                        map(
                                "goals", map(
                                        "type", "array",
                                        "items", map("type", "string", "enum", values(Goal.values())),
                                        "description", "One to three goals, most important first."),
                                "target_event", map(
                                        "anyOf", List.of(map("type", "string"), map("type", "null")),
                                        "description", "The event, for example \"a hike in the Alps\", or null."),
                                "target_date", map(
                                        "anyOf", List.of(
                                                map(
                                                        "type", "string",
                                                        "format", "date",
                                                        "description", "The event's date, if the user said. Never in the past."),
                                                map("type", "null"))))),
                tool("save_note",
                        "Remember something lasting about the user that will help you coach them in future conversations: a preference, their schedule, their experience, what motivates them, what has or hasn't worked. Write one short, self-contained fact in the third person, for example \"Prefers dumbbells to barbells for pressing\". Don't save anything another tool covers (conditions, goals, equipment, today's session), anything already in their notes, or anything on the list of things never to note in your instructions. This is saved straight away, without asking the user; the app shows it under your reply. Mention it briefly in your reply_to_user message.",
                        map("text", map("type", "string", "description", "The note, in at most 200 characters."))),
                tool("forget_note",
                        "Forget one of the user's notes: when they ask you to, or when it's no longer true. To correct a note, forget the old one and save the new one. This is saved straight away, without asking the user; the app shows it under your reply. Mention it briefly in your reply_to_user message.",
                        map(
                                "note_id", map("type", "string", "description", "The id of a note from the user's state."))),
                tool("reply_to_user",
                        "Send your message to the user. Use it whenever you call any other tool in a turn, and call it first: text you write alongside tool calls doesn't reach the user. When you don't call any other tool, just write your reply as normal text instead.",
                        map(
                                "text", map(
                                        "type", "string",
                                        "description", "Your whole message to the user, following the style rules."))));
    }

    private static Tool tool(String name, String description, Map<String, Object> properties) {
        var schemaProperties = Tool.InputSchema.Properties.builder();
        properties.forEach((key, value) -> schemaProperties.putAdditionalProperty(key, JsonValue.from(value)));
        return Tool.builder()
                .name(name)
                .description(description)
                .strict(true)
                .inputSchema(Tool.InputSchema.builder()
                        .properties(schemaProperties.build())
                        .required(List.copyOf(properties.keySet()))
                        .putAdditionalProperty("additionalProperties", JsonValue.from(false))
                        .build())
                .build();
    }

    /** An ordered map from alternating keys and values, so schemas serialise the same way every time. */
    private static Map<String, Object> map(Object... keysAndValues) {
        var map = new LinkedHashMap<String, Object>();
        for (int i = 0; i < keysAndValues.length; i += 2) {
            map.put((String) keysAndValues[i], keysAndValues[i + 1]);
        }
        return map;
    }

    /** The wire values of a generated enum, whose toString is its value in the contract. */
    private static List<String> values(Enum<?>[] constants) {
        var values = new ArrayList<String>();
        for (var constant : constants) {
            values.add(constant.toString());
        }
        return values;
    }
}
