package com.chelin1974.sinew.claude;

import static org.assertj.core.api.Assertions.assertThat;

import com.anthropic.core.JsonValue;
import com.anthropic.core.http.Headers;
import com.anthropic.errors.AnthropicIoException;
import com.anthropic.errors.InternalServerException;
import com.anthropic.errors.NoCredentialsException;
import com.anthropic.errors.NotFoundException;
import com.anthropic.errors.PermissionDeniedException;
import com.anthropic.errors.RateLimitException;
import com.anthropic.errors.UnauthorizedException;
import com.chelin1974.sinew.RecordingLog;
import com.chelin1974.sinew.api.model.ConnectionCheck.ClaudeEnum;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;

class ClaudeCheckTest {

    private static final Headers HEADERS = Headers.builder().build();
    private static final JsonValue BODY = JsonValue.from(Map.of());

    @Test
    void looksUpTheCoachsModelAndSaysOk() {
        var asked = new ArrayList<String>();
        var log = new RecordingLog();
        var result = new ClaudeCheck(asked::add, "claude-opus-5-5", log).check();
        assertThat(asked).containsExactly("claude-opus-5-5");
        assertThat(result.getClaude()).isEqualTo(ClaudeEnum.OK);
        assertThat(result.getModel()).isEqualTo("claude-opus-5-5");
        assertThat(log.events).containsExactly(Map.of("level", "info", "event", "connection.check", "claude", "ok"));
    }

    static Stream<Arguments> failures() {
        return Stream.of(
                Arguments.of(new NoCredentialsException(List.of()), ClaudeEnum.NO_KEY),
                Arguments.of(UnauthorizedException.builder().headers(HEADERS).body(BODY).build(), ClaudeEnum.KEY_REJECTED),
                Arguments.of(PermissionDeniedException.builder().headers(HEADERS).body(BODY).build(), ClaudeEnum.KEY_REJECTED),
                Arguments.of(NotFoundException.builder().headers(HEADERS).body(BODY).build(), ClaudeEnum.MODEL_UNAVAILABLE),
                Arguments.of(RateLimitException.builder().headers(HEADERS).body(BODY).build(), ClaudeEnum.UNREACHABLE),
                Arguments.of(InternalServerException.builder().statusCode(500).headers(HEADERS).body(BODY).build(), ClaudeEnum.UNREACHABLE),
                Arguments.of(new AnthropicIoException("offline"), ClaudeEnum.UNREACHABLE));
    }

    @ParameterizedTest(name = "{1}")
    @MethodSource("failures")
    void saysWhatWentWrong(RuntimeException error, ClaudeEnum expected) {
        var check = new ClaudeCheck(model -> {
            throw error;
        }, "claude-opus-5-5", new RecordingLog());
        assertThat(check.check().getClaude()).isEqualTo(expected);
    }
}
