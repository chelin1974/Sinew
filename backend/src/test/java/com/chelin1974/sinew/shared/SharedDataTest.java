package com.chelin1974.sinew.shared;

import static com.chelin1974.sinew.Contract.swiftEnumCases;
import static com.chelin1974.sinew.Contract.swiftSource;
import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.chelin1974.sinew.Contract;
import com.chelin1974.sinew.api.model.BodyRegion;
import com.chelin1974.sinew.api.model.BodySide;
import com.chelin1974.sinew.api.model.Clearance;
import com.chelin1974.sinew.api.model.ConditionKind;
import com.chelin1974.sinew.api.model.ConditionStatus;
import com.chelin1974.sinew.api.model.Goal;
import com.chelin1974.sinew.api.model.MovementPattern;
import com.chelin1974.sinew.api.model.RedFlag;
import com.chelin1974.sinew.coach.CoachTools;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;

/** The contract's enums and SinewKit's must agree: SinewKit is the source of truth for both. */
class SharedDataTest {

    static Stream<Arguments> enums() {
        var taxonomy = swiftSource("Taxonomy.swift");
        var goals = swiftSource("Goal.swift");
        var health = swiftSource("HealthCondition.swift");
        return Stream.of(
                Arguments.of("Goal", goals, Goal.values()),
                Arguments.of("BodyRegion", taxonomy, BodyRegion.values()),
                Arguments.of("BodySide", taxonomy, BodySide.values()),
                Arguments.of("MovementPattern", taxonomy, MovementPattern.values()),
                Arguments.of("Kind", health, ConditionKind.values()),
                Arguments.of("Status", health, ConditionStatus.values()),
                Arguments.of("Clearance", health, Clearance.values()));
    }

    @ParameterizedTest(name = "{0} matches the Swift enum")
    @MethodSource("enums")
    void contractEnumsMatchSinewKit(String name, String source, Enum<?>[] values) {
        assertThat(swiftEnumCases(source, name)).isEqualTo(Arrays.stream(values).map(Object::toString).toList());
    }

    @Test
    void actionTypesMatchCoachActionKind() {
        assertThat(swiftEnumCases(swiftSource("Coach/CoachAction.swift"), "Kind")).isEqualTo(CoachTools.ACTION_TOOLS);
    }

    @Test
    void loadsTheEquipmentCatalogue() {
        var ids = SharedData.bundled().equipmentIds();
        assertThat(ids).hasSizeGreaterThan(20).contains("cable-stack");
        assertThat(new HashSet<>(ids)).hasSameSizeAs(ids);
    }

    @Test
    void bundledFilesMatchSinewKit() {
        var fromRepository = SharedData.from(Contract.ROOT.resolve("Packages/SinewKit/Sources/SinewKit/Resources").toString());
        assertThat(SharedData.bundled().read("red-flags.json")).isEqualTo(fromRepository.read("red-flags.json"));
        assertThat(SharedData.bundled().equipmentIds()).isEqualTo(fromRepository.equipmentIds());
    }
}

class RedFlagGateTest {

    private static final RedFlagGate GATE = RedFlagGate.load(SharedData.bundled());

    record Case(String text, List<String> flags) {
    }

    static Stream<Case> cases() {
        var cases = Contract.json("red-flag-cases.json").path("cases");
        return cases.valueStream().map(c -> new Case(
                c.path("text").asString(),
                c.path("flags").valueStream().map(f -> f.asString()).toList()));
    }

    @Test
    void loadsTheSharedRules() {
        assertThat(GATE.flags()).hasSizeGreaterThanOrEqualTo(8);
        assertThat(GATE.flags().stream().map(RedFlag::getId).distinct()).hasSameSizeAs(GATE.flags());
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("cases")
    void sharedCases(Case c) {
        assertThat(GATE.check(c.text()).stream().map(RedFlag::getId).sorted().toList())
                .isEqualTo(c.flags().stream().sorted().toList());
    }

    @Test
    void normalisesCurlyApostrophes() {
        assertThat(RedFlagGate.normalise("I CAN’T Breathe")).isEqualTo("i can't breathe");
    }

    @Test
    void reportsAnInvalidPattern() {
        var flag = new RedFlag("broken", "-", RedFlag.UrgencyEnum.URGENT, "-");
        assertThatThrownBy(() -> new RedFlagGate(List.of(new RedFlagGate.Rule(flag, List.of("(unclosed")))))
                .hasMessageContaining("broken");
    }
}
