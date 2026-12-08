package com.chelin1974.sinew.coach;

import static org.assertj.core.api.Assertions.assertThat;

import com.anthropic.core.ObjectMappers;
import com.anthropic.models.messages.Tool;
import com.chelin1974.sinew.shared.Json;
import com.chelin1974.sinew.shared.SharedData;
import java.util.ArrayList;
import java.util.List;
import java.util.function.BiConsumer;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import tools.jackson.databind.JsonNode;

class CoachToolsTest {

    private static final List<String> EQUIPMENT = SharedData.bundled().equipmentIds();
    private static final List<Tool> TOOLS = CoachTools.all(EQUIPMENT);

    // Keywords strict tool schemas don't support (they'd be stripped, so they'd be unchecked).
    private static final List<String> UNSUPPORTED =
            List.of("minimum", "maximum", "minLength", "maxLength", "minItems", "maxItems", "pattern", "multipleOf");

    private static JsonNode json(Tool tool) {
        try {
            return Json.MAPPER.readTree(ObjectMappers.jsonMapper().writeValueAsString(tool));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    @Test
    void hasEveryToolInAFixedOrder() {
        var expected = new ArrayList<>(CoachTools.ACTION_TOOLS);
        expected.addAll(CoachTools.MEMORY_TOOLS);
        expected.add(CoachTools.REPLY_TOOL);
        assertThat(TOOLS).extracting(Tool::name).containsExactlyElementsOf(expected);
        assertThat(TOOLS).allSatisfy(tool -> {
            assertThat(tool.strict()).contains(true);
            assertThat(tool.description().orElse("")).hasSizeGreaterThan(50);
        });
    }

    @Test
    void noteToolsSayTheyreSavedWithoutAsking() {
        assertThat(TOOLS).filteredOn(t -> CoachTools.MEMORY_TOOLS.contains(t.name()))
                .allSatisfy(tool -> assertThat(tool.description().orElse("")).contains("without asking"));
    }

    @Test
    void isIdenticalEveryTimeSoThePromptCacheHolds() {
        assertThat(CoachTools.all(EQUIPMENT).stream().map(CoachToolsTest::json).toList())
                .isEqualTo(TOOLS.stream().map(CoachToolsTest::json).toList());
    }

    static Stream<Tool> tools() {
        return TOOLS.stream();
    }

    @ParameterizedTest(name = "{0} follows the strict schema rules")
    @MethodSource("tools")
    void followsTheStrictSchemaRules(Tool tool) {
        walk(json(tool).path("input_schema"), "$", (node, path) -> {
            if ("object".equals(node.path("type").asString(""))) {
                assertThat(node.path("additionalProperties").asBoolean(true)).as(path).isFalse();
                assertThat(node.path("required").valueStream().map(JsonNode::asString).sorted().toList()).as(path)
                        .isEqualTo(node.path("properties").propertyNames().stream().sorted().toList());
            }
            // `properties` maps names to schemas, so a property may be called anything.
            if (!path.endsWith(".properties")) {
                for (var keyword : UNSUPPORTED) {
                    assertThat(node.has(keyword)).as(path + " uses " + keyword).isFalse();
                }
            }
        });
    }

    @Test
    void offersEveryCatalogueItemForEquipment() {
        var tool = TOOLS.stream().filter(t -> t.name().equals("set_equipment_status")).findFirst().orElseThrow();
        var values = json(tool).path("input_schema").path("properties").path("equipment_id").path("enum");
        assertThat(values.valueStream().map(JsonNode::asString).toList()).isEqualTo(EQUIPMENT);
    }

    private static void walk(JsonNode node, String path, BiConsumer<JsonNode, String> visit) {
        if (node.isArray()) {
            for (int i = 0; i < node.size(); i++) {
                walk(node.get(i), path + "[" + i + "]", visit);
            }
        } else if (node.isObject()) {
            visit.accept(node, path);
            node.propertyNames().forEach(name -> walk(node.get(name), path + "." + name, visit));
        }
    }
}
