package com.chelin1974.sinew.coach;

import com.chelin1974.sinew.api.model.AddConditionAction;
import com.chelin1974.sinew.api.model.AdjustSessionAction;
import com.chelin1974.sinew.api.model.CoachAction;
import com.chelin1974.sinew.api.model.CoachContext;
import com.chelin1974.sinew.api.model.EquipmentStatus;
import com.chelin1974.sinew.api.model.ForgetNoteChange;
import com.chelin1974.sinew.api.model.MemoryChange;
import com.chelin1974.sinew.api.model.SaveNoteChange;
import com.chelin1974.sinew.api.model.SetEquipmentStatusAction;
import com.chelin1974.sinew.api.model.UpdateConditionAction;
import com.chelin1974.sinew.api.model.UpdateGoalAction;
import com.chelin1974.sinew.shared.Json;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.TreeSet;
import java.util.stream.Collectors;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * Checks a tool call from the model against the contract's models and the user's state, and
 * turns it into an action or a note change for the app. Anything invalid is dropped rather than
 * sent on, with a reason for the logs that never includes what the user or the model wrote.
 */
public final class ToolCallValidator {

    /** The outcome of checking one tool call. */
    public sealed interface Result<T> {
        record Accepted<T>(T value) implements Result<T> {
        }

        record Rejected<T>(String reason) implements Result<T> {
        }
    }

    /** String fields that are trimmed before checking, as the app would. */
    private static final List<String> TRIMMED_FIELDS = List.of("description", "reason", "target_event", "text");

    private static final Validator VALIDATOR = Validation.buildDefaultValidatorFactory().getValidator();

    private final Set<String> equipmentIds;

    public ToolCallValidator(List<String> equipmentIds) {
        this.equipmentIds = Set.copyOf(equipmentIds);
    }

    /** Checks a call to one of the five action tools. */
    public Result<CoachAction> validateAction(String name, JsonNode input, CoachContext context) {
        if (!CoachTools.ACTION_TOOLS.contains(name)) {
            return rejected("unknown_tool");
        }
        var parsed = parse(name, input, CoachAction.class);
        if (parsed instanceof Result.Rejected<CoachAction> rejected) {
            return rejected;
        }
        var action = ((Result.Accepted<CoachAction>) parsed).value();
        var today = context.getToday();

        return switch (action) {
            case AddConditionAction add -> add.getOnset() != null && add.getOnset().isAfter(today)
                    ? rejected("onset_in_future")
                    : accepted(add);

            case UpdateConditionAction update -> {
                var condition = context.getConditions().stream()
                        .filter(c -> c.getId().equalsIgnoreCase(update.getConditionId()))
                        .findFirst();
                if (condition.isEmpty()) {
                    yield rejected("unknown_condition");
                }
                if (update.getSeverity() == null && update.getStatus() == null
                        && update.getClearance() == null && update.getAggravatingMovements() == null) {
                    yield rejected("nothing_to_update");
                }
                yield accepted(update.conditionId(condition.get().getId()));
            }

            case SetEquipmentStatusAction change -> {
                if (!equipmentIds.contains(change.getEquipmentId())) {
                    yield rejected("invalid_input:equipment_id");
                }
                var gym = context.getGyms().stream()
                        .filter(g -> g.getId().equalsIgnoreCase(change.getGymId()))
                        .findFirst();
                if (gym.isEmpty()) {
                    yield rejected("unknown_gym");
                }
                if (change.getUntil() != null) {
                    if (change.getStatus() != EquipmentStatus.TEMPORARILY_UNAVAILABLE) {
                        yield rejected("until_without_unavailable");
                    }
                    if (change.getUntil().isBefore(today)) {
                        yield rejected("until_in_past");
                    }
                }
                yield accepted(change.gymId(gym.get().getId()));
            }

            case AdjustSessionAction adjustment -> adjustment.getDay().equals(today)
                    ? accepted(adjustment.avoidRegions(new ArrayList<>(new LinkedHashSet<>(adjustment.getAvoidRegions()))))
                    : rejected("not_today");

            case UpdateGoalAction goal -> {
                if (new HashSet<>(goal.getGoals()).size() != goal.getGoals().size()) {
                    yield rejected("duplicate_goals");
                }
                if (goal.getTargetDate() != null && goal.getTargetDate().isBefore(today)) {
                    yield rejected("target_in_past");
                }
                var event = goal.getTargetEvent();
                yield accepted(goal.targetEvent(event == null || event.isEmpty() ? null : event));
            }

            default -> rejected("unknown_tool");
        };
    }

    /** Checks a call to save_note or forget_note against the user's notes. */
    public Result<MemoryChange> validateMemory(String name, JsonNode input, CoachContext context) {
        if (!CoachTools.MEMORY_TOOLS.contains(name)) {
            return rejected("unknown_tool");
        }
        var parsed = parse(name, input, MemoryChange.class);
        if (parsed instanceof Result.Rejected<MemoryChange> rejected) {
            return rejected;
        }
        var change = ((Result.Accepted<MemoryChange>) parsed).value();
        var notes = context.getNotes() == null ? List.<com.chelin1974.sinew.api.model.CoachNote>of() : context.getNotes();

        return switch (change) {
            case SaveNoteChange save -> notes.stream()
                    .anyMatch(note -> note.getText().strip().equalsIgnoreCase(save.getText()))
                    ? rejected("duplicate_note")
                    : accepted(save);

            case ForgetNoteChange forget -> notes.stream()
                    .filter(note -> note.getId().equalsIgnoreCase(forget.getNoteId()))
                    .findFirst()
                    .<Result<MemoryChange>>map(note -> accepted(forget.noteId(note.getId())))
                    .orElseGet(() -> rejected("unknown_note"));

            default -> rejected("unknown_tool");
        };
    }

    /** Reads the tool input as the contract's model for `type` and checks its constraints. */
    private static <T> Result<T> parse(String type, JsonNode input, Class<T> modelType) {
        if (!(input instanceof ObjectNode object)) {
            return rejected("invalid_input:(root)");
        }
        var node = object.deepCopy();
        node.put("type", type);
        for (var field : TRIMMED_FIELDS) {
            if (node.get(field) != null && node.get(field).isString()) {
                node.put(field, node.get(field).asString().strip());
            }
        }

        T model;
        try {
            model = Json.MAPPER.treeToValue(node, modelType);
        } catch (JacksonException e) {
            var field = e.getPath().stream()
                    .map(JacksonException.Reference::getPropertyName)
                    .filter(name -> name != null)
                    .findFirst()
                    .orElse("(root)");
            return rejected("invalid_input:" + field);
        }

        var fields = VALIDATOR.validate(model).stream()
                .map(violation -> snakeCase(violation.getPropertyPath().iterator().next().getName()))
                .collect(Collectors.toCollection(TreeSet::new));
        return fields.isEmpty() ? accepted(model) : rejected("invalid_input:" + String.join(",", fields));
    }

    private static String snakeCase(String name) {
        return name.replaceAll("([a-z0-9])([A-Z])", "$1_$2").toLowerCase(Locale.ROOT);
    }

    private static <T> Result<T> accepted(T value) {
        return new Result.Accepted<>(value);
    }

    private static <T> Result<T> rejected(String reason) {
        return new Result.Rejected<>(reason);
    }
}
